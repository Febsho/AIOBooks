"""Reading order, similar titles and the works of manga and comic authors."""
import copy
import re
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from difflib import SequenceMatcher
from functools import lru_cache

import requests

import authors
import catalog
import manga
import matching
import ratings

_MEDIA = """id type format isAdult title {english romaji native} synonyms description genres
  coverImage {extraLarge large} startDate {year month day} status volumes chapters averageScore popularity
  stats {scoreDistribution {amount}} staff(perPage:12,sort:RELEVANCE) {edges {role node {name {full}}}}"""
_RELATIONS = """relations {edges {relationType node {%s %%s}}}""" % _MEDIA
_ONE = 'query($id:Int,$search:String){Media(id:$id,search:$search,type:MANGA,sort:SEARCH_MATCH){%s %s recommendations(sort:RATING_DESC,perPage:25){nodes{mediaRecommendation{%s}}}}}' % (
    _MEDIA, _RELATIONS % (_RELATIONS % ''), _MEDIA)
_STAFF = """query($id:Int){Staff(id:$id){id name{full native} image{large} description siteUrl
  staffMedia(type:MANGA,sort:POPULARITY_DESC,perPage:50){edges{staffRole node{%s}}}}}""" % _MEDIA
_PEOPLE = 'query($search:String){Page(perPage:50){staff(search:$search){id name{full native}}}}'
_LABELS = {'PREQUEL': 'Prequel', 'SEQUEL': 'Sequel', 'PARENT': 'Main story', 'SIDE_STORY': 'Side story',
           'SPIN_OFF': 'Spin-off'}
_NUMBER = re.compile(r'(?i)[\s,:·–—-]*(?:\b(?:chapter|volume|vol|book|band|kapitel|part|issue)\b\.?\s*|#\s*)(\d+(?:\.\d+)?).*$')
_CREATOR = re.compile(r'story|art|original creator|illustration', re.I)


def base(title):
    """A series name without the volume or chapter that a library title carries."""
    return _NUMBER.sub('', title or '').strip(' ,:·–—-') or (title or '').strip()


def _bare(title):
    """The words of a title without a remark in brackets, which often names a translation."""
    return ' '.join(matching.tokens(re.sub(r'[\(\[].*', '', title)))


def _anilist(query, variables):
    if manga._retry.get('anilist', 0) > time.monotonic():
        raise RuntimeError('AniList is resting')
    response = requests.post('https://graphql.anilist.co', timeout=10, json=dict(query=query, variables=variables))
    if response.status_code == 404:
        return {}
    if response.status_code == 429:
        manga._retry['anilist'] = time.monotonic() + 60
    response.raise_for_status()
    return response.json().get('data') or {}


def _book(node):
    """A catalog entry, or nothing for novels, anime and adult titles."""
    if node.get('type') != 'MANGA' or node.get('format') not in ('MANGA', 'ONE_SHOT') or node.get('isAdult'):
        return None
    try:
        return manga.document(node)
    except (ValueError, TypeError, KeyError, IndexError, AttributeError):
        return None


def _started(node):
    start = node.get('startDate') or {}
    return start.get('year') or 9999, start.get('month') or 13, start.get('day') or 32


def _names(book):
    return {' '.join(matching.tokens(t)) for t in [book['title'], *(book.get('aliases') or [])]}


def _work(node, book, label):
    count = node.get('volumes') or 0
    extra = f'{count} volume' + ('s' if count != 1 else '') if count else ''
    return dict(title=book['title'], number=None, label=' · '.join(filter(None, (label, extra))), book=book)


def manga_series(media):
    """The main line in the order of publication, then what surrounds it."""
    main, aside, todo, seen = {}, {}, [(media, 'main')], set()
    while todo:
        node, role = todo.pop(0)
        if node['id'] in seen:
            continue
        seen.add(node['id'])
        book = _book(node)
        if book:
            (main if role == 'main' else aside)[node['id']] = (node, book, _LABELS.get(role, 'Main story'))
        for edge in (node.get('relations') or {}).get('edges') or []:
            kind = edge['relationType']
            if kind in ('PREQUEL', 'SEQUEL', 'PARENT') and role == 'main':
                todo.append((edge['node'], 'main'))
            elif kind in ('SIDE_STORY', 'SPIN_OFF') and role == 'main':
                todo.append((edge['node'], kind))
    main = sorted(main.values(), key=lambda row: _started(row[0]))
    aside = sorted((row for key, row in aside.items()), key=lambda row: _started(row[0]))
    order = []
    if main:
        works = [_work(*row) for row in main]
        for number, work in enumerate(works, 1):
            work['number'] = number if len(works) > 1 else None
        order.append(dict(name='Reading order', works=works))
    if aside:
        order.append(dict(name='Side stories & spin-offs', works=[_work(*row) for row in aside]))
    return order


