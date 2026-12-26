"""One reading and listening position per title, shared by every device, Audiobookshelf and BookOrbit."""
import math
import json
import os
import re
import threading
import time
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import quote, urlsplit

import requests
from flask import abort, jsonify, request

import library
import connections as network
import library_tools
import profiles
from trackers import plain

store = Path('/settings/progress.json')
lock = threading.RLock()
# Only one sync pass per account at a time.
_passes = {}
_catalogs = {}
_dirty = {}
_session_tokens = {}
_wake = threading.Event()
_worker = None

FINISHED = .95
SERVICES = {'audiobookshelf': 'Audiobookshelf', 'bookorbit': 'BookOrbit'}
DEFAULT_URLS = {'audiobookshelf': 'http://audiobookshelf', 'bookorbit': 'http://bookorbit-app:3000'}
_PAGED = {'pdf', 'cbz', 'cbr'}
_BOOK_AUDIO = {'mp3', 'm4b', 'm4a', 'opus', 'ogg', 'oga', 'flac', 'aac', 'wav'}


class SyncError(Exception):
    pass


def read():
    try:
        return json.loads(store.read_text())
    except FileNotFoundError:
        return {}


def change(user, edit):
    with lock:
        data = read()
        result = edit(data.setdefault(user, {}))
        temp = store.with_suffix('.tmp')
        temp.touch(mode=0o600)
        temp.write_text(json.dumps(data))
        os.replace(temp, store)
        return result


def account(user):
    return read().get(user, {})


# ---- local library ----

def titles():
    """Every local title with its files, without needing a web request."""
    found = {}
    for entry in library.directories():
        directory = Path(entry.path)
        if not profiles.visible(directory):
            continue
        files, _ = library._find_files(directory)
        if not files:
            continue
        files.sort(key=lambda pair: library.natural_key(pair[0]))
        metadata = library._metadata(directory)
        title, author = library._title_from_folder(entry.name)
        if isinstance(metadata.get('title'), str):
            title = metadata['title']
        authors = metadata.get('authors') or metadata.get('author') or author
        if isinstance(authors, list):
            authors = ', '.join(x for x in authors if isinstance(x, str))
        kind = library._kind(entry.name, files, metadata)
        if not kind:
            continue
        found[library._item_id(directory)] = dict(
            id=library._item_id(directory), folder=entry.name, directory=directory,
            title=title, author=authors if isinstance(authors, str) else '', kind=kind,
            files=[name for name, _ in files], exts=[ext for _, ext in files])
    return found


def durations(item):
    """Seconds per audio file, or None when a file cannot be measured."""
    lengths = []
    for name, ext in zip(item['files'], item['exts']):
        if ext not in library._AUDIO:
            continue
        path = item['directory'] / name
        try:
            lengths.append(library_tools.probe_file(path)['duration'])
        except Exception:
            return None
    return lengths or None


# ---- positions ----

def clamp(value, low=0.0, high=1.0):
    return max(low, min(high, value))


def clean(raw, now):
    """A position as sent by a client."""
    if not isinstance(raw, dict):
        abort(400)
    try:
        at, done = float(raw.get('at') or now), float(raw.get('done') or 0)
        if not math.isfinite(at) or not math.isfinite(done):
            abort(400)
        record = dict(at=int(min(at, now)), done=clamp(done),
                      file=max(0, int(raw.get('file') or 0)), fileDone=bool(raw.get('fileDone')))
        for key in ('value', 'left', 'count'):
            if raw.get(key) is not None:
                value = float(raw[key]) if key != 'count' else int(raw[key])
                if isinstance(value, float) and not math.isfinite(value):
                    abort(400)
                record[key] = max(0, value)
        if raw.get('reset'):
            record = dict(at=record['at'], reset=True, done=0.0, file=0, value=0)
    except (TypeError, ValueError, OverflowError):
        abort(400)
    return record


