"""Small, bounded preview cache. Only server-selected Open Library IDs are accepted."""
import hashlib
import re
import subprocess
import tempfile
import threading
import time
import zipfile
import zlib
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import requests
import urllib3

ROOT=Path('/settings/covers')
_pool=ThreadPoolExecutor(4)
_lock=threading.Lock()
_tasks={}
_store=threading.Lock()
_last_clean=0
_ffmpeg=threading.BoundedSemaphore(4)
EMBEDDED_LIMIT=10<<20
# An embedded picture with this short side needs no online search.
GOOD=400
# Google's grey "image not available" picture.
PLACEHOLDERS={'0de4383ebad0adad5eeb8975cd796657','a64fa89d7ebc97075c1d363fc5fea71f'}


def cover_id(book):
    hit=re.fullmatch(r'https://covers\.openlibrary\.org/b/id/([1-9]\d{0,9})-[ML]\.jpg',book.get('cover') or '')
    return hit[1] if hit else None


def read_image(url):
    data = image(url)
    if data.startswith(b'\xff\xd8\xff') and len(data) > 1500:
        return data


def store(key,data):
    global _last_clean
    with _store:
        ROOT.mkdir(exist_ok=True)
        path=ROOT/(key+'.jpg')
        tmp=path.with_suffix('.tmp')
        tmp.write_bytes(data)
        tmp.replace(path)
        if time.monotonic()-_last_clean<300:return
        _last_clean=time.monotonic()
        size=0
        for f in sorted(ROOT.glob('*.jpg'),key=lambda f:f.stat().st_mtime,reverse=True):
            size+=f.stat().st_size
            if size>512<<20:f.unlink(missing_ok=True)


def backup_urls(book):
    # Use identifiers from the same Open Library work, never a free-text match.
    numbers=book.get('coverIsbns') or []
    edition=book.get('coverEdition') or ''
    if not numbers and re.fullmatch(r'OL\d+M',edition):
        try:
            doc=json_get(f'https://openlibrary.org/books/{edition}.json')
            numbers=doc.get('isbn_13') or doc.get('isbn_10') or []
        except (requests.RequestException,ValueError,AttributeError,RuntimeError,OSError,urllib3.exceptions.HTTPError):return
    for isbn in numbers[:2]:
        if isinstance(isbn,str) and re.fullmatch(r'(?:97[89]\d{10}|\d{9}[0-9X])',isbn):
            yield f'https://books.google.com/books/content?vid=ISBN{isbn}&printsec=frontcover&img=1&zoom=1'


def fetch(book,key):
    from itertools import chain
    urls=[f'https://covers.openlibrary.org/b/id/{key}-{s}.jpg?default=false' for s in ('L','M')]
    edition=book.get('coverEdition') or ''
    if re.fullmatch(r'OL\d+M',edition):
        urls.append(f'https://covers.openlibrary.org/b/olid/{edition}-L.jpg?default=false')
    for url in chain(urls[:1],backup_urls(book),urls[1:]):
        try:data=read_image(url)
        except (requests.RequestException,ValueError,RuntimeError,OSError,urllib3.exceptions.HTTPError):continue
        if data:
            try:store(key+'-l',data)
            except OSError:pass
            return data


def preview(book):
    key=cover_id(book)
    if not key:return None
    # Files without -l come from before the large size was asked for first.
    try:return (ROOT/(key+'-l.jpg')).read_bytes()
    except OSError:pass
    with _lock:
        item=_tasks.get(key)
        now=time.monotonic()
        if not item or (item[1].done() and now-item[0]>300):
            for k,(_,future) in list(_tasks.items()):
                if len(_tasks)<128:break
                if future.done():del _tasks[k]
            if len(_tasks)>=128:return None
            item=_tasks[key]=(now,_pool.submit(fetch,book,key))
    future=item[1]
    if not future.done():return False
    try:return future.result()
    except (OSError,ValueError,TypeError,AttributeError,requests.RequestException):return None


def image(url):
    """Fetch a bounded image using a pinned public address on every hop."""
    from urllib.parse import urlsplit
    import connections

    parts = urlsplit(url)
    if parts.scheme != 'https' or parts.port not in (443, None) or parts.username is not None:
        raise ValueError('Choose an HTTPS cover.')
    data = connections.fetch(url, 5 << 20, depth=1)
    if hashlib.md5(data, usedforsecurity=False).hexdigest() in PLACEHOLDERS:
        raise ValueError('This address only has a placeholder.')
    return data


