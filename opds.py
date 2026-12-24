"""OPDS catalogs such as Komga, Kavita and Calibre-Web as comic and manga sources."""
import base64
import hashlib
import re
import xml.etree.ElementTree as ET
from urllib.parse import quote, unquote, urljoin, urlsplit, urlunsplit

import urllib3

import connections
import matching

ATOM = '{http://www.w3.org/2005/Atom}'
ACQUIRE = 'http://opds-spec.org/acquisition'
FILES = 2 << 30
_VOLUME = re.compile(r'(?<![^\W_])(?:vol(?:ume)?|band|tome|v)[\s._#-]*(\d{1,4})(?!\d)', re.I)


_NUMBERED = re.compile(r'(?<![^\W_])(?:chapter|chap|ch|c|kapitel|kap|vol(?:ume)?|v|band|tome)[\s._#-]*\d', re.I)


class Unreachable(RuntimeError):
    pass


def header(username, password):
    if not username and not password:
        return ''
    return 'Basic ' + base64.b64encode(f'{username}:{password}'.encode()).decode()


def check_address(url):
    """Say how to allow a server at home, instead of failing without a reason."""
    if connections.trusted(url):
        return
    u = urlsplit(url)
    home = ValueError(f'To use a server in your home network, add {u.scheme}://{u.netloc} to SOURCE_ORIGINS and restart.')
    if u.scheme != 'https':
        raise home
    try:
        connections.public(u.hostname, u.port or 443)
    except ValueError:
        raise home from None


def _headers(auth):
    return {'Authorization': auth} if auth else None


def feed(url, auth, shared=False):
    try:
        with connections.stream(url, _headers(auth), shared=shared) as r:
            data = r.read((8 << 20) + 1, decode_content=True)
    except (urllib3.exceptions.HTTPError, OSError):
        # The address can carry an API key, so it is not repeated.
        raise Unreachable('The catalog could not be reached.') from None
    if len(data) > 8 << 20:
        raise ValueError('The catalog page is too large.')
    if b'<!DOCTYPE' in data or b'<!ENTITY' in data:
        raise ValueError('That link is not an OPDS catalog.')
    try:
        root = ET.fromstring(data)
    except ET.ParseError:
        raise ValueError('That link is not an OPDS catalog.') from None
    if root.tag not in (ATOM + 'feed', '{http://a9.com/-/spec/opensearch/1.1/}OpenSearchDescription'):
        raise ValueError('That link is not an OPDS catalog.')
    return root


def _link(base, href):
    """Stay on the configured server, so the sign-in never goes anywhere else."""
    origin, target = urlsplit(base), urlsplit(urljoin(base, href))
    return urlunsplit((origin.scheme, origin.netloc, target.path, target.query, ''))


def configure(url, username='', password=''):
    """A source entry for a catalog. Raises when it cannot be searched."""
    check_address(url)
    auth = header(username, password)
    root = feed(url, auth)
    name = (root.findtext(ATOM + 'title') or urlsplit(url).hostname).strip()[:80]
    search_template(url, auth, root)
    return dict(adapter='opds', series=hashlib.sha256(url.encode()).hexdigest()[:16], index='',
                name='OPDS · ' + name, feed=url, auth=auth)


def search_template(url, auth, root=None, shared=False):
    root = feed(url, auth, shared) if root is None else root
    links = [x for x in root.findall(ATOM + 'link') if x.get('rel') == 'search' and x.get('href')]
    for link in links:
        href = link.get('href')
        if '{searchTerms}' in href:
            return _link(url, href.replace('{searchTerms}', 'aioterms')).replace('aioterms', '{searchTerms}')
    for link in links:
        if 'opensearchdescription' in (link.get('type') or ''):
            address = _link(url, link.get('href'))
            for node in feed(address, auth, shared).iter('{http://a9.com/-/spec/opensearch/1.1/}Url'):
                template = node.get('template', '')
                if 'atom' in node.get('type', '') and '{searchTerms}' in template:
                    return _link(address, template.replace('{searchTerms}', 'aioterms')).replace('aioterms', '{searchTerms}')
    raise ValueError('This catalog offers no search, so titles cannot be found in it.')