def signature(record):
    return [round(record.get('done') or 0, 3), record.get('file') or 0,
            None if record.get('value') is None else round(record['value'])]


def same(a, b, slack=0):
    """Whether two signatures mean the same place. Slack allows for seconds rounded by other apps."""
    if not a or not b:
        return False
    if abs(a[0] - b[0]) > .001 or a[1] != b[1]:
        return False
    return a[2] is None or b[2] is None or abs(a[2] - b[2]) <= slack


def from_seconds(item, seconds, total_hint=0):
    lengths = durations(item)
    if not lengths:
        total = total_hint
        return dict(file=0, value=seconds, done=clamp(seconds / total) if total else 0)
    total = sum(lengths)
    offset = 0
    for index, length in enumerate(lengths):
        if seconds < offset + length or index == len(lengths) - 1:
            return dict(file=index, value=clamp(seconds - offset, 0, length), done=clamp(seconds / total),
                        left=max(0, total - seconds))
        offset += length


def to_seconds(item, record):
    lengths = durations(item)
    if not lengths:
        return record.get('value') or 0, 0
    index = min(record.get('file') or 0, len(lengths) - 1)
    if record.get('done', 0) >= 1:
        return sum(lengths), sum(lengths)
    return sum(lengths[:index]) + (record.get('value') or 0), sum(lengths)


def finished(done):
    return 1.0 if done >= FINISHED else done


# ---- remote services ----

def normalise_url(url, service):
    url = str(url or '').strip().rstrip('/') or DEFAULT_URLS[service]
    parts = urlsplit(url)
    if (parts.scheme not in ('http', 'https') or not parts.hostname or parts.query or parts.fragment
            or parts.username is not None or '\\' in url or len(url) > 300):
        raise SyncError('Enter an address such as ' + DEFAULT_URLS[service] + '.')
    return url.removesuffix('/api/v1') if service == 'bookorbit' else url


_refreshing = threading.Lock()


def remote(connection, method, path, *, headers=None, **data):
    url = connection['url'] + path
    if not connection.get('public'):
        requester = requests.post if method == 'POST' and path in ('/login', '/auth/refresh') else None
        return (requester(url, headers=headers, timeout=(5, 20), allow_redirects=False, **data)
                if requester else requests.request(method, url, headers=headers, timeout=(5, 20),
                                                  allow_redirects=False, **data))
    from types import SimpleNamespace
    from urllib.parse import urlencode
    import urllib3
    if data.get('params'):
        url += ('&' if '?' in url else '?') + urlencode(data['params'], doseq=True)
    body = json.dumps(data['json']).encode() if 'json' in data else None
    headers = dict(headers or {})
    if body is not None:
        headers['Content-Type'] = 'application/json'
    try:
        # Privileged local origins are never inherited from host configuration.
        with network.stream(url, headers, public_only=True, method=method, body=body,
                            raw_status=True) as response:
            if response.status >= 300 or response.status == 204:
                return SimpleNamespace(status_code=response.status, ok=False, content=b'', json=lambda: {})
            content = response.read((12 << 20) + 1, decode_content=True)
            if len(content) > 12 << 20:
                raise ValueError()
            return SimpleNamespace(status_code=response.status, ok=True, content=content, json=lambda: json.loads(content))
    except (ValueError, RuntimeError, OSError, urllib3.exceptions.HTTPError):
        raise requests.RequestException('Unsafe or unavailable remote address.') from None