def embedded(path, read):
    """The picture `read` finds inside a local file, or None. The answer is kept until the file changes."""
    stat = path.stat()
    key = 'e-'+hashlib.sha256(repr((str(path), stat.st_mtime_ns, stat.st_size)).encode()).hexdigest()
    try:
        return (ROOT/(key+'.jpg')).read_bytes() or None
    except OSError:
        pass
    try:
        data = read(path)
        if data:
            dimensions(data)
    except (ValueError, KeyError, AttributeError, TypeError, RuntimeError, EOFError, ET.ParseError, zipfile.BadZipFile, zlib.error):
        data = None
    except (OSError, subprocess.SubprocessError):
        return None
    try:
        store(key, data or b'')
    except OSError:
        pass
    return data or None


def epub_image(path):
    """The cover an EPUB declares: the EPUB 3 cover-image property, else the EPUB 2 cover entry."""
    from posixpath import dirname, join, normpath
    from urllib.parse import unquote

    with zipfile.ZipFile(path) as book:
        def read(name, limit):
            info = book.getinfo(name)
            # Only these two methods unpack in bounded steps.
            if info.file_size > limit or info.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
                raise ValueError('This part of the book is too large.')
            with book.open(info) as part:
                return part.read(limit)

        def xml(name):
            data = read(name, 2 << 20)
            if b'<!ENTITY' in data.replace(b'\0', b''):
                raise ValueError('Entities are not read.')
            return ET.fromstring(data)

        package = xml('META-INF/container.xml').find('.//{*}rootfile').get('full-path')
        root = xml(package)
        items = root.findall('.//{*}manifest/{*}item')
        cover = next((i for i in items if 'cover-image' in (i.get('properties') or '').split()), None)
        if cover is None:
            named = {m.get('content') for m in root.findall('.//{*}meta') if m.get('name') == 'cover'} - {None}
            cover = next((i for i in items if i.get('id') in named or i.get('href') in named), None)
        if cover is not None:
            return read(normpath(join(dirname(package), unquote(cover.get('href')))), EMBEDDED_LIMIT)


def audio_image(path):
    """The picture attached to an audio file, copied out as it is."""
    from languages import AUDIO_DEMUXERS

    with _ffmpeg, tempfile.TemporaryFile() as out:
        subprocess.run(['ffmpeg', '-nostdin', '-v', 'error', '-protocol_whitelist', 'file,pipe', '-format_whitelist', AUDIO_DEMUXERS,
                        '-i', str(path), '-map', '0:v:0', '-c', 'copy', '-frames:v', '1', '-f', 'image2pipe', 'pipe:1'],
                       stdout=out, stderr=subprocess.DEVNULL, timeout=20)
        if 0 < out.seek(0, 2) <= EMBEDDED_LIMIT:
            out.seek(0)
            return out.read()