def _manga(key, title):
    variables = dict(id=int(key[8:])) if re.fullmatch(r'AniList:\d+', key) else dict(search=base(title))
    media = _anilist(_ONE, variables).get('Media')
    if not media:
        return None
    if 'search' in variables:
        # A search always answers with something. Take it only when it is this title.
        found, wanted = _book(media), ' '.join(matching.tokens(base(title)))
        if not found or not any(wanted == name or wanted.startswith(name + ' ') for name in _names(found) if name):
            return None
    rows = [_book(n['mediaRecommendation']) for n in (media.get('recommendations') or {}).get('nodes') or []
            if n.get('mediaRecommendation')]
    return dict(order=manga_series(media), similar=[b for b in rows if b], subjects=media.get('genres') or [], source='AniList')


def _audible(title, author, kind, series, language):
    """Series and similar titles of an audiobook or e-book, from the audiobook shop."""
    author = author.split(',')[0].strip()
    rows = authors.lookup(author, language) if author else []
    wanted = ' '.join(matching.tokens(base(title)))
    own = next((b for b in rows if ' '.join(matching.tokens(base(b['title']))) == wanted), None) or next(
        (b for b in rows if wanted and (' '.join(matching.tokens(b['title'])) + ' ').startswith(wanted + ' ')), None)
    name = (own or {}).get('series') or base(series)
    found = [b for b in rows if name and authors._name(b.get('series') or '') == authors._name(name)]
    order = []
    if len(found) > 1:
        found.sort(key=lambda b: (b['number'], -b['votes']))
        works, seen = [], set()
        for b in found:
            if b['number'] not in seen:
                seen.add(b['number'])
                works.append(dict(title=b['title'], number=b['number'], label='#' + format(b['number'], 'g'), book=b))
        order.append(dict(name=found[0]['series'], works=works))
    similar = []
    if own:
        try:
            region = 'com' if language in ('', 'en') else authors.REGIONS.get(language, ('com',))[0]
            data = ratings.request_json(f'https://api.audible.{region}/1.0/catalog/products/{own["id"][8:]}/sims',
                                        dict(num_results=40, similarity_type='RawSimilarities', image_sizes='500',
                                             response_groups='contributors,product_desc,series,product_attrs,media,rating'))
            for row in data.get('similar_products') or []:
                if row.get('language') != (own.get('language') or 'english'):
                    continue
                writers = [a.get('name') for a in row.get('authors') or [] if a.get('name') and not authors._ROLE.search(a['name'])]
                if writers:
                    similar += authors.books(writers[0], [row], row.get('language'), region)
        except Exception as error:
            print('related', type(error).__name__, flush=True)
    similar += [b for b in rows if b is not own and b not in found]
    return dict(order=order, similar=similar, subjects=[], source='Audible' if rows else '')


_WORDS = {w: n for n, w in enumerate('one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen '
                                     'sixteen seventeen eighteen nineteen twenty'.split(), 1)}
_VOLUME = re.compile(r'(?i)^[\s,:.–—-]*(?:volume|vol\.?|bd\.?|band|tome)\s*(\d{1,3}|%s)\b' % '|'.join(_WORDS))