def refresh(connection):
    """Audiobookshelf sign-ins last an hour. Trade the refresh token for new ones; it changes every time."""
    old = connection.get('refresh')
    if not old:
        return False
    with _refreshing:
        def owns_remote(user, saved):
            return ((user == connection['owner'] if 'owner' in connection else saved.get('refresh') == old)
                    and saved.get('url') == connection['url'] and saved.get('signed') == connection.get('signed'))
        stored = [c for user, a in read().items() for c in [a.get('connections', {}).get('audiobookshelf') or {}]
                  if owns_remote(user, c)]
        if stored and stored[0].get('refresh') != old:
            # Another request renewed it meanwhile.
            connection.update(token=stored[0]['token'], refresh=stored[0].get('refresh'))
            return True
        try:
            response = remote(connection, 'POST', '/auth/refresh', headers={'x-refresh-token': old})
            user = response.json().get('user', {}) if response.ok else {}
        except (requests.RequestException, ValueError):
            return False
        if not user.get('accessToken'):
            return False
        connection.update(token=user['accessToken'], refresh=user.get('refreshToken') or old)
        with lock:
            data = read()
            for user, account_ in data.items():
                saved = account_.get('connections', {}).get('audiobookshelf') or {}
                if owns_remote(user, saved):
                    saved.update(token=connection['token'], refresh=connection['refresh'])
                    temp = store.with_suffix('.tmp')
                    temp.touch(mode=0o600)
                    temp.write_text(json.dumps(data))
                    os.replace(temp, store)
        return True


def call(service, connection, method, path, retried=False, **kwargs):
    name = SERVICES[service]
    key = connection['token']
    # BookOrbit accepts an API key in either header; Audiobookshelf only as a bearer token.
    headers = {'Authorization': 'Bearer ' + key} if service == 'audiobookshelf' else {'X-API-Key': key}
    try:
        response = remote(connection, method, path, headers=headers, **kwargs)
    except requests.RequestException:
        raise SyncError('The server cannot reach ' + name + '.')
    if response.status_code == 401 and service == 'audiobookshelf' and not retried and refresh(connection):
        return call(service, connection, method, path, True, **kwargs)
    if response.status_code == 401:
        raise SyncError(name + ' rejected the key. Connect it again.')
    if response.status_code == 403:
        raise SyncError(name + ' refused access. The key needs read and write access.')
    if response.status_code == 404 and method == 'DELETE':
        return None
    if response.status_code >= 300 or response.status_code < 200:
        raise SyncError(f'{name} answered HTTP {response.status_code}.')
    if not response.content:
        return None
    try:
        return response.json()
    except ValueError:
        # Audiobookshelf answers some writes with a plain "OK".
        if method == 'GET':
            raise SyncError(name + ' sent an unreadable response. Check the address.')
        return None


def names(value):
    if isinstance(value, str):
        value = value.split(',')
    return {word for entry in value or []
            for word in plain(entry if isinstance(entry, str) else (entry or {}).get('name')).split()}


def pick(item, candidates):
    """The remote entry for a local title: same folder, else exact title and a matching author."""
    for candidate in candidates:
        if candidate.get('folder') == item['folder']:
            return candidate
    wanted = plain(item['title'])
    author = names(item['author'])
    matches = [c for c in candidates if wanted and plain(c['title']) == wanted and item['kind'] in c['kinds']
               and (not author or not c['authors'] or author & c['authors'])]
    return matches[0] if len(matches) == 1 else None


