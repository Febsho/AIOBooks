"""Turns release names into a short, readable list and puts the one to take first."""
import re
import matching

_FORMAT = re.compile(r'(?<![^\W_])(m4b|mp3|m4a|flac|opus|aac|ogg|wav|epub|pdf|mobi|azw3|cbz|cbr)(?![^\W_])', re.I)
_QUALITY = re.compile(r'\b(320\s?kbps|256\s?kbps|192\s?kbps|128\s?kbps|64\s?kbps|lossless|hi.?res|retail|abridged|unabridged|1080p|4k)\b', re.I)


# Words in a release name that describe the file, not the book.
_NOISE = re.compile(r'\b(?:m4b|mp3|m4a|aac|flac|opus|ogg|epub|pdf|mobi|azw3|cbz|cbr|\d{2,3}\s?k(?:bps|bit)?|vbr|cbr|'
                    r'unabridged|abridged|ungek(?:ü|ue)rzte?|gek(?:ü|ue)rzte?|ungek|audiobooks?|h(?:ö|oe)rb(?:u|ü|ue)ch(?:er)?|hoerspiel|hörspiel|'
                    r'e-?books?|web-?rip|nfo|par2|yenc)\b', re.I)
# Tags that are also ordinary words: "The English Patient", "Digital Fortress".
_WORDS = r'(?:german|deutsch(?:e[rs]?)?|ger|english|eng|french|spanish|italian|retail|repost|repack|proper|complete|digital|lossless|hi-?res)'
_AMBIGUOUS = re.compile(r'\b' + _WORDS + r'\b', re.I)
_GAP = '\x01'
# Such a word is a tag when only other tags, a year or punctuation follow it.
_TRAILING = re.compile(r'\b' + _WORDS + r'\b(?=(?:[\s.,+|()\[\]{}\x01–-]|(?:19|20)\d\d(?!\d))*$|[\s.,+|()\[\]{}–-]*(?:(?:19|20)\d\d[\s)\]]*)?\x01)', re.I)


def _denoise(text):
    '''Remove the words that describe the file, but keep the same words inside a title.'''
    text = _BITRATE.sub(_GAP, _NOISE.sub(_GAP, text))
    text = re.sub(r'\[[^\]]*\]|\([^)]*\)|\{[^}]*\}', lambda m: _AMBIGUOUS.sub(_GAP, m[0]), text)
    # Scene releases shout their tags.
    text = _AMBIGUOUS.sub(lambda m: _GAP if m[0].isupper() else m[0], text)
    found = 1
    while found:
        text, found = _TRAILING.subn(_GAP, text)
    return text.replace(_GAP, ' ')
_BITRATE = re.compile(r'(?<!\d)(32|48|56|62|64|80|96|112|128|160|192|224|256|320)\s?k(?:bps|bit)?(?![a-z])', re.I)
_YEAR = re.compile(r'(?<!\d)(19\d\d|20\d\d)(?!\d)')
_NARRATOR = re.compile(r'\b(?:gelesen von|gesprochen von|read by|narrated by)\s+([^-–()\[\]{}|,]{3,40}?)(?=\s*(?:[-–()\[\]{}|,]|$|\b(?:19|20)\d\d\b))', re.I)