def _comic(title, author, series):
    """The numbered volumes of a comic series, without collected editions."""
    name, writer = base(series) or base(title), author.split(',')[0].strip()
    words = matching.tokens(name)
    if not words or not writer:
        return None
    query = ' '.join(re.findall(r'\w+', name))
    docs = catalog.get('https://openlibrary.org/search.json', dict(
        q=f'title:"{query}" author:"{matching.tokens(writer)[-1]}"', limit=100, fields=catalog._fields + ',subtitle,edition_count')).get('docs') or []
    found = {}
    for doc in docs:
        full = (doc.get('title') or '') + ' ' + (doc.get('subtitle') or '')
        start = re.match(r'(?i)(?:the\s+)?' + r'\W+'.join(map(re.escape, re.findall(r'\w+', re.sub(r'(?i)^the\s+', '', name)))), full)
        number = start and _VOLUME.match(full[start.end():])
        if not number:
            continue
        value = _WORDS.get(number[1].casefold()) or int(number[1])
        score = bool(doc.get('cover_i')), doc.get('edition_count') or 0
        if value and value <= 200 and (value not in found or score > found[value][0]):
            rest = re.sub(r'^[\s,:–—-]+', '', full[start.end() + number.end():]).strip()
            book = dict(catalog.ol_doc(doc, 'comic'), title=f'{name}, Vol. {value}' + (f': {rest}' if rest else ''))
            found[value] = score, book
    works = [dict(title=b['title'], number=n, label=f'Volume {n}', book=b) for n, (_, b) in sorted(found.items())]
    return dict(order=[dict(name=name, works=works)] if len(works) > 1 else [], similar=[], subjects=[],
                source='Open Library' if works else '')


def shelf_matches(kind, title, author, subjects):
    """Titles of the catalog that share rare subjects or the author."""
    catalog._base_shelves(kind, 'global', wait=False)
    with catalog._lock:
        groups = list(catalog._daily.get(kind, (-1, []))[1])
    books = {b['id']: b for _, rows in groups for b in rows}
    own, people = ' '.join(matching.tokens(base(title))), set(matching.tokens(author))
    if not subjects:
        subjects = next((b.get('subjects') or [] for b in books.values()
                         if ' '.join(matching.tokens(base(b['title']))) == own), [])
    wanted = {s.casefold() for s in subjects if isinstance(s, str)}
    common = Counter(s.casefold() for b in books.values() for s in set(b.get('subjects') or []) if isinstance(s, str))
    scored = []
    for b in books.values():
        score = sum(1 / common[s] ** .5 for s in {str(s).casefold() for s in b.get('subjects') or []} & wanted)
        if people and people <= set(matching.tokens(b.get('author') or '')):
            score += 3
        if score > 0 and b.get('cover') and ' '.join(matching.tokens(base(b['title']))) != own:
            scored.append((score, b))
    scored.sort(key=lambda row: -row[0])
    return [copy.deepcopy(b) for _, b in scored[:40]]


@lru_cache(maxsize=600)
def _lookup(key, title, author, kind, series, language, bucket):
    if kind == 'manga':
        return _manga(key, title)
    if kind == 'comic':
        return _comic(title, author, series)
    return _audible(title, author, kind, series, language)