class Audiobookshelf:
    name = 'audiobookshelf'

    def __init__(self, connection):
        self.connection = connection

    def call(self, method, path, **kwargs):
        return call(self.name, self.connection, method, path, **kwargs)

    def catalog(self):
        entries = []
        for lib in (self.call('GET', '/api/libraries') or {}).get('libraries', []):
            if lib.get('mediaType') != 'book':
                continue
            for row in (self.call('GET', f"/api/libraries/{quote(str(lib['id']))}/items?limit=0") or {}).get('results', []):
                media = row.get('media') or {}
                meta = media.get('metadata') or {}
                kinds = set()
                if media.get('duration') or media.get('numAudioFiles') or media.get('numTracks'):
                    kinds.add('audio')
                if media.get('ebookFormat'):
                    kinds |= {'ebook', 'comic', 'manga'}
                entries.append(dict(id=row['id'], folder=Path(row.get('path') or row.get('relPath') or '').name,
                                    title=meta.get('title') or '', authors=names(meta.get('authorName')), kinds=kinds,
                                    library=lib['id'], media=media.get('id')))
        return entries

    def positions(self, matches, items):
        """Remote positions by local id."""
        me = self.call('GET', '/api/me') or {}
        rows = {r['libraryItemId']: r for r in me.get('mediaProgress', []) if not r.get('episodeId')}
        found = {}
        for local, entry in matches.items():
            row = rows.get(entry['id'])
            if not row:
                continue
            item = items[local]
            if item['kind'] == 'audio':
                position = from_seconds(item, row.get('currentTime') or 0, row.get('duration') or 0)
                done = 1.0 if row.get('isFinished') else position['done']
                position['done'] = done
            else:
                done = 1.0 if row.get('isFinished') else clamp(row.get('ebookProgress') or 0)
                location = str(row.get('ebookLocation') or '')
                if len(item['files']) == 1 and item['exts'][0] in _PAGED and location.isdigit() and int(location):
                    position = dict(file=0, value=int(location) - 1, done=done)
                else:
                    position = dict(file=0, value=None, done=done)
            position.update(at=int(row.get('lastUpdate') or 0), fileDone=done >= FINISHED, row=row.get('id'))
            found[local] = position
        return found

    def push(self, entry, item, record, current):
        path = '/api/me/progress/' + quote(entry['id'])
        done = finished(record.get('done') or 0)
        is_finished = done >= 1
        body = {'lastUpdate': record['at']}
        if is_finished:
            body['isFinished'] = True
        elif current and current.get('done', 0) >= FINISHED:
            # Leaving "finished" resets the position there, so it takes its own request.
            self.call('PATCH', path, json={'isFinished': False})
        if item['kind'] == 'audio':
            seconds, total = to_seconds(item, record)
            body.update(currentTime=seconds, progress=done)
            if total:
                body['duration'] = total
        else:
            body['ebookProgress'] = done
            if len(item['files']) == 1 and item['exts'][0] in _PAGED and record.get('value') is not None:
                body['ebookLocation'] = str(int(record['value']) + 1)
        self.call('PATCH', path, json=body)


def moment(value):
    try:
        return int(datetime.fromisoformat(str(value).replace('Z', '+00:00')).timestamp() * 1000)
    except ValueError:
        return 0


