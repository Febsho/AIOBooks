"""Authenticated media and page access to the local AIOBooks library."""
from __future__ import annotations

import base64
from collections import OrderedDict
import zipfile
import sys
import covers
import library_tools
import profiles
import series
import folders
import streaming
import telemetry
import torrentstream
import translation
import hashlib
import html
import json
import mimetypes
import os
from pathlib import Path
import re
import subprocess
import threading
import time
import unicodedata

from werkzeug.exceptions import HTTPException
from flask import abort, jsonify, request, send_file, url_for

ROOT = Path('/local')
_AUDIO = {'aac', 'aif', 'aiff', 'alac', 'flac', 'm4a', 'm4b', 'mp3', 'oga', 'ogg', 'opus', 'wav', 'wma'}
_READER = {'cbz', 'epub', 'pdf', 'txt', 'mobi', 'fb2'}
_DOWNLOAD_ONLY = {'azw', 'azw3', 'cbr'}
_IMAGE = {'avif', 'gif', 'jpeg', 'jpg', 'png', 'webp'}
_LOCK = threading.RLock()
_MAX_PAGES = 100_000
_MAX_RENDER = 16 << 20
_PAGE_CACHE = OrderedDict()
_PAGE_CACHE_LIMIT = 128 << 20
_CACHE_LOCK = threading.Lock()
# Reflowable books are laid out again for every screen shape, so keep a few open.
_DOCUMENTS = OrderedDict()
_REFLOW = {'epub', 'mobi', 'fb2'}
# MuPDF's own margins waste a fifth of a phone screen.
_PAGE_CSS = '@page{margin:1em 1.15em !important} body{margin:0 !important;padding:0 !important}'


def _mime(image):
    if image.startswith(b'\xff\xd8\xff'):
        return 'image/jpeg'
    if image.startswith(b'RIFF') and image[8:12] == b'WEBP':
        return 'image/webp'
    return 'image/png'


def _source(path):
    """What zipfile opens: the file, or the byte ranges of a streamed one."""
    return path.open() if isinstance(path, streaming.Remote) else path


def _zip_page(path, page_number):
    """Comic pages are already images: hand them out without rasterising again."""
    try:
        with zipfile.ZipFile(_source(path)) as archive:
            names = sorted((n for n in archive.namelist()
                            if n.rsplit('.', 1)[-1].lower() in ('jpg', 'jpeg', 'png', 'webp')
                            and not n.startswith('__MACOSX/') and not Path(n).name.startswith('.')),
                           key=natural_key)
            if not names:
                return None
            if len(names) > _MAX_PAGES or not 0 <= page_number < len(names):
                abort(404)
            info = archive.getinfo(names[page_number])
            if info.file_size > _MAX_RENDER:
                return None
            image = archive.read(info)
    except streaming.StreamError as error:
        abort(502, description=str(error))
    except (OSError, zipfile.BadZipFile, RuntimeError, NotImplementedError):
        return None
    if not image.startswith((b'\xff\xd8\xff', b'\x89PNG', b'RIFF')):
        return None
    return len(names), image, ''


def natural_key(value):
    parts = re.split(r'(\d+)', unicodedata.normalize('NFKC', str(value)).casefold())
    return tuple((0, int(x)) if x.isdigit() else (1, x) for x in parts)


def _metadata(directory):
    overlay = library_tools.private_path(directory, '.json')
    for path in (overlay, directory / 'metadata.json'):
        try:
            if path.is_symlink() or path.stat().st_size > (1 << 20):
                continue
            value = json.loads(path.read_text(encoding='utf-8'))
            if isinstance(value, dict):
                return value
        except (OSError, ValueError, UnicodeError):
            continue
    return {}



def _safe_entries(directory):
    try:
        if directory.is_symlink() or not directory.is_dir():
            return []
        with os.scandir(directory) as scan:
            return [entry for entry in scan
                    if not entry.is_symlink() and entry.is_file(follow_symlinks=False)]
    except OSError:
        return []