def lookup(key, title, author, kind, series='', subjects=(), language=''):
    try:
        result = _lookup(key if kind == 'manga' else '', title, author, kind, series, language, int(time.time() // 21600))
    except Exception as error:
        print('related', kind, type(error).__name__, flush=True)
        result = None
    result = copy.deepcopy(result or dict(order=[], similar=[], subjects=[], source=''))
    own, seen, similar = ' '.join(matching.tokens(base(title))), set(), []
    known = {b['id'] for group in result['order'] for b in (w['book'] for w in group['works']) if b}
    more = [] if len(result['similar']) >= 20 else shelf_matches(kind, title, author, list(subjects) or result['subjects'])
    for book in result['similar'] + more:
        name = ' '.join(matching.tokens(base(book['title'])))
        if name and name != own and _bare(book['title']) != own and name not in seen and book['id'] not in known:
            seen.add(name)
            similar.append(book)
    result['similar'] = similar[:40]
    for book in [w['book'] for group in result['order'] for w in group['works'] if w['book']] + result['similar']:
        if kind == 'ebook' and book['kind'] == 'audio':
            as_ebook(book)
    del result['subjects']
    return result


_ready, _asked = {}, set()
_pool = ThreadPoolExecutor(2)


def _prepare(key, item):
    try:
        found = lookup('', item['title'], item['author'], item['kind'], (item.get('facets') or {}).get('series', ''),
                       (item.get('facets') or {}).get('genres', '').split(', '), str(item.get('language') or '')[:2].lower())
        order = [w['book'] for g in found['order'] for w in g['works'] if w['book']]
        if len(_ready) >= 500:
            _ready.pop(next(iter(_ready)))
        _ready[key] = time.monotonic() + 86400, found['similar'] or order
    finally:
        _asked.discard(key)


def personal(items, positions):
    """Shelves made from the titles somebody opened last. What is not known yet is looked up for the next visit."""
    opened = [i for i in items if (positions.get(i['id']) or {}).get('at') and not positions[i['id']].get('reset')]
    opened.sort(key=lambda i: -positions[i['id']]['at'])
    owned = {_bare(base(i['title'])) for i in items}
    groups, names, used = [], set(), set()
    for item in opened[:8]:
        name = _bare(base(item['title']))
        if not name or name in names or len(groups) == 3:
            continue
        names.add(name)
        facets = item.get('facets') or {}
        key = item['kind'], name, item['author'], facets.get('series'), facets.get('genres'), item.get('language')
        until, rows = _ready.get(key, (0, []))
        if until < time.monotonic() and key not in _asked:
            _asked.add(key)
            _pool.submit(_prepare, key, item)
        rows = [b for b in rows if b.get('cover') and b['id'] not in used and _bare(base(b['title'])) not in owned]
        if len(rows) >= 5:
            used.update(b['id'] for b in rows)
            verb = 'listened to' if item['kind'] == 'audio' else 'read'
            groups.append((f'Because you {verb} “{base(item["title"])}”', copy.deepcopy(rows[:30])))
    return groups


def as_ebook(book):
    """The same work in the format the reader asked for."""
    book.update(id='ebook:' + book['id'], kind='ebook',
                metadata={k: v for k, v in book['metadata'].items() if k not in ('Narrator', 'Duration', 'Publisher')})
    return book


def mangaka(name):
    """The works of a manga author with what AniList knows about the person."""
    try:
        return _mangaka(name.casefold(), name, int(time.time() // 21600))
    except Exception as error:
        print('author manga', type(error).__name__, flush=True)
        return dict(books=[b for b in shelf_matches('manga', '', name, []) if b.get('author')], about=None)


@lru_cache(maxsize=300)
def _mangaka(key, name, bucket):
    # Long vowels are spelled in several ways (Eiichiro, Eiichirou), so the single names are tried as well.
    wanted, best = ' '.join(sorted(matching.tokens(name))), (0, None)
    for term in dict.fromkeys([name, *reversed(name.split())]):
        for person in (_anilist(_PEOPLE, dict(search=term)).get('Page') or {}).get('staff') or []:
            full = ' '.join(sorted(matching.tokens(person['name'].get('full') or '')))
            score = 1 if name == person['name'].get('native') else SequenceMatcher(None, wanted, full).ratio()
            best = max(best, (score, person['id']), key=lambda row: row[0])
        if best[0] >= .85:
            break
    person = _anilist(_STAFF, dict(id=best[1])).get('Staff') if best[0] >= .85 else None
    if not person:
        return dict(books=[], about=None)
    books = {}
    for edge in person['staffMedia']['edges']:
        node, book = edge['node'], None
        if _CREATOR.search(edge['staffRole']) and not re.search('assist', edge['staffRole'], re.I):
            book = _book(node)
        if book and book['id'] not in books:
            released = (book['metadata'].get('Published') or str(book['year'] or ''))
            books[book['id']] = dict(book, released=released, votes=node.get('popularity') or 0)
    about = re.sub(r'~!.*?!~|<[^>]+>|\[([^\]]*)\]\([^)]*\)|__|\*\*', r'\1', person.get('description') or '', flags=re.S)
    return dict(books=list(books.values()),
                about=dict(image=(person.get('image') or {}).get('large') or '', description=' '.join(about.split())[:1200],
                           url=person.get('siteUrl') or ''))


def comic_author(name):
    wanted, rows = set(matching.tokens(name)), []
    for book in catalog.search(name, 'comic', 'global'):
        if any(wanted <= set(matching.tokens(a)) for a in book.get('authorNames') or [book.get('author') or '']):
            votes = (book.get('rating') or {}).get('count') or 0
            row = dict(book, released=str(book.get('year') or ''), votes=votes)
            number = _NUMBER.search(book['title'])
            if number:
                row.update(series=base(book['title']), number=float(number[1]))
            rows.append(row)
    return sorted(rows, key=lambda b: (not b.get('cover'), -b['votes']))