class BookOrbit:
    name = 'bookorbit'

    def __init__(self, connection):
        self.connection = connection

    def call(self, method, path, **kwargs):
        return call(self.name, self.connection, method, '/api/v1' + path, **kwargs)

    def catalog(self):
        entries = []
        libraries = self.call('GET', '/libraries') or []
        if isinstance(libraries, dict):
            libraries = libraries.get('items', [])
        for lib in libraries:
            for page in range(200):
                batch = (self.call('POST', f"/libraries/{int(lib['id'])}/books", json={
                    'pagination': {'page': page, 'size': 50}, 'collapseSeries': False, 'collapseLinked': False,
                }) or {}).get('items', [])
                for book in batch:
                    formats = {str(f.get('format') or '').lower() for f in book.get('files') or []}
                    kinds = set()
                    if formats & _BOOK_AUDIO:
                        kinds.add('audio')
                    if formats - _BOOK_AUDIO:
                        kinds |= {'ebook', 'comic', 'manga'}
                    entries.append(dict(id=int(book['id']), title=book.get('title') or '', kinds=kinds,
                                        authors=names(book.get('authors')), read=book.get('readingProgress')))
                if len(batch) < 50:
                    break
        return entries

    def files(self, entry, item):
        """The book's files in the order of the local ones."""
        if 'files' not in entry:
            detail = self.call('GET', f"/books/{entry['id']}") or {}
            entry['files'] = sorted(detail.get('files') or [], key=lambda f: library.natural_key(f.get('filename') or ''))
        audio = item['kind'] == 'audio'
        found = [f for f in entry['files'] if f.get('role') != 'supplement'
                 and (str(f.get('format') or '').lower() in _BOOK_AUDIO) == audio]
        if audio:
            return found
        # Text formats of one book are alternatives: prefer the ones the local copy has.
        preferred = [f for f in found if str(f.get('format') or '').lower() in item['exts']]
        return preferred or found

    def positions(self, matches, items, known):
        found = {}
        for local, entry in matches.items():
            item = items[local]
            # Books never opened there and never synced here need no request.
            if entry.get('read') is None and local not in known and item['kind'] != 'audio':
                continue
            files = self.files(entry, item)
            if not files:
                continue
            if item['kind'] == 'audio':
                row = self.call('GET', f"/books/{entry['id']}/audio-progress")
                if not row:
                    continue
                index = next((i for i, f in enumerate(files) if f['id'] == row.get('currentFileId')), 0)
                index = min(index, len(item['files']) - 1)
                done = clamp((row.get('percentage') or 0) / 100)
                position = dict(file=index, value=row.get('positionSeconds') or 0, done=done,
                                at=moment(row.get('capturedAt') or row.get('updatedAt')))
            else:
                rows = (self.call('GET', f"/reading-progress?bookId={entry['id']}") or {}).get('items', [])
                ids = [f['id'] for f in files]
                rows = [r for r in rows if r.get('fileId') in ids and r.get('updatedAt')]
                if not rows:
                    continue
                row = max(rows, key=lambda r: moment(r['updatedAt']))
                percent = clamp((row.get('percentage') or 0) / 100)
                page = (row.get('text') or {}).get('page')
                index = ids.index(row['fileId'])
                if len(item['files']) > 1:
                    index = min(index, len(item['files']) - 1)
                    done = (index + percent) / len(item['files'])
                else:
                    index, done = 0, percent
                value = page - 1 if page and item['exts'][index] in _PAGED else None
                position = dict(file=index, value=value, done=done, at=moment(row['updatedAt']))
            position['fileDone'] = position['done'] >= FINISHED
            found[local] = position
        return found

    def push(self, entry, item, record, current):
        files = self.files(entry, item)
        if not files:
            raise SyncError('No matching file in BookOrbit.')
        index = min(record.get('file') or 0, len(files) - 1)
        done = finished(record.get('done') or 0)
        if item['kind'] == 'audio':
            value = record.get('value') or 0
            self.call('PATCH', f"/books/{entry['id']}/audio-progress", json={
                'percentage': round(done * 100, 3), 'currentFileId': files[index]['id'], 'positionSeconds': value})
            return
        # Progress there is per file.
        percent = done if len(item['files']) == 1 else clamp(done * len(item['files']) - (record.get('file') or 0))
        write = {'fileId': files[index]['id'], 'percentage': round(percent * 100, 3),
                 'editedAt': datetime.fromtimestamp(record['at'] / 1000, timezone.utc).isoformat().replace('+00:00', 'Z')}
        ext = item['exts'][min(record.get('file') or 0, len(item['exts']) - 1)]
        if ext in _PAGED and record.get('value') is not None:
            write['text'] = {'page': int(record['value']) + 1}
        self.call('PUT', '/reading-progress', json={'writes': [write]})


ADAPTERS = {'audiobookshelf': Audiobookshelf, 'bookorbit': BookOrbit}


def connections(user):
    """Stored connections; Audiobookshelf also works through the sign-in unless it was switched off."""
    stored = dict(account(user).get('connections', {}))
    result = {name: dict(c, owner=user, public=not profiles.is_host(user))
              for name, c in stored.items() if not c.get('off')}
    signin = _session_tokens.get(user)
    if 'audiobookshelf' not in stored and signin:
        url, token = signin
        result['audiobookshelf'] = dict(url=url, token=token, name=user, signin=True)
    return result