def _find_files(directory):
    entries = _safe_entries(directory)
    cover = next((e for e in entries if e.name.casefold() in
                  ('cover.jpg', 'cover.jpeg', 'cover.png', 'cover.webp')), None)
    preferred = directory/'.aio-cover'
    if preferred.is_file() and not preferred.is_symlink() and preferred.stat().st_size<20:
        name = preferred.read_text(errors='ignore')
        if name in ('cover.jpg','cover.png','cover.webp'):
            cover = next((e for e in entries if e.name==name),cover)
    files = []
    for entry in entries:
        suffix = Path(entry.name).suffix.lower().lstrip('.')
        if suffix not in _AUDIO | _READER | _DOWNLOAD_ONLY:
            continue
        try:
            if entry.stat(follow_symlinks=False).st_size <= 0:
                continue
        except OSError:
            continue
        files.append((entry.name, suffix))
    virtual = streaming.manifest(directory)
    if virtual:
        names = {name for name, _ in files}
        for record in virtual['files']:
            name = record.get('name', '')
            suffix = Path(name).suffix.lower().lstrip('.')
            if name and name == Path(name).name and name not in names and suffix in _AUDIO | _READER | _DOWNLOAD_ONLY:
                files.append((name, suffix))
    return files, cover


def _title_from_folder(name):
    value = re.sub(r'\s+\(Version \d+\)$', '', name)
    value = re.sub(r'\s+\[(?:E-Book|Comic|Manga)\]$', '', value, flags=re.I)
    if ' - ' in value:
        author, title = value.split(' - ', 1)
        if author.strip() and title.strip():
            return title.strip(), author.strip()
    return value, ''


def _version(directory, files, metadata, stream):
    """What tells several copies of the same title apart: format, narrator and size."""
    size = 0
    virtual = {f.get('name'): f.get('size') or 0 for f in (streaming.manifest(directory) or {}).get('files', [])} if stream else {}
    for name, _ in files:
        try:
            size += virtual.get(name) or (directory / name).stat().st_size
        except OSError:
            pass
    formats = ' + '.join(dict.fromkeys(suffix.upper() for _, suffix in files))
    narrator = library_tools.values(metadata).get('narrators', '').split(', ')[0][:60]
    amount = f'{size / 1e9:.1f} GB' if size >= 1e9 else f'{max(1, round(size / 1e6))} MB' if size else ''
    return ' · '.join(filter(None, (formats, narrator, amount, 'Streamed' if stream else '')))


def _kind(name, files, metadata):
    marker = name.casefold()
    extensions = {suffix for _, suffix in files}
    if '[manga]' in marker:
        return 'manga'
    if '[comic]' in marker or extensions & {'cbz', 'cbr'}:
        return 'comic'
    if extensions & _AUDIO:
        return 'audio'
    if '[e-book]' in marker or extensions & _READER:
        return 'ebook'
    return ''


def storage_root(root=None, *, owner=None):
    root = ROOT if root is None else root
    owner = profiles.key() if owner is None else owner
    if not owner:
        return root
    return root / ('.profile-' + hashlib.sha256(owner.encode()).hexdigest())


def directories():
    """Legacy titles are at the root; new guest downloads have a private namespace."""
    if ROOT.is_symlink():
        return
    for root in dict.fromkeys((ROOT, storage_root())):
        if root.is_symlink():
            continue
        try:
            with os.scandir(root) as scan:
                yield from [entry for entry in scan if not entry.name.startswith('.')
                            and not entry.is_symlink() and entry.is_dir(follow_symlinks=False)]
        except OSError:
            continue


def _item_id(directory):
    name = directory.name
    if directory.parent.name.startswith('.profile-'):
        name = directory.parent.name + '/' + name
    return hashlib.sha256(name.encode('utf-8', errors='surrogatepass')).hexdigest()[:32]


