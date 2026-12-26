"""Manga series views over independently owned chapter releases."""
import hashlib
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor

from flask import abort, jsonify, request, url_for
from werkzeug.exceptions import HTTPException

import chapters
import profiles
import server

_pool = ThreadPoolExecutor(2)
_queued = set()
_lock = threading.Lock()


def describe(metadata, title, author):
    stored = metadata.get('chapterSeries')
    if isinstance(stored, dict) and isinstance(stored.get('title'), str):
        book = stored
        number = chapters.number(metadata.get('chapterNumber'))
        volume = chapters.number(metadata.get('chapterVolume'))
        label = str(metadata.get('chapterLabel') or '')[:220]
    else:
        match = chapters.CHAPTER.search(title)
        if not match:
            return None
        name = title[:match.start()].strip(' ·–—:-_([#')
        if not name:
            return None
        book = dict(title=name, author=author)
        number, volume, label = chapters.number(match[1]), None, ''
    # A title and creator together also group pre-existing chapters without catalog IDs.
    from trackers import plain
    key = plain(book['title']), plain(book.get('author'))
    if not key[0]:
        return None
    stored_key = metadata.get('chapterSeriesKey')
    ident = stored_key if isinstance(stored_key,str) and re.fullmatch(r'series-[0-9a-f]{32}',stored_key) else (
        'series-' + hashlib.sha256('\0'.join(key).encode()).hexdigest()[:32])
    return dict(id=ident, title=book['title'], author=book.get('author') or author, number=number, volume=volume, label=label)


def from_directory(directory):
    import library
    if '[manga]' not in directory.name.casefold():
        return None
    metadata = library._metadata(directory)
    title, author = library._title_from_folder(directory.name)
    fields = library.library_tools.values(metadata)
    return describe(metadata, fields.get('title', title), fields.get('authors', author))


def identity_for(book):
    """Reuse the profile's series identity even if the catalog changes the display title."""
    from pathlib import Path
    from trackers import plain
    import library

    wanted = {plain(book['title']), *(plain(alias) for alias in book.get('aliases') or [])}
    author = plain(book.get('author'))
    by_name = set()
    for entry in library.directories():
        directory = Path(entry.path)
        if '[manga]' not in entry.name.casefold() or not profiles.visible(directory):
            continue
        metadata = library._metadata(directory)
        fields = library.library_tools.values(metadata)
        title, creator = library._title_from_folder(entry.name)
        chapter = describe(metadata, fields.get('title', title), fields.get('authors', creator))
        if not chapter:
            continue
        previous = metadata.get('chapterSeries') or {}
        if book.get('id') and previous.get('id') == book['id']:
            return chapter['id']
        if author and author == plain(chapter['author']) and (
                wanted & {plain(chapter['title']), *(plain(alias) for alias in previous.get('aliases') or [])}):
            by_name.add(chapter['id'])
    if len(by_name) == 1:
        return by_name.pop()
    return None


def group(items):
    from library import natural_key
    result = {}
    for item in items:
        chapter = item.get('chapter')
        if chapter:
            folder = result.setdefault(chapter['id'], dict(id=chapter['id'], title=chapter['title'],
                                                           author=chapter['author'], cover='', chapters=[],
                                                           custom=bool(chapter.get('custom')),
                                                           auto=bool(chapter.get('auto')),
                                                           kind=item.get('kind') or 'manga'))
            folder['chapters'].append(item)
    import folders
    for folder in result.values():
        folder['chapters'].sort(key=lambda i: (
            float(i['chapter']['number']) if i['chapter']['number'] is not None else float('inf'),
            float(i['chapter']['volume']) if i['chapter']['volume'] is not None else float('inf'),
            natural_key(i['title'])))
        rank = {ident: index for index, ident in enumerate(folders.sequence(folder['id']))}
        if rank:
            folder['chapters'].sort(key=lambda i: rank.get(i['id'], len(rank)))
        kinds = [item.get('kind') for item in folder['chapters'] if item.get('kind')]
        if kinds:
            folder['kind'] = max(set(kinds), key=kinds.count)
        folder['cover'] = url_for('aio_series_cover', series_id=folder['id'])
    return result


def locate(series_id):
    import library
    found = group(library._library_items()).get(series_id)
    if found is None:
        abort(404)
    return found


_found = {}
_scan = threading.Lock()


def remembered(series_id):
    """A series for its cover. One scan of the library serves a whole page of covers."""
    import library
    found, key = _found, (profiles.current.get(), library.ROOT)
    with _scan:
        stamp = [root.stat().st_mtime_ns if root.is_dir() else 0 for root in (library.ROOT, library.storage_root())]
        entry = found.get(key)
        if not entry or entry[0] != stamp or entry[1] < time.monotonic() or series_id not in entry[2]:
            entry = found[key] = stamp, time.monotonic() + 15, group(library._library_items())
    if series_id not in entry[2]:
        abort(404)
    return entry[2][series_id]