def parse(title):
    """A readable name and the details hidden in a release name."""
    text = re.sub(r'\byEnc\b.*$|[\[(]\s*\d+\s*/\s*\d+\s*[\])]|\.(?:nzb|rar|par2|zip|r\d\d)\b|\.part\d+\b|["\x00-\x1f]', ' ', str(title)[:300], flags=re.I)
    if text.count(' ') < 2:
        # Scene style: dots for spaces and the group at the end.
        text = re.sub(r'-[A-Za-z0-9]{2,12}\s*$', ' ', text.strip()) if re.search(r'[._]', text) else text
        text = re.sub(r'[._]+', ' ', text)
    else:
        text = text.replace('_', ' ')
    narrator = _NARRATOR.search(text)
    bitrate = _BITRATE.search(text)
    reader = ''
    if narrator:
        # The reader's name ends where the file details begin.
        reader = _AMBIGUOUS.split(_NOISE.split(_BITRATE.split(narrator[1])[0])[0])[0].strip(' .')
    years = _YEAR.findall(text)
    edition = 'Ungekürzt' if re.search(r'\b(unabridged|ungek\w*)', text, re.I) else (
        'Gekürzt' if re.search(r'\b(abridged|gek(?:ü|ue)rzt\w*)', text, re.I) else '')
    name = text if not reader else re.sub(r'\b(?:gelesen von|gesprochen von|read by|narrated by)\s+' + re.escape(reader), ' ', text, flags=re.I)
    name = _denoise(name)
    name = re.sub(r'[\[({]\s*(?:19|20)\d\d\s*[\])}]', ' ', name)
    bracketed = re.findall(r'[\[({]\s*((?:19|20)\d\d)\s*[\])}]', text)
    year = bracketed[-1] if bracketed else ''
    if not year and len(years) == 1:
        # A number standing alone after a dash is the title, as in "Orwell - 1984".
        name, found = re.subn(r'(?<=[^-–|\s])\s+' + years[0] + r'(?=\s*(?:$|[-–|\[({]))', ' ', name)
        year = years[0] if found else ''
    name = re.sub(r'[\[({][\W_]*[\])}]', ' ', name)
    name = re.sub(r'\s*[-–|]+(?:\s*[-–|]+)+\s*', ' – ', name)
    name = re.sub(r'\s+[-–|]\s+', ' – ', re.sub(r'\s+', ' ', name)).strip(' -–|.,_+')
    return dict(clean=name or str(title)[:120], bitrate=f'{bitrate[1]} kbps' if bitrate else '',
                year=year, edition=edition,
                narrator=reader)


_LANGUAGES = {'de': 'German', 'en': 'English', 'fr': 'French', 'es': 'Spanish', 'it': 'Italian', 'nl': 'Dutch',
              'ja': 'Japanese', 'pl': 'Polish', 'pt': 'Portuguese'}
# Smallest and largest size that can be a whole book, per kind.
_SIZES = dict(audio=(8_000_000, 8_000_000_000), ebook=(20_000, 600_000_000), comic=(1_000_000, 6_000_000_000))
_FORMATS = dict(audio=('M4B', 'M4A', 'MP3', 'FLAC', 'OPUS', 'AAC', 'OGG', 'WAV'), ebook=('EPUB', 'AZW3', 'MOBI', 'PDF'), comic=('CBZ', 'CBR', 'PDF'))
_SURE = {'confirmed': 0, 'plausible': 0, 'library': 0, 'title': 1, 'chapter': 1, 'edition': 2, 'possible': 3}


def readable_size(size):
    if size >= 1_000_000_000:
        return f'{size / 1_000_000_000:.1f} GB'
    return f'{size / 1_000_000:.0f} MB' if size >= 9_500_000 else f'{size / 1_000_000:.1f} MB'


def facts(row):
    title = str(row.get('title', ''))[:300]
    fmt = _FORMAT.search(title)
    parsed = parse(title)
    return dict(parsed, format=fmt[1].upper() if fmt else str(row.get('fmt') or '').upper().replace('UNKNOWN', ''),
                size=int(row.get('size') or 0))


def compatible(title, kind):
    formats = _FORMAT.findall(title)
    return not formats or kind not in _FORMATS or any(fmt.upper() in _FORMATS[kind] for fmt in formats)


def usable(row):
    """Whether a post can be the book at all."""
    title = str(row.get('title', ''))
    fmt = row.get('fmt') or (row.get('edition') or {}).get('Format') or ''
    if matching.JUNK.search(title) or not compatible(title + ' ' + str(fmt), row.get('kind')):
        return False
    if row.get('source', '').startswith(('LibriVox', 'Gutenberg')):
        return True
    low, high = _SIZES.get(row.get('kind'), (0, 1 << 62))
    size = int(row.get('size') or 0)
    return not size or low <= size <= high


def unique(rows, mode='smart'):
    """The same post listed by two indexers is one choice. `mode`: by name and size, by name, or not at all."""
    if mode == 'off':
        return list(rows)
    seen, out = {}, []
    for row in rows:
        name = re.sub(r'[\W_]+', '', str(row.get('title', '')).casefold())
        size = int(row.get('size') or 0)
        # Within a factor of two, only a bounded number of distinct sizes survive.
        key = row.get('kind'), name
        if mode == 'name':
            if key not in seen:
                seen[key] = ()
                out.append(row)
            continue
        bucket = size.bit_length()
        if any(abs(size - length) <= max(size, length) * .02
               for n in (bucket - 1, bucket, bucket + 1) for length in seen.get((key, n), ())):
            continue
        seen.setdefault((key, bucket), []).append(size)
        out.append(row)
    return out


