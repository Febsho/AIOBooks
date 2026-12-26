"""The books of an author, from Audible, without translations, anthologies and duplicates."""
import re
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

import library_tools
import ratings

REGIONS = {'en': ('com', 'english'), 'de': ('de', 'german'), 'fr': ('fr', 'french'), 'es': ('es', 'spanish'),
           'it': ('it', 'italian')}
_ROLE = re.compile(r'\s+[-–—]\s+.*$')
_SKIP = re.compile(
    r'\b(summary|study guide|analysis of|companion|sampler|short stories|anthology|omnibus|box ?set|boxed set|'
    r'collection|zusammenfassung|sammelband|sammelbox|hörspiel|podcast|excerpt|leseprobe|bundle|trilogy|trilogie|'
    r'books? \d+\s*[-–&]\s*\d+|band \d+\s*[-–&]\s*\d+)\b', re.I)
_pool = ThreadPoolExecutor(4)


def _name(value):
    return ' '.join(library_tools._words(value))


def fetch(name, region):
    params = dict(author=name, num_results=50, products_sort_by='-ReleaseDate', image_sizes='1024,500',
                  response_groups='contributors,product_desc,series,product_attrs,media,rating')
    first = ratings.request_json(f'https://api.audible.{region}/1.0/catalog/products', dict(params, page=0))
    rows, total = list(first.get('products') or []), int(first.get('total_results') or 0)
    for page in range(1, min(6, -(-total // 50))):  # The first page is number 0.
        try:
            rows += ratings.request_json(f'https://api.audible.{region}/1.0/catalog/products',
                                         dict(params, page=page)).get('products') or []
        except Exception:
            break
    return rows


def books(name, rows, language, region='com'):
    wanted, found = _name(name), {}
    # A work is often listed in several series. The one with most books of this author says most.
    shared = Counter(s.get('title') for row in rows if row.get('language') == language for s in row.get('series') or [])
    for row in rows:
        title = str(row.get('title') or '').strip()
        # Translators are listed among the authors, with their role behind the name.
        people = [str(a.get('name') or '') for a in row.get('authors') or []]
        writers = [p for p in people if not _ROLE.search(p)]
        if (not title or not row.get('asin') or row.get('language') != language
                or row.get('content_delivery_type') not in ('SinglePartBook', 'MultiPartBook')
                or not writers or len(writers) > 2 or wanted not in map(_name, writers)
                or _name(title) == wanted or _SKIP.search(title + ' ' + str(row.get('subtitle') or ''))):
            continue
        votes = int((((row.get('rating') or {}).get('overall_distribution')) or {}).get('num_ratings') or 0)
        series = max((s for s in row.get('series') or [] if re.fullmatch(r'\d+(\.\d+)?', str(s.get('sequence') or ''))),
                     key=lambda s: shared[s.get('title')], default=None)
        images = row.get('product_images') or {}
        image = images.get('1024') or images.get('500') or ''
        date = str(row.get('release_date') or '')[:10]
        average = (((row.get('rating') or {}).get('overall_distribution')) or {}).get('display_average_rating')
        book = dict(id='audible:' + row['asin'], kind='audio', title=title, author=', '.join(writers), cover=image,
                    year=date[:4], released=date, votes=votes, language=language, subjects=[], metadataSource='Audible',
                    description=ratings_text(row.get('publisher_summary')),
                    metadata={k: v for k, v in dict(
                        Published=date, Publisher=row.get('publisher_name'),
                        Narrator=', '.join(n['name'] for n in row.get('narrators') or [] if n.get('name')),
                        Series=f"{series['title']} #{series['sequence']}" if series else '',
                        Duration=f"{row['runtime_length_min']} min" if row.get('runtime_length_min') else '').items() if v})
        if series:
            book['series'], book['number'] = series['title'], float(series['sequence'])
        try:
            if average and votes:
                book['rating'] = dict(provider='Audible', average=float(average), count=votes, scope='Edition',
                                      url=f'https://www.audible.{region}/pd/' + row['asin'])
        except ValueError:
            pass
        key = _name(re.sub(r'[\(\[].*?[\)\]]', ' ', title.split(':')[0]))
        old = found.get(key)
        # The recording people know, but the date on which the work first came out there.
        if old is None or votes > old['votes']:
            if old:
                book['released'] = min(filter(None, (book['released'], old['released'])), default='')
            found[key] = book
        elif date and (not old['released'] or date < old['released']):
            old['released'] = date
    rows = list(found.values())
    for book in rows:
        book['year'] = book['released'][:4]
    top = max((b['votes'] for b in rows), default=0)
    # Forgotten single stories and private recordings have next to no ratings.
    main = [b for b in rows if 'series' in b or b['votes'] >= max(3, top * .002)]
    return sorted(main if len(main) >= 3 else rows, key=lambda b: -b['votes'])[:60]


def ratings_text(value):
    import html
    return ' '.join(html.unescape(re.sub('<[^>]+>', ' ', value or '')).split())[:6000]


def lookup(name, language=''):
    """Books in the requested language, else in the one with the most known titles."""
    codes = [language] if language in REGIONS else ['en', 'de']
    results = list(_pool.map(lambda code: _safe(name, code), codes))
    best = max(results, key=lambda rows: sum(b['votes'] for b in rows))
    if not best and language in REGIONS and language != 'en':
        best = _safe(name, 'en')
    return best


def _safe(name, code):
    region, wanted = REGIONS[code]
    try:
        # The US shop also lists many translations, the local one knows the rest.
        rows = {row.get('asin'): row for place in dict.fromkeys(('com', region)) for row in fetch(name, place)}
        return books(name, rows.values(), wanted, region)
    except Exception as error:
        print('author', type(error).__name__, flush=True)
        return []