def _library_items(kind='', query=''):
    items = []
    q = query.casefold().strip()
    own_folders = folders.mine()
    for entry in directories():
        directory = Path(entry.path)
        if not profiles.visible(directory):
            continue
        files, cover = _find_files(directory)
        if not files:
            continue
        files.sort(key=lambda pair: natural_key(pair[0]))
        metadata = _metadata(directory)
        inferred_title, inferred_author = _title_from_folder(entry.name)
        title = metadata.get('title') if isinstance(metadata.get('title'), str) else inferred_title
        authors = metadata.get('authors') or metadata.get('author') or inferred_author
        if isinstance(authors, (list, tuple)):
            author = ', '.join(str(x) for x in authors if isinstance(x, str))
        elif isinstance(authors, str):
            author = authors
        else:
            author = ''
        media_kind = _kind(entry.name, files, metadata)
        if not media_kind or kind and media_kind != kind:
            continue
        if q and q not in (title+' '+author+' '+entry.name).casefold():
            continue
        try:
            added = int(entry.stat(follow_symlinks=False).st_mtime)
        except FileNotFoundError:
            continue
        item_id = _item_id(directory)
        item = {
            'id': item_id,
            'folder': entry.name,
            'title': title,
            'author': author,
            'kind': media_kind,
            'added': added,
            'stream': (directory/streaming.MANIFEST).is_file(),
            'catalogId': str(metadata.get('catalogId') or '')[:80],
            'facets': {k:v for k,v in library_tools.values(metadata).items() if k in ('genres','series','publisher')},
            'cover': url_for('aio_library_cover', item_id=item_id) if cover or title and (author or any((directory/n).is_file() for n, _ in files)) else '',
            'files': [{'name': name, 'url': url_for('aio_library_media', item_id=item_id, file_index=i),
                       'ext': suffix}
                      for i, (name, suffix) in enumerate(files)],
        }
        if not item['facets'].get('series'):
            prefix=re.split(r'(?i)\s*(?:[·—–:-]\s*)?(?:\b(?:chapter|volume|vol\.|book|band|kapitel|part)\s+|#)\d+',title,maxsplit=1)
            if len(prefix)>1 and prefix[0].strip():item['facets']['series']=prefix[0].strip()
        if media_kind == 'manga':
            chapter = series.describe(metadata, title, author)
            if chapter:
                item['chapter'] = chapter
                item['cover'] = url_for('aio_library_cover', item_id=item_id)
                item['facets']['series'] = chapter['title']
        if item_id in own_folders:
            item['chapter'] = folders.entry(own_folders[item_id], title, author)
            item['facets']['series'] = own_folders[item_id]
        if metadata.get('publishedYear'):
            item['facets']['year'] = str(metadata['publishedYear'])[:4]
        item['version'] = _version(directory, files, metadata, item['stream'])
        language = metadata.get('language')
        if isinstance(language, str) and language.strip():
            item['language'] = language.strip()[:32]
        items.append(item)
    folders.attach(items)
    items.sort(key=lambda x: (natural_key(x['title']), natural_key(x['folder']), x['folder']))
    return items


def _authenticated(sessions):
    # The main app validates persistent sessions before routing.
    user = getattr(request, 'user', None)
    if not hasattr(request, 'user'):
        user = sessions.get(request.cookies.get('sid', ''))
    if not user or user.get('until', 0) <= time.time():
        abort(401)
    return user


def _directory_index():
    """Request-local paths for bulk operations. Check visibility at lookup time."""
    return {_item_id(path): path for path in (Path(entry.path) for entry in directories())}


def _locate(item_id, index=None):
    if not re.fullmatch(r'[0-9a-f]{32}', item_id or ''):
        abort(404)
    if index is None:
        paths = (Path(entry.path) for entry in directories())
        directory = next((path for path in paths if _item_id(path) == item_id), None)
    else:
        directory = index.get(item_id)
    if directory is not None and profiles.visible(directory):
        files, cover = _find_files(directory)
        if files:
            return directory, sorted(files, key=lambda pair: natural_key(pair[0])), cover
    abort(404)


def _file(directory, files, file_index):
    if not 0 <= file_index < len(files):
        abort(404)
    name, suffix = files[file_index]
    path = directory / name
    if not path.exists() and not path.is_symlink():
        found = streaming.entry(directory, name)
        if found:
            # Audio is read in ranges by the media route, comic pages by their place in the archive.
            # Other readers fetch only the requested pages through a local range URL.
            if suffix in _AUDIO:
                return path, suffix
            if suffix == 'cbz':
                return streaming.Remote(directory, *found), suffix
            if suffix == 'txt':
                return streaming.ProbePath(directory, *found).local(), suffix
            return streaming.ProbePath(directory, *found), suffix
    try:
        if path.is_symlink() or not path.is_file():
            abort(404)
        root = directory.resolve(strict=True)
        resolved = path.resolve(strict=True)
        if resolved.parent != root:
            abort(404)
    except OSError:
        abort(404)
    return path, suffix


def _fitz():
    try:
        import pymupdf
        return pymupdf
    except ImportError:
        abort(503, description='Reading support is unavailable in this image.')


