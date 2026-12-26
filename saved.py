"""Profile bookmarks, followed authors, hidden titles, and reading goals."""
import json
import os
import re
import tempfile
import threading
import time
import unicodedata
from concurrent.futures import Future, ThreadPoolExecutor, wait
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

import profiles
from flask import abort, jsonify, request

import catalog
import library_tools

store = Path('/settings/saved.json')
lock = threading.RLock()
KINDS = ('audio', 'ebook', 'comic', 'manga')
_news_lock = threading.Lock()
_news_cache: dict[str, tuple[float, list[dict]]] = {}
_news_pool = ThreadPoolExecutor(8)
_news_pending: dict[str, Future[list[dict]]] = {}


def read():
    try:
        data = json.loads(store.read_text())
        if not isinstance(data, dict):
            raise ValueError('Saved library file must contain an object')
        return data
    except FileNotFoundError:
        return {}


def write(data):
    temp = tempfile.NamedTemporaryFile(mode='w', dir=store.parent, delete=False)
    path = Path(temp.name)
    try:
        with temp:
            json.dump(data, temp, allow_nan=False)
        os.replace(path, store)
    finally:
        path.unlink(missing_ok=True)


def state():
    return dict(wishlist=[], authors=[], hidden=[], yearGoal=0, goals={}, mangaUnit='chapter', finished=[], ratings=[])


def field(data, name, limit, required=True, *, strip=False):
    value = data.get(name, '')
    if not isinstance(value, str):
        abort(400)
    if strip:
        value = value.strip()
    if required and not value.strip():
        abort(400)
    return value[:limit]


def bounded(value, depth=0):
    if depth > 16:
        abort(400)
    if isinstance(value, str):
        return value[:6000]
    if isinstance(value, dict):
        if any(len(key) > 256 for key in value):
            abort(400)
        return {key: bounded(item, depth + 1) for key, item in value.items()}
    if isinstance(value, list):
        return [bounded(item, depth + 1) for item in value]
    return value


def book_entry(data, action):
    book = data.get('book')
    if not isinstance(book, dict):
        abort(400)
    entry = dict(id=field(book, 'id', 512), title=field(book, 'title', 6000, action == 'wish'),
                 author=field(book, 'author', 6000, False))
    if action == 'hide':
        return entry
    if book.get('kind') not in KINDS or not isinstance(book.get('cover', ''), str):
        abort(400, description='Invalid book kind or cover.')
    entry = dict(bounded(book), **entry, added=int(time.time() * 1000))
    try:
        if len(json.dumps(entry, allow_nan=False).encode()) > 32768:
            abort(413)
    except ValueError:
        abort(400)
    return entry


def normal(value):
    return ' '.join(unicodedata.normalize('NFKC', value).casefold().split())


def update(rows, key, identify, entry, limit=None):
    if entry is None:
        remaining = [row for row in rows if identify(row) != key]
        if len(remaining) == len(rows):
            return False
        rows[:] = remaining
    else:
        if any(identify(row) == key for row in rows):
            return False
        rows.insert(0, entry)
        if limit is not None:
            del rows[limit:]
    return True


def change(account, action, data):
    if action in ('wish', 'unwish', 'hide', 'unhide'):
        entry = book_entry(data, action) if action in ('wish', 'hide') else None
        key = entry['id'] if entry else field(data, 'id', 512)
        rows, limit = (account['wishlist'], 500) if action in ('wish', 'unwish') else (account['hidden'], 1000)
        return update(rows, key, lambda row: row['id'], entry, limit)
    elif action in ('follow', 'unfollow'):
        name = field(data, 'author', 300, strip=True)
        entry = dict(name=name, since=int(time.time() * 1000)) if action == 'follow' else None
        return update(account['authors'], normal(name), lambda row: normal(row['name']), entry, 100)
    elif action == 'mangaunit':
        unit = data.get('unit')
        if unit not in ('chapter', 'series'):
            abort(400)
        changed = account['mangaUnit'] != unit
        account['mangaUnit'] = unit
        return changed
    elif action == 'goal':
        books, kind = data.get('books'), data.get('kind')
        # One goal for everything, or one of its own for a format (manga chapters add up fast).
        if type(books) is not int or not 0 <= books <= (20000 if kind == 'manga' else 1000):
            abort(400)
        if kind is not None:
            if kind not in KINDS:
                abort(400)
            goals = dict(account['goals'])
            if goals.get(kind, 0) == books:
                return False
            goals[kind] = books
            account['goals'] = {key: value for key, value in goals.items() if value}
            return True
        if account['yearGoal'] == books:
            return False
        account['yearGoal'] = books
        return True
    elif action in ('rate', 'unrate'):
        parts = field(data, 'key', 2048).split('|')
        if len(parts) != 2 or not normal(parts[0]):
            abort(400)
        key = '|'.join(map(normal, parts))
        rows = account['ratings']
        previous = next((row for row in rows if row['key'] == key), None)
        if action == 'unrate':
            return update(rows, key, lambda row: row['key'], None)
        stars, kind = data.get('stars'), data.get('kind')
        if type(stars) is not int or not 1 <= stars <= 5 or kind not in KINDS:
            abort(400)
        if previous and previous['stars'] == stars:
            return False
        if previous:
            rows.remove(previous)
        rows.insert(0, dict(key=key, stars=stars, kind=kind, title=field(data, 'title', 600),
                            author=field(data, 'author', 600, False), at=int(time.time() * 1000)))
        del rows[5000:]
        return True
    elif action in ('finish', 'unfinish'):
        parts = field(data, 'key', 2048).split('|')
        if len(parts) != 2 or not normal(parts[0]):
            abort(400)
        key = '|'.join(map(normal, parts))
        entry = None
        if action == 'finish':
            at = data.get('at')
            kind = data.get('kind')
            if type(at) is not int or not 0 <= at <= 253402300799999 or kind not in KINDS:
                abort(400)
            entry = dict(key=key, title=field(data, 'title', 6000),
                         author=field(data, 'author', 6000, False), kind=kind, at=at)
        return update(account['finished'], key, lambda row: row['key'], entry)
    else:
        abort(400)