def book_for(folder):
    import library
    index = library._directory_index()
    for item in folder['chapters']:
        metadata = library._metadata(library._locate(item['id'], index)[0])
        book = metadata.get('chapterSeries')
        if isinstance(book, dict) and book.get('id'):
            return book
    kind = folder.get('kind') or (folder['chapters'][0].get('kind') if folder['chapters'] else 'manga')
    first = folder['chapters'][0] if folder['chapters'] else {}
    return dict(id=folder['id'], kind=kind or 'manga', title=folder['title'] or first.get('title') or '',
                author=folder['author'] or first.get('author') or '', aliases=[], metadata={})


def title_folder(folder):
    return bool(folder.get('custom') or folder.get('auto') or folder.get('kind') not in (None, 'manga'))


def visible_gaps(folder, book):
    if title_folder(folder):
        return []
    owned = {entry['chapter']['number'] for entry in folder['chapters']}
    whole = [int(n) for n in owned if n and n.isdigit() and int(n) <= 5000]
    observed = max(whole, default=0)
    total = str((book.get('metadata') or {}).get('Chapters') or '')
    end = int(total) if total.isdigit() and int(total) <= 5000 else observed
    return [str(n) for n in range(1, max(observed, end) + 1) if str(n) not in owned]


def with_positions(folder, user):
    import sync
    positions = sync.positions(user)
    finished = []
    for item in folder['chapters']:
        record = positions.get(item['id'], {})
        item['read'] = bool(not record.get('reset') and record.get('done', 0) >= 1)
        item['progress'] = record
        if item['read']:
            finished.append(item['id'])
    unread = [item for item in folder['chapters'] if not item['read']]
    recent = max(unread, key=lambda i: 0 if i['progress'].get('reset') else i['progress'].get('at', 0), default=None)
    folder.update(continueId=recent['id'] if recent else None, readCount=len(finished))
    return finished


def personal_cover(directory):
    marker = directory / '.aio-cover'
    if marker.is_file() and not marker.is_symlink() and marker.stat().st_size <= 20:
        return marker.read_text(errors='ignore') in ('cover.jpg', 'cover.png', 'cover.webp')
    return False


def cover_page(user, item_id, selection=None):
    if user is None:
        return None
    path = profiles.connections_file(user).with_suffix('.chapter-covers')
    with profiles.lock:
        choices = server._load(path)
        if selection is not None:
            if selection:
                choices[item_id] = selection
            else:
                choices.pop(item_id, None)
            path.parent.mkdir(exist_ok=True)
            server._store(path, choices)
        return choices.get(item_id)


def track_item(directory):
    info = from_directory(directory)
    if not info:
        return None
    import library
    book = library._metadata(directory).get('chapterSeries') or {}
    anilist = re.fullmatch(r'AniList:([1-9][0-9]{0,8})', str(book.get('id') or ''))
    number, volume = info['number'], info['volume']
    return dict(anilistId=int(anilist[1]) if anilist else None,id=info['id'], title=info['title'], author=info['author'], kind='manga', files=2,
                done=1, fileDone=True, chapterNumber=number, chapterVolume=volume,
                file='Chapter '+number if number else 'Volume '+volume if volume else '')


def track_finished(user, directory, item_id):
    import trackers
    item = track_item(directory)
    if not item or not trackers.read().get(user, {}).get('services', {}).get('anilist'):
        return
    key = user, item_id
    with _lock:
        if key in _queued or len(_queued) >= 64:
            return
        _queued.add(key)

    def send():
        try:
            if user in server.identities() or user in profiles.state().get('admins', []):
                trackers.sync(user, item)
        finally:
            with _lock:
                _queued.discard(key)
    _pool.submit(send)
    return True


