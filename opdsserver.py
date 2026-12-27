"""The own library as an OPDS catalog, so KOReader, Thorium and other readers can open it.

Readers sign in with the username and the app password or account password (HTTP Basic)."""
import hashlib
import time
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from threading import Lock
from urllib.parse import urlencode

from flask import Response, abort, request

import library
import portal
import profiles
import server

PAGE = 50
ATOM = 'http://www.w3.org/2005/Atom'
FEED = 'application/atom+xml;profile=opds-catalog;kind='
KINDS = {'ebook': 'Books', 'comic': 'Comics', 'manga': 'Manga', 'audio': 'Audiobooks'}
TYPES = {'epub': 'application/epub+zip', 'pdf': 'application/pdf', 'mobi': 'application/x-mobipocket-ebook',
         'azw3': 'application/vnd.amazon.ebook', 'cbz': 'application/vnd.comicbook+zip',
         'cbr': 'application/vnd.comicbook-rar', 'mp3': 'audio/mpeg', 'm4b': 'audio/mp4', 'm4a': 'audio/mp4',
         'opus': 'audio/ogg', 'ogg': 'audio/ogg', 'flac': 'audio/flac', 'txt': 'text/plain',
         'fb2': 'application/x-fictionbook+xml'}
# Hashing a password is slow on purpose, and a reader sends it with every request.
_known = {}
_known_lock = Lock()
REMEMBER = 300

ET.register_namespace('', ATOM)


def _challenge(code=401, text='Sign in with your AIOBooks account.'):
    return Response(text, code, {'WWW-Authenticate': 'Basic realm="AIOBooks", charset="UTF-8"'}, mimetype='text/plain')


def _account(limits):
    """The profile behind the Basic sign-in, or an answer that asks for it."""
    given = request.authorization
    if not given or given.type != 'basic' or not given.username or not given.password:
        abort(_challenge())
    accounts = server.users()
    name = server.find_name(given.username, accounts)
    row = accounts.get(name) if name is not None else None
    # Random and checked directly, never cached, so a new one takes effect at once.
    if row and portal.matches(server.identity(name, row), given.password):
        return name, server.identity(name, row)
    proof = hashlib.sha256('\0'.join((given.username, given.password, server.generation(row) if row else '')).encode()).hexdigest()
    with _known_lock:
        if row and _known.get(proof, 0) > time.monotonic():
            return name, server.identity(name, row)
    key = given.username.casefold()[:64]
    if not limits.allow('login', [(request.remote_addr, 50), (key, 10), ('all', 240)], 300):
        abort(_challenge(429, 'Too many attempts. Wait a few minutes.'))
    if not server.password_matches(row, given.password):
        abort(_challenge())
    limits.passed('login', 1, key)
    with _known_lock:
        if len(_known) >= 256:
            _known.clear()
        _known[proof] = time.monotonic() + REMEMBER
    return name, server.identity(name, row)


def _node(parent, tag, text=None, **attributes):
    node = ET.SubElement(parent, '{%s}%s' % (ATOM, tag), attributes)
    if text is not None:
        node.text = ''.join(c for c in str(text) if c >= ' ' or c in '\n\t')
    return node


def _stamp(seconds):
    return datetime.fromtimestamp(max(0, seconds), timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def _feed(title, path, kind, updated=None):
    feed = ET.Element('{%s}feed' % ATOM)
    _node(feed, 'id', 'urn:aiobooks:' + path)
    _node(feed, 'title', title)
    _node(feed, 'updated', _stamp(updated or time.time()))
    _node(feed, 'link', rel='self', href=path, type=FEED + kind)
    _node(feed, 'link', rel='start', href='/opds', type=FEED + 'navigation')
    _node(feed, 'link', rel='search', href='/opds/search?q={searchTerms}', type='application/atom+xml')
    return feed


def _send(feed, kind):
    return Response(b'<?xml version="1.0" encoding="UTF-8"?>' + ET.tostring(feed), mimetype=None,
                    content_type=FEED + kind + ';charset=utf-8')


def _listing(title, items, path, params):
    page = max(0, request.args.get('page', 0, type=int))
    feed = _feed(title, path, 'acquisition', max((i['added'] for i in items), default=0))
    if (page + 1) * PAGE < len(items):
        _node(feed, 'link', rel='next', href=path + '?' + urlencode(dict(params, page=page + 1)), type=FEED + 'acquisition')
    for item in items[page * PAGE:(page + 1) * PAGE]:
        entry = _node(feed, 'entry')
        _node(entry, 'id', 'urn:aiobooks:item:' + item['id'])
        _node(entry, 'title', item['title'])
        _node(entry, 'updated', _stamp(item['added']))
        if item['author']:
            _node(_node(entry, 'author'), 'name', item['author'])
        if item.get('language'):
            _node(entry, 'summary', KINDS.get(item['kind'], '') + ' · ' + item['language'])
        if item['cover']:
            href = '/opds/cover/' + item['id']
            for rel in ('http://opds-spec.org/image', 'http://opds-spec.org/image/thumbnail'):
                _node(entry, 'link', rel=rel, href=href, type='image/jpeg')
        for index, file in enumerate(item['files']):
            _node(entry, 'link', rel='http://opds-spec.org/acquisition', href=f'/opds/file/{item["id"]}/{index}',
                  type=TYPES.get(file['ext'], 'application/octet-stream'), title=file['name'])
    return _send(feed, 'acquisition')


def install(app, limits):
    def enter():
        name, key = _account(limits)
        request.username, request.profile = name, key
        request.user = dict(username=name, account=key, until=time.time() + 60)
        # reset_profile restores the context that was there before this request.
        profiles.current.set(key)

    @app.get('/opds')
    def opds_root():
        enter()
        feed = _feed('AIOBooks', '/opds', 'navigation')
        shelves = [('new', 'Recently added', '/opds/new')] + [(k, v, '/opds/kind/' + k) for k, v in KINDS.items()]
        for ident, title, href in shelves:
            entry = _node(feed, 'entry')
            _node(entry, 'id', 'urn:aiobooks:shelf:' + ident)
            _node(entry, 'title', title)
            _node(entry, 'updated', _stamp(time.time()))
            _node(entry, 'link', rel='subsection', href=href, type=FEED + 'acquisition')
        return _send(feed, 'navigation')

    @app.get('/opds/new')
    def opds_new():
        enter()
        items = sorted(library._library_items(), key=lambda i: -i['added'])[:200]
        return _listing('Recently added', items, '/opds/new', {})

    @app.get('/opds/kind/<kind>')
    def opds_kind(kind):
        enter()
        if kind not in KINDS:
            abort(404)
        return _listing(KINDS[kind], library._library_items(kind), '/opds/kind/' + kind, {})

    @app.get('/opds/search')
    def opds_search():
        enter()
        query = request.args.get('q', '')[:120]
        return _listing('Search results', library._library_items('', query), '/opds/search', dict(q=query))

    @app.get('/opds/cover/<item_id>')
    def opds_cover(item_id):
        enter()
        return app.view_functions['aio_library_cover'](item_id=item_id)

    @app.get('/opds/file/<item_id>/<int:file_index>')
    def opds_file(item_id, file_index):
        enter()
        response = app.make_response(app.view_functions['aio_library_media'](item_id=item_id, file_index=file_index))
        _, files, _ = library._locate(item_id)
        # A title that is still loading must not be saved as the book.
        if response.status_code < 300:
            response.headers.set('Content-Disposition', 'attachment', filename=files[file_index][0])
        return response