def publication(book):
    metadata = book.get('metadata')
    published = metadata.get('Published') if isinstance(metadata, dict) else None
    if isinstance(published, str):
        try:
            return date.fromisoformat(published[:10])
        except ValueError:
            pass
    # Only use a year when its earliest possible date qualifies.
    try:
        return date(int(book.get('year')), 1, 1)
    except (TypeError, ValueError, OverflowError):
        return date.min


_LANGUAGE = re.compile(r'[\[(](?:bulgarian|russian|ukrainian|polish|czech|spanish|portuguese|italian|dutch|turkish|greek|'
                       r'swedish|danish|norwegian|finnish|hungarian|romanian|japanese|chinese|korean|arabic|hebrew|hindi)\b', re.I)


def other_script(author, book):
    if _LANGUAGE.search(book['title']):
        return True
    text = book['title'] + ' ' + (book.get('description') or '')[:400]
    letters = [c for c in text if c.isalpha()]
    latin = sum(c < '\u0250' for c in letters)
    return author[:1] < '\u0250' and latin < len(letters) / 2


def author_news(name):
    hits = []
    earliest = datetime.now(timezone.utc).date() - timedelta(days=180)
    key = normal(name)
    successful = 0
    for kind in KINDS:
        try:
            books = catalog.search(name, kind, 'global')
        except Exception as error:
            print('saved news', kind, type(error).__name__, flush=True)
            continue
        successful += 1
        for book in books:
            author = book.get('author') or ''
            if key != normal(author) and key not in map(normal, book.get('authorNames') or []):
                continue
            if kind == 'comic' and catalog.excluded_comic(book['title'], author):
                continue
            # Foreign-script translations of older books are not news.
            if kind != 'manga' and other_script(author, book):
                continue
            if publication(book) >= earliest:
                hits.append(dict(catalog.present(book), catalogLang='global'))
    return successful, hits


def _lookup_news(name, key):
    try:
        successful, books = author_news(name)
        if successful:
            with _news_lock:
                if len(_news_cache) >= 1024:
                    _news_cache.pop(next(iter(_news_cache)))
                ttl = 86400 if successful == len(KINDS) else 60
                _news_cache[key] = (time.monotonic() + ttl, books)
        return books
    finally:
        with _news_lock:
            _news_pending.pop(key, None)


def news(authors):
    books = []
    pending = []
    with _news_lock:
        for author in authors:
            name = author['name']
            key = normal(name)
            cached = _news_cache.get(key)
            if cached and cached[0] > time.monotonic():
                books.extend(cached[1])
                continue
            if key not in _news_pending:
                _news_pending[key] = _news_pool.submit(_lookup_news, name, key)
            pending.append(_news_pending[key])
    done, _ = wait(pending, timeout=30)
    for future in pending:
        if future not in done:
            continue
        try:
            books.extend(future.result())
        except Exception as error:
            print('saved news', type(error).__name__, flush=True)
    earliest = datetime.now(timezone.utc).date() - timedelta(days=180)
    recent = {}
    for book, published in sorted(((book, publication(book)) for book in books), key=lambda row: row[1], reverse=True):
        if published < earliest or len(recent) >= 40:
            break
        recent.setdefault((book['kind'], normal(book['short']), normal(book.get('author') or '')), book)
    return list(recent.values())


def restore_catalog(account, user, remember_books):
    known = user.get('catalog', {})
    books = []
    for entry in account['wishlist']:
        if entry['id'] in known:
            books.append(known[entry['id']])
            continue
        if entry.get('kind') not in KINDS:
            continue
        # A saved entry may come from a client. Only restore fields used as
        # text, identifiers and covers from known providers.
        book = {key: entry[key] for key in ('id', 'kind', 'title', 'author')}
        for key in ('description', 'short', 'lang', 'year'):
            value = entry.get(key)
            if isinstance(value, str) or (key == 'year' and type(value) is int):
                book[key] = value
        for key in ('aliases', 'subjects', 'authorNames'):
            value = entry.get(key)
            if isinstance(value, list):
                book[key] = [item for item in value[:20] if isinstance(item, str)]
        cover = entry.get('cover')
        if not isinstance(cover, str) or not library_tools.catalog_host(cover):
            cover = ''
        book.update(cover=cover, catalogLang='global')
        books.append(book)
    remember_books(user, [('Wishlist', books)], 'wishlist', replace=False)


def install(app, remember_books):
    @app.post('/saved')
    def saved_api():
        data, user = request.json, profiles.request_key()
        action = data.get('action')
        try:
            with lock:
                everything = read()
                stored = everything.get(user, {})
                if not isinstance(stored, dict):
                    raise ValueError('Saved profile must contain an object')
                account = dict(state(), **stored)
                if action not in ('get', 'news') and change(account, action, data):
                    everything[user] = account
                    write(everything)
        except (OSError, ValueError):
            app.logger.exception('Could not access saved library state')
            return jsonify(error='Saved library is unavailable. Check the settings volume.'), 503
        if action == 'news':
            books = news(account['authors'])
            remember_books(request.user, [('News', books)])
            return jsonify(books=books)
        if action in ('get', 'wish'):
            restore_catalog(account, request.user, remember_books)
        return jsonify(account)