def catalog(user, adapter, fresh=False):
    key, connection = (user, adapter.name), adapter.connection
    cached = _catalogs.get(key)
    if (fresh or not cached or time.time() - cached[0] > 600
            or cached[2:] != (connection['url'], connection['token'])):
        entries = adapter.catalog()
        # The request may have renewed the token.
        cached = _catalogs[key] = (time.time(), entries, connection['url'], connection['token'])
    return cached[1]


def _stamp():
    try:
        stat = store.stat()
        return stat.st_ino, stat.st_mtime_ns, stat.st_ctime_ns, stat.st_size
    except FileNotFoundError:
        return None


def run(user, only=None, fresh=False):
    """One pass for a profile, over the titles in its library."""
    before = profiles.current.set(user)
    try:
        return _run(user, only, fresh)
    finally:
        profiles.current.reset(before)


def _run(user, only, fresh):
    """Bring this app, Audiobookshelf and BookOrbit to the same position. Newest change wins."""
    with lock:
        guard = _passes.setdefault(user, threading.Lock())
    with guard:
        connected = connections(user)
        if not connected:
            return {}
        items = titles()
        if only is not None:
            items = {k: v for k, v in items.items() if k in only}
        records = account(user).get('items', {})
        remotes, status = {}, {}
        for name, connection in connected.items():
            adapter = ADAPTERS[name](connection)
            try:
                entries = catalog(user, adapter, fresh)
                matches = {local: entry for local, item in items.items() for entry in [pick(item, entries)] if entry}
                if name == 'bookorbit':
                    known = {k for k, r in records.items() if name in r.get('seen', {})}
                    positions = adapter.positions(matches, items, known)
                else:
                    positions = adapter.positions(matches, items)
                remotes[name] = (adapter, matches, positions)
                status[name] = dict(ok=True, at=int(time.time() * 1000))
                if only is None:
                    status[name]['matched'] = len(matches)
            except (SyncError, AttributeError, KeyError, TypeError, ValueError) as error:
                status[name] = dict(ok=False, error=str(error) if isinstance(error, SyncError) else 'Unexpected response.',
                                    at=int(time.time() * 1000))
        stamp = records = None
        for local, item in items.items():
            # Devices keep saving during a long pass, so read again, but only after a change.
            now = _stamp()
            if records is None or now != stamp:
                stamp, records = now, account(user).get('items', {})
            stored = records.get(local)
            seen = dict((stored or {}).get('seen', {}))
            winner = stored
            slack = 5 if item['kind'] == 'audio' else 0
            for name, (_, _, positions) in remotes.items():
                remote = positions.get(local)
                if not remote:
                    continue
                last = dict(seen.get(name, {}))
                mark = signature(remote)
                # News is a position that is neither what was there before nor what was sent there.
                changed = not same(mark, last.get('read'), slack) and not same(mark, last.get('sent'), slack)
                seen[name] = dict(last, read=mark)
                empty = not remote['done'] and not remote.get('value')
                if changed and not (empty and not winner) and remote['at'] > (winner or {}).get('at', 0):
                    winner = {k: remote[k] for k in ('at', 'file', 'value', 'done', 'fileDone', 'left') if remote.get(k) is not None}
                    winner['source'] = name
            if not winner:
                continue
            mark = signature(winner)
            for name, (adapter, matches, positions) in remotes.items():
                if local not in matches:
                    continue
                last = dict(seen.get(name, {}))
                current = positions.get(local)
                if winner.get('source') == name or (current and same(mark, signature(current), slack)):
                    seen[name] = dict(last, sent=mark)
                    continue
                # Nothing to clear there, or already delivered.
                if same(mark, last.get('sent'), slack) or (winner.get('reset') and not current):
                    continue
                try:
                    adapter.push(matches[local], item, winner, current)
                    seen[name] = dict(sent=mark)
                except (SyncError, AttributeError, KeyError, TypeError, ValueError) as error:
                    status[name] = dict(ok=False, at=int(time.time() * 1000),
                                        error=str(error) if isinstance(error, SyncError) else 'Unexpected response.')

            def keep(a, local=local, winner=winner, seen=seen):
                current = a.setdefault('items', {}).get(local)
                # A device may have saved something newer while the requests were running.
                record = current if current and current.get('at', 0) > winner.get('at', 0) else winner
                a['items'][local] = dict(record, seen=seen)
            if winner != stored or seen != (stored or {}).get('seen', {}):
                change(user, keep)
        def note(a):
            for name, result in status.items():
                previous = a.setdefault('status', {}).get(name, {})
                if 'matched' not in result and result['ok'] and 'matched' in previous:
                    result['matched'] = previous['matched']
                a['status'][name] = result
        change(user, note)
        return status