def dimensions(data):
    """Read raster dimensions without decoding untrusted images."""
    from struct import unpack

    if data.startswith(b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR') and len(data) >= 33:
        width, height = unpack('>II', data[16:24])
    elif data.startswith(b'\xff\xd8\xff'):
        width, height = jpeg_dimensions(data)
    elif data.startswith(b'RIFF') and data[8:12] == b'WEBP' and len(data) >= 30:
        chunk = data[12:16]
        if chunk == b'VP8X':
            width = 1 + int.from_bytes(data[24:27], 'little')
            height = 1 + int.from_bytes(data[27:30], 'little')
        elif chunk == b'VP8L' and data[20] == 0x2f:
            bits = int.from_bytes(data[21:25], 'little')
            width, height = 1 + (bits & 0x3fff), 1 + ((bits >> 14) & 0x3fff)
        elif chunk == b'VP8 ' and data[23:26] == b'\x9d\x01\x2a':
            width, height = (n & 0x3fff for n in unpack('<HH', data[26:30]))
        else:
            raise ValueError('Unsupported WebP image.')
    else:
        raise ValueError('Unsupported cover image.')
    if min(width, height) < 70 or width * height > 16_000_000:
        raise ValueError('Unsupported cover dimensions.')
    return width, height


def jpeg_dimensions(data):
    from struct import unpack

    start = 2
    frames = {0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf}
    while start + 8 < len(data) and data[start] == 0xff:
        marker = data[start+1]
        if marker == 0xff:
            start += 1
            continue
        length = int.from_bytes(data[start+2:start+4], 'big')
        if length < 2 or marker in (0x00, 0xd9, 0xda) or start+2+length > len(data):
            break
        if marker in frames and length >= 8:
            height, width = unpack('>HH', data[start+5:start+9])
            return width, height
        start += 2+length
    raise ValueError('Invalid JPEG image.')


def json_get(url, **params):
    import json
    from urllib.parse import urlencode
    import connections
    address = url + ('?' + urlencode(params, doseq=True) if params else '')
    return json.loads(connections.fetch(address, 2 << 20, depth=1))


def author_keys(value):
    from trackers import plain
    names = value if isinstance(value, list) else str(value or '').split(', ')
    return {plain(name) for name in names if isinstance(name, str) and plain(name)}


_EDITION = re.compile(r'[(\[]?\b(?:un)?(?:abridged|gek(?:ü|ue)rzte?)\b(?:\s+(?:edition|version|ausgabe|lesung))?[)\]]?', re.I)


def clean_title(title):
    from unicodedata import normalize
    title = normalize('NFC', str(title or ''))
    return _EDITION.sub(' ', title).strip(' :-–—,') or title


def title_key(title):
    """The words of a title without edition notes, and its volume number."""
    from matching import words
    parts = words(clean_title(title))
    volume = {w[6:] for w in parts if re.fullmatch(r'volume\d+', w)}
    name = [w for w in parts if not re.fullmatch(r'volume\d+', w)] or parts
    if not volume and len(name) > 1 and name[-1].isdecimal():
        volume = {str(int(name.pop()))}
    return name, volume


def people(names):
    """Names in any order of their parts, long Japanese vowels written short."""
    return {' '.join(sorted(re.sub(r'ou|oo|oh(?![aeiou])', 'o', name).replace('uu', 'u').split())) for name in names}


def identity(book, title, authors):
    """0 for another work, 1 for the same title and authors, slightly less when only their spelling differs."""
    from matching import VOLUME
    from trackers import plain
    expected, found = author_keys(book.get('authorNames') or book.get('author')), author_keys(authors)
    if not expected or not plain(title) or not people(expected) <= people(found):
        return 0
    name, volume = title_key(title)
    # An alias rarely repeats the volume, but it still has to be that volume.
    number = title_key(book['title'])[1] if VOLUME.search(book['title']) else set()
    same = []
    for known in [book['title'], *(book.get('aliases') or [])]:
        words, own = title_key(known)
        if words == name and volume == (own or number):
            same.append(plain(known))
    return (1 - .1*(plain(title) not in same) - .1*(not expected <= found)) if same else 0


def exact(book, title, authors):
    return identity(book, title, authors) > 0


def language_code(value):
    from languages import SUPPORTED
    value = str(value or '').strip()
    return next((code for code, names in SUPPORTED.items()
                 if re.fullmatch(code+r'(?:[-_]\w+)*|'+'|'.join(names), value, re.I)), '')


def score(book, same, language, width, height):
    """How well a cover suits the book: the right work first, then its shape, language and size."""
    from math import log
    off = abs(log(width/height/(1 if book.get('kind') == 'audio' else .65)))
    wanted, spoken = language_code(book.get('language')), language_code(language)
    return (40*same + 30*max(0, 1-2.5*max(0, off-.08)) + 15*(.5 if not wanted or not spoken else wanted == spoken)
            + 15*min(1, min(width, height)/800))


def isbn_for(book):
    meta = book.get('metadata') or {}
    text = ' '.join(map(str, [book.get('isbn'), meta.get('ISBN'), *(book.get('coverIsbns') or [])]))
    return next(iter(re.findall(r'(?<!\w)(?:97[89]\d{10}|\d{9}[0-9X])(?!\w)', text)), '')


def openlibrary(book, isbn):
    fields = 'title,subtitle,author_name,cover_i,isbn,language'
    query = dict(isbn=isbn) if isbn else dict(title=book['title'], author=book['author'])
    for row in json_get('https://openlibrary.org/search.json', **query, fields=fields, limit=8).get('docs', []):
        title = row.get('title')
        if title and row.get('subtitle'):
            title += ': ' + row['subtitle']
        same = identity(book, title, row.get('author_name'))
        if not same:
            continue
        spoken = row.get('language') or []
        language = spoken[0] if len(spoken) == 1 else ''
        if isbn and isbn in row.get('isbn', []):
            yield f'https://covers.openlibrary.org/b/isbn/{isbn}-L.jpg?default=false', same, language
        if type(row.get('cover_i')) is int and row['cover_i'] > 0:
            yield f"https://covers.openlibrary.org/b/id/{row['cover_i']}-L.jpg?default=false", same, language


def google_books(book, isbn):
    q = 'isbn:'+isbn if isbn else 'intitle:"'+book['title']+'" inauthor:"'+book['author']+'"'
    for row in json_get('https://www.googleapis.com/books/v1/volumes', q=q, maxResults=8).get('items', []):
        volume = row.get('volumeInfo', {})
        title = volume.get('title') or ''
        full = title + ': ' + volume['subtitle'] if volume.get('subtitle') else title
        same = identity(book, full, volume.get('authors'))
        if not same:
            continue
        if isbn and isbn not in {i.get('identifier') for i in volume.get('industryIdentifiers', [])}:
            continue
        images = volume.get('imageLinks') or {}
        for label in ('extraLarge', 'large', 'medium', 'thumbnail'):
            url = images.get(label)
            if url:
                yield url.replace('http://', 'https://', 1), same, volume.get('language')


STORES = {'de': 'DE', 'fr': 'FR', 'es': 'ES', 'it': 'IT', 'ja': 'JP'}


def apple_books(book, isbn):
    country = STORES.get(language_code(book.get('language')), 'US')
    media = 'audiobook' if book.get('kind') == 'audio' else 'ebook'
    for row in json_get('https://itunes.apple.com/search', term=book['title']+' '+book['author'],
                        media=media, limit=10, country=country).get('results', []):
        same = identity(book, row.get('collectionName') or row.get('trackName'), [row.get('artistName')])
        if same:
            artwork = row.get('artworkUrl100')
            if artwork:
                yield re.sub(r'/\d+x\d+([^/]*)$', r'/1200x1200\1', artwork), same, ''
                yield artwork, same, ''


def audible(book, isbn):
    import authors
    import library_tools
    region = authors.REGIONS.get(language_code(book.get('language')), ('com',))[0]
    for row in library_tools.audible(book['title'], region, book['author'].split(',')[0]):
        names = [a.get('name') for a in row.get('authors') or []]
        same = max(identity(book, title, names) for title in (row['title'], f"{row['title']}: {row.get('subtitle') or ''}"))
        if same and row.get('cover'):
            yield row['cover'], same, row.get('language')


def anilist(book, isbn):
    import json
    import connections

    query = """query($title:String){Page(perPage:8){media(type:MANGA,search:$title){
      title{romaji english native} synonyms coverImage{extraLarge large}
      staff(perPage:12){edges{role node{name{full}}}}}}}"""
    payload = json.dumps(dict(query=query, variables={'title':book['title']})).encode()
    with connections.stream('https://graphql.anilist.co', {'Content-Type':'application/json'},
                            public_only=True, method='POST', body=payload) as response:
        rows = json.loads(response.read(2 << 20))['data']['Page']['media']
    for row in rows:
        names = [*row['title'].values(), *(row.get('synonyms') or [])]
        authors = [edge['node']['name']['full'] for edge in row['staff']['edges']
                   if re.search('story|art|original creator', edge['role'], re.I) and 'assistant' not in edge['role'].lower()]
        same = max((identity(book, name, authors) for name in names), default=0)
        if same:
            image = row.get('coverImage') or {}
            url = image.get('extraLarge') or image.get('large')
            if url:
                yield url, same, ''


def mangadex(book, isbn):
    from uuid import UUID
    rows = json_get('https://api.mangadex.org/manga', title=book['title'], limit=8,
                    **{'includes[]': ['author', 'artist', 'cover_art']}).get('data', [])
    for row in rows:
        meta = row['attributes']
        names = [name for entry in [meta['title'], *meta.get('altTitles', [])] for name in entry.values()]
        authors = [(r.get('attributes') or {}).get('name') for r in row['relationships']
                   if r['type'] in ('author', 'artist')]
        same = max((identity(book, name, authors) for name in names), default=0)
        if not same:
            continue
        for rel in row['relationships']:
            name = (rel.get('attributes') or {}).get('fileName')
            if rel['type'] == 'cover_art' and name and re.fullmatch(r'[\w.-]{1,120}', name) and not name.startswith('.'):
                yield f"https://uploads.mangadex.org/covers/{UUID(row['id'])}/{name}", same, rel['attributes'].get('locale')


def search_book(book, order=None):
    """Only matches with both title and author evidence are compared. `order` ranks the sources."""
    from itertools import islice
    from urllib.parse import urlsplit
    import urllib3

    if not book.get('title') or not book.get('author'):
        return []
    book = dict(book, title=clean_title(book['title']))
    isbn = isbn_for(book)
    sources = {'manga': [('AniList', anilist), ('MangaDex', mangadex)], 'audio': [('Audible', audible)]}.get(book.get('kind'), [])
    sources += [('Open Library', openlibrary), ('Google Books', google_books), ('Apple Books', apple_books)]
    if order is not None:
        known = dict(sources)
        sources = [(name, known[name]) for name in order if name in known]
    found, seen, points = [], set(), {}
    for provider, lookup in sources:
        try:
            hits = list(islice(lookup(book, isbn), 3))
            if not hits and isbn and lookup in (openlibrary, google_books):
                hits = list(islice(lookup(book, ''), 3))
        except (ValueError, KeyError, TypeError, AttributeError, RuntimeError, OSError, requests.RequestException, urllib3.exceptions.HTTPError):
            continue
        for url, same, language in hits:
            try:
                host = urlsplit(url).hostname or ''
                if host not in ('covers.openlibrary.org', 'books.google.com', 'books.googleusercontent.com',
                                 's4.anilist.co', 's.anilist.co', 'uploads.mangadex.org', 'm.media-amazon.com') and not host.endswith('.mzstatic.com'):
                    continue
                if url in seen:
                    continue
                seen.add(url)
                data = image(url)
                width, height = dimensions(data)
                found.append((dict(provider=provider,width=width,height=height,url=url),data))
                points[url] = score(book, same, language, width, height)
                if order is not None:
                    points[url] += 1000*(len(order)-order.index(provider))
                found.sort(key=lambda row: points[row[0]['url']], reverse=True)
                del found[3:]
            except (ValueError, RuntimeError, OSError, urllib3.exceptions.HTTPError):
                continue
    return found


_search_pool = ThreadPoolExecutor(4)
_search_slots = threading.BoundedSemaphore(12)
_search_results = {}


def ranked(book, timeout=30):
    """Deduplicate provider work and bound retained image bytes."""
    from concurrent.futures import TimeoutError
    import metadata_prefs

    if not isinstance(book,dict) or not isinstance(book.get('title'),str) or not isinstance(book.get('author'),str):
        return []
    aliases = [a for a in book.get('aliases',[]) or [] if isinstance(a,str)][:12]
    book = dict(book, aliases=aliases)
    # Read here: the search threads do not know which profile asked.
    order = metadata_prefs.custom(book.get('kind'), 'covers')
    preferred = metadata_prefs.value(book.get('kind'), 'language')
    if preferred and not book.get('language'):
        book['language'] = preferred
    key = (book.get('kind'), book['title'], book['author'], isbn_for(book), language_code(book.get('language')), tuple(aliases),
           tuple(sorted(author_keys(book.get('authorNames')))), order)
    with _lock:
        item = _search_results.get(key)
        now = time.monotonic()
        if not item or (item[1].done() and now-item[0] > 900):
            for old, (_, task) in list(_search_results.items()):
                if task.done() and len(_search_results) >= 12:
                    del _search_results[old]
            if not _search_slots.acquire(False):
                return None

            def search():
                try:
                    return (search_book(book) if order is None else search_book(book, order))[:3]
                finally:
                    _search_slots.release()

            item = _search_results[key] = (now, _search_pool.submit(search))
    try:
        return item[1].result(timeout)
    except TimeoutError:
        return None