def install(app, remove, listing):
    import library
    import library_tools

    @app.after_request
    def library_changed(response):
        global _found
        if request.method == 'POST' and (request.path in ('/folders', '/job') or request.path.startswith('/library/')):
            _found = {}
        return response

    @app.post('/library/series/<series_id>')
    def aio_series(series_id):
        folder = locate(series_id)
        user = profiles.request_key()
        action = request.json.get('action', 'load')
        if action == 'delete-read':
            deleted, failed = [], {}
            entries = listing()
            folder = locate(series_id)
            index = library._directory_index()
            for ident in with_positions(folder, user):
                try:
                    directory = library._locate(ident, index)[0]
                except HTTPException:
                    continue  # Deleted elsewhere meanwhile.
                error = remove(directory, entries)
                if error:
                    failed[ident] = error
                else:
                    deleted.append(ident)
                    cover_page(user, ident, {})
            return jsonify(deleted=deleted, failed=failed)
        if action not in ('load', 'find-chapter', 'gaps', 'details'):
            abort(400)
        book = book_for(folder)
        titles = title_folder(folder)
        if action == 'details':
            request.user.setdefault('catalog', {})[book['id']] = book
            return jsonify(book=book)
        if action == 'find-chapter':
            if titles:
                abort(400)
            number = chapters.number(request.json.get('number'))
            if number is None:
                abort(400, description='Enter a chapter number.')
            request.user.setdefault('catalog', {})[book['id']] = book
            return jsonify(book=book, number=number)
        if action == 'gaps':
            if titles:
                return jsonify(gaps=[])
            gaps = set(visible_gaps(folder, book))
            if book['id'].startswith(('AniList:', 'MyAnimeList:')):
                owned = {entry['chapter']['number'] for entry in folder['chapters']}
                gaps.update(set(chapters.known_numbers(book)) - owned)
            return jsonify(gaps=sorted(gaps, key=float)[:5000])
        with_positions(folder, user)
        return jsonify(series=folder, gaps=visible_gaps(folder, book))

    @app.get('/library/series/<series_id>/cover')
    def aio_series_cover(series_id):
        if not request.user:
            abort(401)
        folder = remembered(series_id)
        manual = library_tools.private_item_path(series_id,'.cover')
        if manual.is_file() and not manual.is_symlink():
            return library_tools.cover_response(manual)
        index = library._directory_index()
        for item in folder['chapters']:
            directory, _, cover = library._locate(item['id'], index)
            if cover:
                return library.cover_file(directory / cover.name)
        first = folder['chapters'][0]
        directory, _, _ = library._locate(first['id'], index)
        try:
            return library.chapter_image(first['id'])
        except (HTTPException, OSError, ValueError, RuntimeError):
            return library.automatic_cover(directory, library._metadata(directory), folder.get('kind') or 'manga')

    @app.post('/library/series/<series_id>/covers')
    def aio_series_cover_choices(series_id):
        folder = locate(series_id)
        endpoint = '/library/series/'+series_id
        data = request.json if isinstance(request.json, dict) else {}
        action = data.get('action', 'search')
        if action in ('upload', 'member'):
            key = library_tools.private_item_path(series_id, '.cover')
            try:
                if action == 'member':
                    item_id = str(data.get('item') or '')
                    if item_id not in {chapter['id'] for chapter in folder['chapters']}:
                        abort(400)
                    image = library.stored_cover_bytes(item_id)
                    if not image:
                        raise ValueError()
                else:
                    raw = data.get('image')
                    if not isinstance(raw, str) or not raw.startswith(('data:image/jpeg;base64,', 'data:image/png;base64,', 'data:image/webp;base64,')):
                        abort(400)
                    import base64
                    image = base64.b64decode(raw.split(',', 1)[1], validate=True)
                if not image or len(image) > 5 << 20:
                    raise ValueError()
                import covers
                covers.dimensions(image)
                if not image.startswith((b'\xff\xd8\xff', b'\x89PNG\r\n\x1a\n', b'RIFF')):
                    raise ValueError()
                key.parent.mkdir(parents=True, exist_ok=True)
                library_tools.atomic(key, image)
            except HTTPException:
                raise
            except Exception:
                return jsonify(error='Choose a JPEG, PNG or WebP cover.'), 400
            return jsonify(ok=True, cover=endpoint+'/cover')
        return library_tools.cover_action(request.user,series_id,book_for(folder),endpoint,endpoint+'/cover')

    @app.get('/library/series/<series_id>/covers/<candidate>')
    def aio_series_cover_candidate(series_id,candidate):
        if not request.user:
            abort(401)
        remembered(series_id)
        return library_tools.preview_candidate(request.user,series_id,candidate)

    @app.post('/library/<item_id>/chapter-cover')
    def aio_chapter_cover(item_id):
        directory, _, _ = library._locate(item_id)
        if not from_directory(directory):
            abort(404)
        user = profiles.request_key()
        data = request.json
        page = data.get('page')
        file = data.get('file', 0)
        if data.get('action') == 'reset':
            cover_page(user, item_id, {})
        elif data.get('action', 'save') == 'save':
            if type(page) is not int or type(file) is not int or page < 0 or file < 0:
                abort(400, description='Choose a file and page.')
            library.chapter_image(item_id, file, page)
            cover_page(user, item_id, dict(file=file, page=page))
        else:
            abort(400)
        return jsonify(ok=True, cover=url_for('aio_library_cover', item_id=item_id))