def _view(args, suffix):
    """Screen-dependent rendering: target pixel width, and the page layout of reflowable books."""
    try:
        width = int(args.get('w', 0))
    except ValueError:
        width = 0
    width = min(3200, max(600, -(-width // 200) * 200)) if width > 0 else 0
    layout = None
    match = re.fullmatch(r'(\d{3,4})x(\d{3,4})x(\d{2})', args.get('layout', ''))
    if match and suffix in _REFLOW:
        page_width, page_height, size = map(int, match.groups())
        layout = (min(900, max(280, page_width)), min(1400, max(360, page_height)), min(30, max(10, size)))
    return width, layout


def _open(path, stat, layout):
    """Call with _LOCK held."""
    key = (str(path), stat.st_mtime_ns, stat.st_size, layout)
    document = _DOCUMENTS.pop(key, None)
    if document is None:
        fitz = _fitz()
        styled = layout and getattr(fitz, 'mupdf', None)
        try:
            # The stylesheet is global in MuPDF, so it is only set while this book is laid out.
            if styled:
                fitz.mupdf.fz_set_user_css(_PAGE_CSS)
            target = path.url if isinstance(path, streaming.ProbePath) else path
            try:
                document = fitz.open(target)
            except Exception:
                if isinstance(path, streaming.ProbePath):
                    document = fitz.open(path.local())
                else:
                    raise
            if layout and document.is_reflowable:
                document.layout(width=layout[0], height=layout[1], fontsize=layout[2])
        except Exception:
            abort(415, description='This file cannot be opened in the reader.')
        finally:
            if styled:
                fitz.mupdf.fz_set_user_css('')
    _DOCUMENTS[key] = document
    while len(_DOCUMENTS) > 3:
        _DOCUMENTS.popitem(last=False)[1].close()
    return document


def _page_data(path, suffix, page_number, render=True, width=0, layout=None):
    stat = path.stat()
    key = (str(path), stat.st_mtime_ns, stat.st_size, page_number, render, width, layout)
    with _CACHE_LOCK:
        if key in _PAGE_CACHE:
            _PAGE_CACHE.move_to_end(key)
            return _PAGE_CACHE[key]
    result = _zip_page(path, page_number) if suffix == 'cbz' else None
    if result is None:
        # MuPDF's document API must not be used concurrently by Gunicorn threads.
        with _LOCK:
            result = _read_page(path, suffix, page_number, render, width, layout)
    with _CACHE_LOCK:
        _PAGE_CACHE[key] = result
        total = sum(len(v[1] or b'') for v in _PAGE_CACHE.values())
        while _PAGE_CACHE and (total > _PAGE_CACHE_LIMIT or len(_PAGE_CACHE) > 2000):
            total -= len(_PAGE_CACHE.popitem(last=False)[1][1] or b'')
    return result


def _read_page(path, suffix, page_number, render, width, layout):
    if isinstance(path, streaming.Remote):
        path = path.local()
    if isinstance(path, streaming.ProbePath) and suffix == 'txt':
        path = path.local()
    if suffix == 'txt':
        raw = path.read_text(encoding='utf-8', errors='replace')
        lines = raw.splitlines() or ['']
        page_size = 42
        count = max(1, (len(lines) + page_size - 1) // page_size)
        if count > _MAX_PAGES or not 0 <= page_number < count:
            abort(404)
        content = '\n'.join(lines[page_number*page_size:(page_number+1)*page_size])
        return count, b'', content
    fitz = _fitz()
    document = _open(path, path.stat(), layout)
    try:
        count = len(document)
        if count < 1 or count > _MAX_PAGES or not 0 <= page_number < count:
            abort(404)
        page = document.load_page(page_number)
        content = page.get_text('text').strip()
        if not render:
            return count, None, content
        rect = page.rect
        area = max(1.0, float(rect.width)*float(rect.height))
        # Render for the screen that asks; without a width, double the nominal size.
        scale = width/max(1.0, float(rect.width)) if width else 2.0
        scale = min(scale, (14_000_000/area)**0.5)
        scale = min(scale, 8192/max(1, rect.width, rect.height))

        def encode(factor):
            pix = page.get_pixmap(matrix=fitz.Matrix(factor, factor), alpha=False)
            # PNG keeps text edges clean; photographic pages are far smaller as JPEG.
            data = pix.tobytes('png')
            return data if len(data) <= 2 << 20 else pix.tobytes('jpeg', jpg_quality=92)

        image = encode(scale)
        if len(image) > _MAX_RENDER:
            image = encode(scale*.65)
        if len(image) > _MAX_RENDER:
            abort(413, description='This page is too large to display.')
        return count, image, content
    except (ValueError, RuntimeError):
        abort(415, description='This file cannot be opened in the reader.')


def _comic_contents(path):
    """Chapters of a comic archive: ComicInfo bookmarks first, else folders and file names."""
    with zipfile.ZipFile(_source(path)) as archive:
        names = sorted((n for n in archive.namelist()
                        if n.rsplit('.', 1)[-1].lower() in ('jpg', 'jpeg', 'png', 'webp')
                        and not n.startswith('__MACOSX/') and not Path(n).name.startswith('.')),
                       key=natural_key)
        starts, previous = {}, None
        for index, name in enumerate(names):
            page = Path(name)
            match = re.search(r'(?i)(?:^|[ _.-])((?:c|ch|chapter|kapitel|vol)\.?[ _-]*\d+(?:\.\d+)?)', page.name)
            label = match[1] if match else page.parent.name
            key = (str(page.parent), label)
            if label and key != previous:
                starts[index] = label
            previous = key
        info = next((n for n in archive.namelist() if Path(n).name.lower() == 'comicinfo.xml'), None)
        if info and archive.getinfo(info).file_size < 2_000_000:
            text = archive.read(info).decode('utf-8', 'replace')
            for tag in re.findall(r'<Page\b[^>]*>', text):
                values = dict(re.findall(r'(\w+)="([^"]*)"', tag))
                if values.get('Bookmark') and values.get('Image', '').isdigit() and int(values['Image']) < len(names):
                    starts[int(values['Image'])] = html.unescape(values['Bookmark'])
    return [dict(page=page, title=starts[page][:200], level=1) for page in sorted(starts)]


def _contents(path, suffix, layout):
    if suffix == 'cbz':
        try:
            return _comic_contents(path)
        except (zipfile.BadZipFile, OSError, KeyError, RuntimeError, NotImplementedError):
            return []
    if suffix == 'txt':
        return []
    with _LOCK:
        document = _open(path, path.stat(), layout)
        try:
            entries, count = document.get_toc(), len(document)
        except (ValueError, RuntimeError):
            return []
    return [dict(page=page-1, title=' '.join(title.split())[:200], level=level)
            for level, title, page in entries[:2000] if 0 < page <= count and title.strip()]


def _search(path, suffix, query, layout):
    """Pages with a match and the words around it, in reading order."""
    pattern = re.compile(r'\s+'.join(map(re.escape, query.split())), re.I)
    hits = []
    if suffix == 'txt':
        count = _read_page(path, suffix, 0, False, 0, None)[0]
        pages = ((n, _read_page(path, suffix, n, False, 0, None)[2]) for n in range(count))
    else:
        def pages_of():
            n = 0
            while True:
                # Taken page by page, so that someone reading meanwhile does not have to wait.
                with _LOCK:
                    document = _open(path, path.stat(), layout)
                    if n >= len(document):
                        return
                    text = document.load_page(n).get_text('text')
                yield n, text
                n += 1
        pages = pages_of()
    for number, text in pages:
        text = ' '.join(text.split())
        for match in pattern.finditer(text):
            if len(hits) >= 200:
                return hits, True
            start, end = max(0, match.start()-60), min(len(text), match.end()+80)
            hits.append(dict(page=number, before=('…' if start else '')+text[start:match.start()], match=match[0],
                             after=text[match.end():end]+('…' if end < len(text) else '')))
    return hits, False


_TRANSLATED = OrderedDict()


def _translated(path, suffix, page_number, width, layout, target, language):
    """The page as a picture with translated text, or the plain page when there is nothing to translate."""
    stat = path.stat()
    key = (str(path), stat.st_mtime_ns, stat.st_size, page_number, width, layout, target)
    with _CACHE_LOCK:
        if key in _TRANSLATED:
            _TRANSLATED.move_to_end(key)
            return _TRANSLATED[key]
    if suffix == 'txt':
        count, _, text = _read_page(path, suffix, page_number, False, 0, None)
        source = translation.language_of(text, language)
        lines = translation.translate(text.split('\n'), source, target)
        return dict(count=count, image='', text='\n'.join(lines), source=source, translated=source != target)
    fitz = _fitz()
    count, image, text = _page_data(path, suffix, page_number, True, width, layout)
    drawn = len(re.findall(r'\w', text)) < 20
    if drawn:
        groups = translation.bubbles(image, translation.language_of('', language))
        source = translation.language_of(' '.join(group['text'] for group in groups), language)
        made = None if source == target else translation.comic_page(fitz, image, groups, source, target)
        scale = 1
    else:
        source = translation.language_of(text, language)
        made = None
        if source != target:
            # MuPDF is not thread-safe, so the page is copied out and translated on its own.
            with _LOCK:
                document = _open(path, stat, layout)
                copy = fitz.open('pdf', document.convert_to_pdf(from_page=page_number, to_page=page_number)) \
                    if not document.is_pdf else fitz.open()
                if document.is_pdf:
                    copy.insert_pdf(document, from_page=page_number, to_page=page_number)
            texts = [row['text'] for row in translation._paragraphs(copy[0])]
            translation.translate(texts, source, target)
            with _LOCK:
                made = translation.book_page(fitz, copy, 0, source, target)
                copy.close()
        scale = 0
    if made is not None:
        with _LOCK:
            page = made[0]
            factor = scale or min((width or 1600)/max(1, page.rect.width), 8192/max(page.rect.width, page.rect.height))
            pixels = page.get_pixmap(matrix=fitz.Matrix(factor, factor), alpha=False)
            image = pixels.tobytes('png')
            if len(image) > 2 << 20:
                image = pixels.tobytes('jpeg', jpg_quality=92)
            text = page.get_text('text').strip()
            made.close()
    result = dict(count=count, image='data:'+_mime(image)+';base64,'+base64.b64encode(image).decode(), text=text,
                  source=source, translated=made is not None)
    with _CACHE_LOCK:
        _TRANSLATED[key] = result
        while len(_TRANSLATED) > 60:
            _TRANSLATED.popitem(last=False)
    return result


def _ocr(image, language):
    lang = str(language or 'eng').lower().split('-', 1)[0].split('_', 1)[0]
    lang = {'en':'eng', 'de':'deu', 'ja':'jpn','es':'spa','fr':'fra','it':'ita'}.get(lang, lang)
    if lang not in {'eng', 'deu', 'jpn', 'fra', 'spa', 'ita'}:
        lang = 'eng'
    try:
        result = subprocess.run(
            ['tesseract', 'stdin', 'stdout', '-l', lang, '--psm', '6'],
            input=image, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            timeout=20, check=False,
        )
    except FileNotFoundError:
        abort(503, description='Text recognition is unavailable in this image.')
    except subprocess.TimeoutExpired:
        abort(504, description='Text recognition timed out.')
    if result.returncode:
        abort(503, description='Text recognition could not read this page.')
    return result.stdout.decode('utf-8', errors='replace').strip()


def stored_cover_bytes(item_id):
    """The saved picture of a title, or None when only a generated cover exists."""
    directory, files, cover = _locate(item_id)
    metadata = _metadata(directory)
    kind = _kind(directory.name, files, metadata)
    manual = library_tools.manual_cover(directory)
    if manual:
        return manual.read_bytes()
    if cover:
        path = directory / cover.name
        if path.is_file() and not path.is_symlink():
            return path.read_bytes()
    image, _ = own_cover(directory, kind)
    return image


def cover_file(path):
    if path.is_symlink() or not path.is_file():
        abort(404)
    response = send_file(path, mimetype=mimetypes.guess_type(path.name)[0] or 'image/jpeg',
                         conditional=True, max_age=0)
    response.headers['Cache-Control'] = 'private, no-cache'
    return response


def own_cover(directory, kind):
    """The picture inside the title's own file and its short side. Streamed files are skipped: reading one would download it."""
    def first_page(path):
        try:
            return _page_data(path, path.suffix.lower().lstrip('.'), 0, True, 900)[1]
        except HTTPException:
            return None

    readers = ({suffix: covers.audio_image for suffix in _AUDIO} if kind == 'audio' else
               dict(epub=covers.epub_image, **(dict(cbz=first_page, pdf=first_page) if kind in ('comic', 'manga') else {})))
    files = sorted(_find_files(directory)[0], key=lambda pair: natural_key(pair[0]))
    # The first file of each format is enough.
    local = {suffix: directory / name for name, suffix in reversed(files)
             if suffix in readers and not (directory / name).is_symlink() and (directory / name).is_file()}
    for suffix, path in local.items():
        try:
            image = covers.embedded(path, readers[suffix])
        except OSError:
            continue
        if image:
            return image, min(covers.dimensions(image))
    return None, 0


def best_cover(directory, kind, search):
    """The embedded cover; a small one gives way to a larger match of `search`. None while that still runs, empty without any."""
    own, size = own_cover(directory, kind)
    if size >= covers.GOOD:
        return own
    found = search()
    if found and min(covers.dimensions(found[0][1])) > size:
        return found[0][1]
    return own or (None if found is None else b'')


def automatic_cover(directory, metadata, kind):
    from flask import Response
    book = metadata.get('chapterSeries') or library_tools.cover_book(directory, metadata, kind)
    image = best_cover(directory, kind, lambda: covers.ranked(book, timeout=4))
    if image is None:
        return Response(status=202, headers={'Retry-After':'2', 'Cache-Control':'private, no-store'})
    if not image:
        abort(404)
    response = Response(image, mimetype=_mime(image), headers={'Cache-Control':'private, no-cache'})
    response.add_etag()
    return response.make_conditional(request)


def chapter_image(item_id, file=0, page=0):
    directory, files, _ = _locate(item_id)
    path, suffix = _file(directory, files, file)
    if suffix not in ('cbz', 'pdf', 'epub'):
        abort(415, description='This chapter has no readable cover page.')
    _, image, _ = _page_data(path, suffix, page, True, 900, None)
    if not image:
        abort(404)
    from flask import Response
    return Response(image, mimetype=_mime(image), headers={'Cache-Control': 'private, no-store'})


def install(app, sessions):
    """Attach authenticated local library routes to the main Flask app."""

    library_tools.install(app,sessions,sys.modules[__name__])
    streaming.install(app)

    @app.post('/library')
    def aio_library_list():
        _authenticated(sessions)
        data = request.get_json(silent=True)
        if data is None:
            data = {}
        if not isinstance(data, dict):
            abort(400)
        kind = data.get('kind', '')
        query = data.get('q', '')
        if kind not in ('', 'audio', 'ebook', 'comic', 'manga') or not isinstance(query, str):
            abort(400)
        items = _library_items(kind, query[:120])
        folders = list(series.group(items).values()) if 'aio_series_cover' in app.view_functions else []
        for folder in folders:
            folder['chapters'] = [chapter['id'] for chapter in folder['chapters']]
        return jsonify(items=items, series=folders)

    @app.get('/media/<item_id>/cover')
    def aio_library_cover(item_id):
        _authenticated(sessions)
        directory, files, cover = _locate(item_id)
        metadata = _metadata(directory)
        kind = _kind(directory.name, files, metadata)
        chapter = series.from_directory(directory) if kind == 'manga' else None
        if chapter:
            choice = series.cover_page(getattr(request, 'profile', None), item_id)
            if choice:
                try:
                    return chapter_image(item_id, **choice)
                except (HTTPException, OSError, ValueError, RuntimeError):
                    pass
        manual = library_tools.manual_cover(directory)
        if manual:
            return library_tools.cover_response(manual)
        if chapter and not series.personal_cover(directory):
            try:
                return chapter_image(item_id)
            except (HTTPException, OSError, ValueError, RuntimeError):
                if 'aio_series_cover' in app.view_functions:
                    return app.view_functions['aio_series_cover'](chapter['id'])
        if cover:
            return cover_file(directory / cover.name)
        return automatic_cover(directory, metadata, kind)

    @app.get('/media/<item_id>/<int:file_index>')
    def aio_library_media(item_id, file_index):
        _authenticated(sessions)
        directory, files, _ = _locate(item_id)
        if not 0 <= file_index < len(files):
            abort(404)
        name, suffix = files[file_index]
        virtual = None
        if not (directory / name).exists():
            virtual = streaming.entry(directory, name)
        path = directory / name if virtual else _file(directory, files, file_index)[0]
        mime = {'m4b': 'audio/mp4', 'm4a': 'audio/mp4', 'm4v': 'video/mp4',
                'cbr': 'application/vnd.comicbook-rar',
                'opus': 'audio/ogg', 'oga': 'audio/ogg'}.get(suffix)
        mime = mime or mimetypes.guess_type(path.name)[0] or 'application/octet-stream'
        if virtual:
            torrent = virtual[0].get('type') == 'torrent'
            response = (torrentstream.respond if torrent else streaming.respond)(*virtual, mime=mime)
            if request.method == 'HEAD': return response
            return telemetry.transfer(response, item_id, directory.name, 'Torrent' if torrent else 'Usenet', virtual[1].get('size'))
        if request.method != 'HEAD': telemetry.playing(item_id, directory.name, 'Library')
        response = send_file(path, mimetype=mime, conditional=True, etag=True)
        response.headers['Accept-Ranges'] = 'bytes'
        response.headers['Cache-Control'] = 'private, no-store'
        return response

    @app.get('/reader/<item_id>/<int:file_index>/<int:page_number>')
    def aio_library_page(item_id, file_index, page_number):
        _authenticated(sessions)
        directory, files, _ = _locate(item_id)
        path, suffix = _file(directory, files, file_index)
        if suffix not in _READER:
            abort(415, description='This file is not a readable book.')
        found = streaming.entry(directory, files[file_index][0])
        telemetry.playing(item_id, directory.name, 'Usenet reader' if streaming.manifest(directory) else 'Reader',
                          pages=page_number, size=found[1].get('size') if found else None)
        inline=request.args.get('inline')=='1'
        width, layout = _view(request.args, suffix)
        count, image, text = _page_data(path, suffix, page_number, request.args.get('ocr') == '1' or inline, width, layout)
        if found and image:
            telemetry.transfer_bytes(item_id, len(image))
        language = request.args.get('lang', '')
        if request.args.get('ocr') == '1' and image:
            metadata = _metadata(directory)
            language = language or metadata.get('language', '')
            text = _ocr(image, language)
        image_url = url_for('aio_library_page_image', item_id=item_id, file_index=file_index,
                            page_number=page_number) if suffix != 'txt' else ''
        if image and inline:
            image_url='data:'+_mime(image)+';base64,'+base64.b64encode(image).decode()
        response = jsonify(count=count, image=image_url, text=text)
        response.headers['Cache-Control'] = 'private, no-store'
        return response

    @app.get('/reader/<item_id>/<int:file_index>/search')
    def aio_library_search(item_id, file_index):
        _authenticated(sessions)
        directory, files, _ = _locate(item_id)
        path, suffix = _file(directory, files, file_index)
        if suffix not in _READER or suffix == 'cbz':
            abort(415, description='This file has no text to search.')
        query = ' '.join(request.args.get('q', '').split())[:100]
        if len(query) < 2:
            abort(400, description='Enter at least two letters.')
        hits, more = _search(path, suffix, query, _view(request.args, suffix)[1])
        response = jsonify(hits=hits, more=more)
        response.headers['Cache-Control'] = 'private, no-store'
        return response

    @app.get('/reader/<item_id>/<int:file_index>/<int:page_number>/translated')
    def aio_library_translated(item_id, file_index, page_number):
        _authenticated(sessions)
        directory, files, _ = _locate(item_id)
        path, suffix = _file(directory, files, file_index)
        target = request.args.get('lang', '')
        if suffix not in _READER:
            abort(415)
        if target not in translation.LANGUAGES:
            abort(400, description='This language is not available.')
        if not translation.available():
            return jsonify(error='Translation is not installed on this server.'), 501
        width, layout = _view(request.args, suffix)
        try:
            result = _translated(path, suffix, page_number, width, layout, target, _metadata(directory).get('language', ''))
        except translation.Preparing as progress:
            return jsonify(preparing=round(float(progress.args[0]), 2)), 202
        except translation.Unavailable as error:
            return jsonify(error=str(error)), 503
        response = jsonify(result)
        response.headers['Cache-Control'] = 'private, no-store'
        return response

    @app.get('/reader/<item_id>/<int:file_index>/contents')
    def aio_library_contents(item_id, file_index):
        _authenticated(sessions)
        directory, files, _ = _locate(item_id)
        path, suffix = _file(directory, files, file_index)
        if suffix not in _READER:
            abort(415)
        response = jsonify(chapters=_contents(path, suffix, _view(request.args, suffix)[1]))
        response.headers['Cache-Control'] = 'private, no-store'
        return response

    @app.get('/reader/<item_id>/<int:file_index>/<int:page_number>/image')
    def aio_library_page_image(item_id, file_index, page_number):
        _authenticated(sessions)
        directory, files, _ = _locate(item_id)
        path, suffix = _file(directory, files, file_index)
        if suffix not in _READER or suffix == 'txt':
            abort(415)
        _, image, _ = _page_data(path, suffix, page_number, True, *_view(request.args, suffix))
        response = app.response_class(image, mimetype=_mime(image))
        response.headers['Cache-Control'] = 'private, no-store'
        return response

    return app