def rank(row):
    """Smaller is better: a sure match, then stated language, then a good format and ready to use."""
    info = facts(row)
    status = _SURE.get((row.get('match') or {}).get('status'), 1)
    order = _FORMATS.get(row.get('kind'), ())
    fmt = order.index(info['format']) if info['format'] in order else len(order)
    ready = 0 if row.get('source') in ('TorBox Cache', 'TorBox Cloud') else 1
    abridged = 1 if info['edition'] == 'Gek\u00fcrzt' else 0
    return (status, bool(row.get('assumed')), abridged, fmt, ready, -(row.get('match') or {}).get('score', 0))


def source_name(row):
    """Where the post comes from: the indexer or library, without the protocol's language note."""
    source = str(row.get('source') or '')
    return 'LibriVox' if source.startswith('LibriVox') else source


def describe(row, book, best):
    info = facts(row)
    status = (row.get('match') or {}).get('status', '')
    sure = status in ('confirmed', 'plausible', 'title') and book and book.get('kind') in ('audio', 'ebook')
    name = book.get('title') if sure else info['clean']
    chapter = row.get('chapterNumber')
    if chapter:
        name = 'Chapter ' + str(chapter) + ' \u00b7 ' + info['clean']
    author = str(row.get('sourceAuthor') or '')
    if not author and book and status in ('confirmed', 'plausible'):
        author = str(book.get('author') or '')
    named = _YEAR.findall(str(row.get('title', '')))
    year = (info['year'] or str(row.get('sourceYear') or '')[:4]
            or str(((row.get('match') or {}).get('sourceYears') or [''])[0]) or (named[0] if len(named) == 1 else ''))
    language = '' if row.get('assumed') else _LANGUAGES.get(row.get('lang') or '', '')
    # The release's own count, else what the book usually has (editions differ, so "about").
    pages = str(row.get('pages') or '')
    if not pages.isdigit() or pages == '0':
        usual = str((book or {}).get('pages') or ((book or {}).get('metadata') or {}).get('Pages') or '')
        pages = 'about ' + usual if usual.isdigit() and usual != '0' and (book or {}).get('kind') == 'ebook' else ''
    first = [source_name(row), readable_size(info['size']) if info['size'] else 'Size unknown',
             pages + ' pages' if pages else '', year or 'Year unknown',
             language or 'Language not stated']
    second = [info['format'], info['bitrate'],
              {'Ungek\u00fcrzt': 'Unabridged', 'Gek\u00fcrzt': 'Abridged'}.get(info['edition'], ''),
              'by ' + author[:120] if author else '', 'read by ' + info['narrator'] if info['narrator'] else '']
    third = {'confirmed': 'Right book', 'plausible': 'Right book', 'title': 'Title matches', 'library': 'Already in your library',
             'edition': 'Check the edition', 'possible': 'Might be something else'}.get(status, '')
    if best:
        third = ' \u00b7 '.join(x for x in ('\u2605 Recommended', third) if x)
    lines = [' \u00b7 '.join(x for x in line if x) for line in (first, second)] + [third]
    return dict(name=str(name or '')[:300], description='\n'.join(x for x in lines if x), source=source_name(row))


def present(rows, book=None, prefer=(), prefs=None):
    """Search results without junk and doubles, best first, each with a readable name."""
    # `prefer`: the profile's languages, when the search itself names none.
    prefer = (prefer,) if isinstance(prefer, str) and prefer else tuple(prefer or ())

    def order(row):
        if prefs:
            return prefs.key(row, prefer)
        key = rank(row)
        code = row.get('lang')
        return (key[0], prefer.index(code) if code in prefer else len(prefer), *key[1:])

    rows = sorted((row for row in rows if usable(row)), key=order)
    modes = {prefs.of(row)['dedup'] for row in rows} if prefs else set()
    mode = modes.pop() if len(modes) == 1 else 'smart'
    rows = unique(rows) if mode == 'smart' else unique(rows, mode)
    if book and book.get('kind') == 'manga':
        rows.sort(key=lambda row: float(row.get('chapterNumber') or 1e9))
    best = next((i for i, row in enumerate(rows)
                 if (row.get('match') or {}).get('status') in ('confirmed', 'plausible', 'title')), None)
    if book is None or book.get('kind') == 'manga':
        best = None
    return [dict(row, display=describe(row, book, i == best)) for i, row in enumerate(rows)]