def _entries(base, root):
    """(title, folder address or '', file (address, kind) or None) for each entry."""
    for node in root.findall(ATOM + 'entry'):
        title = (node.findtext(ATOM + 'title') or '').strip()
        folder, files = '', []
        for link in node.findall(ATOM + 'link'):
            href, rel, mime = link.get('href'), link.get('rel') or '', (link.get('type') or '').lower()
            if not href:
                continue
            if rel.startswith(ACQUIRE):
                kind = ('pdf' if 'pdf' in mime else 'epub' if 'epub' in mime else
                        'cbr' if 'rar' in mime or 'cbr' in mime else 'cbz' if 'zip' in mime or 'cbz' in mime else '')
                if kind != 'epub':
                    files.append((('cbz', 'cbr', 'pdf', '').index(kind), _link(base, href), kind))
            elif 'atom+xml' in mime and rel not in ('self', 'start', 'search', 'up', 'next', 'alternate'):
                folder = folder or _link(base, href)
        best = min(files) if files else None
        if best and not _NUMBERED.search(title):
            # Kavita names single chapters after the series; the number is only in the file name.
            name = unquote(urlsplit(best[1]).path.rsplit('/', 1)[-1]).rsplit('.', 1)[0]
            if _NUMBERED.search(name):
                title = name
        if title and (folder or best):
            yield title, folder, (best[1], best[2]) if best else None


def _pages(url, auth, shared):
    """All entries of a feed, following its next pages."""
    seen = set()
    while url and url not in seen and len(seen) < 40:
        seen.add(url)
        root = feed(url, auth, shared)
        yield from _entries(url, root)
        url = next((_link(url, x.get('href')) for x in root.findall(ATOM + 'link')
                    if x.get('rel') == 'next' and x.get('href')), '')


def _natural(text):
    return [int(x) if x.isdigit() else x.casefold() for x in re.split(r'(\d+)', text)]


def books(entry, queries, wanted, normalize):
    """The files of the series in the catalog, as (title, address, kind)."""
    auth = entry.get('auth', '')
    shared = entry.get('shared', False)
    template = search_template(entry['feed'], auth, shared=shared)
    found = {}
    for query in queries:
        for title, folder, file in _pages(template.replace('{searchTerms}', quote(query, safe='')), auth, shared):
            if file:
                # A single book: its name is the series plus a volume or chapter number.
                series = re.split(r'(?i)\s*(?:[-–:,(]\s*)?(?:#|\b(?:vol|volume|band|tome|chapter|ch|c|v)[\s._#-]*)\d', title)[0]
                if normalize(title) in wanted or normalize(series) in wanted:
                    found[file[0]] = (title, *file)
            elif normalize(title) in wanted:
                for name, deeper, book in _pages(folder, auth, shared):
                    if book:
                        found[book[0]] = (name, *book)
                    elif deeper:
                        for inner, _, item in _pages(deeper, auth, shared):
                            if item:
                                found[item[0]] = (inner, *item)
        if found:
            break
    return sorted(found.values(), key=lambda x: _natural(x[0]))


def numbers(title, chapter_pattern):
    """(chapter number or None, volume number or None) named by a book title."""
    chapter, volume = chapter_pattern.search(title), _VOLUME.search(title)
    return chapter[1] if chapter else None, volume[1] if volume else None


def download(entry, address, kind, folder, update):
    """Save one book. Returns nothing; the file is named chapter.cbz, .cbr or .pdf."""
    part = folder / 'chapter.part'
    try:
        with connections.stream(address, _headers(entry.get('auth', '')), shared=entry.get('shared', False)) as r, part.open('xb') as out:
            total, size = int(r.headers.get('Content-Length') or 0), 0
            for block in r.stream(1 << 20, decode_content=True):
                size += len(block)
                if size > FILES:
                    raise RuntimeError('File too large')
                out.write(block)
                update(int(90 * size / total) if 0 < size <= total else None, f'{size >> 20} MiB downloaded')
    except (urllib3.exceptions.HTTPError, OSError):
        raise RuntimeError('Download from the catalog failed.') from None
    with part.open('rb') as handle:
        head = handle.read(4)
    suffix = {b'PK\x03\x04': 'cbz', b'Rar!': 'cbr', b'%PDF': 'pdf'}.get(head)
    if not suffix:
        raise RuntimeError('The catalog did not deliver a comic file.')
    part.rename(folder / ('chapter.' + suffix))