# ---- background work ----

_running = set()


def start(user):
    """A full pass without keeping the browser waiting; a large library takes minutes."""
    with lock:
        if user in _running:
            return None
        _running.add(user)

    def work():
        try:
            run(user, fresh=True)
        except Exception as error:
            print('sync', type(error).__name__, error, flush=True)
        finally:
            with lock:
                _running.discard(user)
    thread = threading.Thread(target=work, daemon=True)
    thread.start()
    return thread


def busy(user):
    guard = _passes.get(user)
    return user in _running or bool(guard and guard.locked())


def _loop():
    last_full = 0
    while True:
        _wake.wait(30)
        # Collect the saves of a few seconds before talking to other servers.
        time.sleep(5)
        _wake.clear()
        try:
            with lock:
                pending = {user: set(ids) for user, ids in _dirty.items()}
                _dirty.clear()
            full = time.time() - last_full > 90
            if full:
                last_full = time.time()
            for user in set(read()) | set(_session_tokens) if full else set(pending):
                try:
                    run(user, None if full else pending[user])
                except Exception as error:
                    print('sync', type(error).__name__, error, flush=True)
        except Exception as error:
            print('sync', type(error).__name__, error, flush=True)


def wake(user, item_id):
    global _worker
    with lock:
        _dirty.setdefault(user, set()).add(item_id)
        if not _worker:
            _worker = threading.Thread(target=_loop, daemon=True, name='sync')
            _worker.start()
    _wake.set()


def signed_in(user, url, token):
    _session_tokens[user] = url, token


def forget_signin(user):
    _session_tokens.pop(user, None)
    for name in SERVICES:
        _catalogs.pop((user, name), None)


# ---- routes ----

def positions(user):
    return {k: {f: v for f, v in r.items() if f != 'seen'} for k, r in account(user).get('items', {}).items()}


def overview(user):
    data = account(user)
    stored = data.get('connections', {})
    connected = connections(user)
    services = {}
    for name in SERVICES:
        connection = connected.get(name)
        services[name] = dict(connected=bool(connection),
                              url=(connection or stored.get(name, {})).get('url') or DEFAULT_URLS[name],
                              name=(connection or {}).get('name', ''), signin=bool((connection or {}).get('signin')),
                              status=data.get('status', {}).get(name) if connection else None)
    return dict(services=services, syncing=busy(user), serverKey=profiles.is_owner(user) and Path('/settings/orbit.key').exists())


