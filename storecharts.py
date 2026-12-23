"""Daily Apple Books chart snapshots, independent of the slower catalog rebuild."""
import copy
import html
import json
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from itertools import zip_longest

import requests

MARKETS = {'us': 'US', 'gb': 'UK', 'de': 'Germany', 'fr': 'France'}
FEEDS = {'comic': 'toppaidebooks/limit=100/genre=10015',
         'audio': 'topaudiobooks/limit=50', 'ebook': 'toppaidebooks/limit=50'}
_pool = ThreadPoolExecutor(3)
_lock = threading.Lock()
_state = {}
_pending = {}


def entry(item, kind):
    def label(key):
        return (item.get(key) or {}).get('label', '').strip()
    key = item['id']['attributes']['im:id']
    category = item['category']['attributes']
    genre = str(category.get('im:id', ''))
    title, author = label('im:name'), label('im:artist')
    publisher = label('im:publisher')
    if not key.isdigit() or not title or not author:
        return
    if kind == 'comic':
        if genre not in ('9026', '10015') or re.search(
                r'\bmanga\b|viz media|kodansha|yen press|seven seas entertainment|tokyopop', title+' '+publisher, re.I):
            return
    if kind == 'ebook' and (genre in ('9026', '10015', '10016') or genre.startswith('1134')):
        return
    art = item['im:image'][-1]['label']
    if not re.match(r'https://[\w.-]+\.mzstatic\.com/', art):
        return
    art = re.sub(r'/\d+x\d+bb\.(?:png|jpg)$', '/600x600bb.jpg', art)
    date = label('im:releaseDate')[:10]
    summary = html.unescape(re.sub('<[^>]+>', ' ', label('summary')))
    metadata = {k:v for k,v in [('Published', date), ('Publisher', publisher)] if v}
    url = label('id').split('?')[0]
    return dict(id=('apple:' if kind == 'audio' else 'apple-'+kind+':')+key,
                kind=kind, title=title, author=author, cover=art, year=date[:4],
                subjects=[category['term']] if category.get('term') else [],
                description=' '.join(summary.split())[:6000], metadata=metadata,
                metadataSource='Apple Books', seriesUrl=url if url.startswith('https://books.apple.com/') else '')


def fetch(kind, market):
    url = f'https://itunes.apple.com/{market}/rss/{FEEDS[kind]}/json'
    response = requests.get(url, timeout=(3, 6), headers={'User-Agent':'AIOBooks/1.0'})
    response.raise_for_status()
    rows = []
    for item in response.json()['feed']['entry']:
        try:
            book = entry(item, kind)
        except (KeyError, TypeError, AttributeError, IndexError, ValueError):
            continue
        if book:
            rows.append(dict(book, market=market))
    if kind == 'audio' and rows:
        try:
            ids = ','.join(book['id'].split(':')[1] for book in rows)
            lookup = requests.get('https://itunes.apple.com/lookup',
                                  params=dict(id=ids, country=market.upper()), timeout=(3, 6))
            lookup.raise_for_status()
            details = {str(d['collectionId']):d for d in lookup.json()['results'] if d.get('collectionId')}
            for book in rows:
                detail = details.get(book['id'].split(':')[1], {})
                desc = detail.get('description') or ''
                book['description'] = html.unescape(re.sub('<[^>]+>', ' ', desc))[:6000] or book['description']
                if detail.get('trackTimeMillis'):
                    book['metadata']['Duration'] = str(round(detail['trackTimeMillis']/60000))+' min'
        except (requests.RequestException, TypeError, KeyError, ValueError, AttributeError):
            pass
    return rows


def _update(path, kind, day, old):
    charts = dict(old)
    changed = False
    for market in MARKETS:
        try:
            rows = fetch(kind, market)
        except (requests.RequestException, KeyError, TypeError, ValueError, AttributeError):
            continue
        if rows:
            charts[market] = rows
            changed = True
            with _lock:
                _state[path] = (day, dict(charts))
    if changed:
        try:
            tmp = path.with_suffix('.tmp')
            tmp.write_text(json.dumps([day, charts], ensure_ascii=False))
            tmp.replace(path)
        except OSError:
            pass


def snapshot(directory, kind, wait):
    path = directory / f'apple-charts-{kind}.json'
    day = int(time.time()//86400)
    with _lock:
        if path not in _state:
            try:
                stamp, rows = json.loads(path.read_text())
                if not isinstance(rows, dict):
                    raise ValueError()
                _state[path] = (stamp, rows)
            except (OSError, ValueError, TypeError):
                _state[path] = (-1, {})
        stamp, rows = _state[path]
        future, started = _pending.get(path, (None, 0))
        if stamp != day and (future is None or (future.done() and time.monotonic()-started > 300)):
            future = _pool.submit(_update, path, kind, day, rows)
            _pending[path] = (future, time.monotonic())
    if wait and not rows and future:
        try:
            future.result(timeout=3)
        except TimeoutError:
            pass
    with _lock:
        return copy.deepcopy(_state[path][1]) if wait else {}


def selections(charts, kind):
    groups, seen, batches = [], set(), []
    for market, name in MARKETS.items():
        rows = charts.get(market, [])
        if not rows:
            continue
        groups.append(('Apple Books · '+name, rows))
        # Keep each market visible and limit repeats by author or comics imprint.
        counts = {}
        batch = []
        for book in rows:
            title = re.sub(r'\b(?:vol(?:ume)?\.?|book|tome)\s*\d+.*', '', book['title'].casefold()).strip(' ,:')
            key = book['metadata'].get('Publisher') if kind == 'comic' else book['author']
            if title in seen or counts.get(key, 0) >= 3:
                continue
            batch.append(book)
            seen.add(title)
            counts[key] = counts.get(key, 0)+1
            if len(batch) == 10:
                break
        batches.append(batch)
    featured = [b for pair in zip_longest(*batches) for b in pair if b]
    if featured:
        groups.insert(0, ('Across the Charts · Apple Books', featured))
    return groups


def cached(path):
    with _lock:
        return list(_state.get(path, (None, {}))[1].values())