def connect(user, service, data):
    url = normalise_url(data.get('url'), service)
    public = not profiles.is_host(user)
    token = str(data.get('token') or '').strip()
    label = ''
    renew = {}
    if service == 'audiobookshelf':
        username, password = str(data.get('username') or '').strip(), str(data.get('password') or '')
        if username and password:
            try:
                response = remote(dict(url=url, public=public), 'POST', '/login',
                                  json={'username': username, 'password': password}, headers={'x-return-tokens': 'true'})
                body = response.json() if response.ok else {}
                found = body.get('user', {}) if isinstance(body, dict) else {}
                if not isinstance(found, dict):
                    found = {}
            except (requests.RequestException, ValueError):
                raise SyncError('The server cannot reach Audiobookshelf.')
            token = found.get('accessToken') or found.get('token')
            if found.get('refreshToken'):
                renew = dict(refresh=found['refreshToken'], signed=str(int(time.time() * 1000)))
            if not token:
                raise SyncError('Audiobookshelf rejected that sign-in.')
    elif not token and not public:
        # The key already mounted for library search.
        try:
            token = Path('/settings/orbit.key').read_text().strip()
        except OSError:
            pass
    if not isinstance(token, str) or not token or len(token) > 4000 or not token.isascii() or any(c.isspace() for c in token):
        raise SyncError('Enter an API key.' if service == 'bookorbit' else 'Enter an API key or your sign-in.')
    connection = dict(url=url, token=token, public=public, **renew)
    if service == 'audiobookshelf':
        me = call(service, connection, 'GET', '/api/me') or {}
        label = me.get('username') if isinstance(me, dict) else ''
        if not label:
            raise SyncError('That address does not answer like Audiobookshelf.')
    else:
        if call(service, connection, 'GET', '/api/v1/libraries') is None:
            raise SyncError('That address does not answer like BookOrbit.')
    connection['name'] = label
    def replace(a):
        a.setdefault('connections', {})[service] = connection
        a.get('status', {}).pop(service, None)
        for record in a.get('items', {}).values():
            record.get('seen', {}).pop(service, None)
    change(user, replace)


def install(app):
    @app.post('/progress')
    def progress():
        data, user = request.json, profiles.request_key()
        action = data.get('action')
        now = int(time.time() * 1000)
        try:
            if action in ('save', 'reset'):
                item_id = str(data.get('item') or '')
                if not re.fullmatch('[0-9a-f]{32}', item_id):
                    abort(400)
                directory, _, _ = library._locate(item_id)
                record = clean(data.get('record') if action == 'save' else {'reset': True, 'at': data.get('at')}, now)

                completed = False

                def keep(a):
                    nonlocal completed
                    current = a.setdefault('items', {}).get(item_id)
                    if current and current.get('at', 0) >= record['at']:
                        return {k: v for k, v in current.items() if k != 'seen'}
                    a['items'][item_id] = dict(record, seen=(current or {}).get('seen', {}))
                    completed = (action=='save' and record.get('fileDone') and record['done']>=1
                                 and not ((current or {}).get('fileDone') and current.get('done',0)>=1))
                newer = change(user, keep)
                if connections(user):
                    wake(user, item_id)
                if completed:
                    import series
                    series.track_finished(user, directory, item_id)
                return jsonify(ok=True, newer=newer)
            if action == 'pull':
                item_id = str(data.get('item') or '')
                status = account(user).get('status', {})
                last = max([s.get('at', 0) for s in status.values()] or [0])
                if connections(user):
                    # Opening a title waits for its latest position, unless a long pass is running.
                    if re.fullmatch('[0-9a-f]{32}', item_id):
                        if not busy(user):
                            run(user, {item_id})
                    elif now - last > 30_000:
                        # Usually quick; a long pass carries on without the browser.
                        thread = start(user)
                        if thread:
                            thread.join(8)
                    wake(user, item_id)
                return jsonify(items=positions(user), now=int(time.time() * 1000))
            if action == 'status':
                return jsonify(overview(user))
            service = data.get('service')
            if action == 'syncnow':
                start(user)
                return jsonify(overview(user))
            if not isinstance(service, str) or service not in SERVICES:
                abort(400)
            if action == 'connect':
                connect(user, service, data)
                start(user)
                wake(user, '')
            elif action == 'disconnect':
                change(user, lambda a: a.setdefault('connections', {}).__setitem__(service, {'off': True}))
            else:
                abort(400)
            return jsonify(overview(user))
        except SyncError as error:
            return jsonify(error=str(error)), 400
        except OSError as error:
            print('sync', type(error).__name__, error, flush=True)
            return jsonify(error='The server cannot write to /settings. Check the volume permissions.'), 400
