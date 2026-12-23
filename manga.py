"""Series metadata for Japanese manga. Never treat a series score as a volume score."""
from datetime import date

import html
import re
import threading
import time
import requests

SHELVES = [
    ('Beneath the Surface','SCORE_DESC','Mystery'),
    ('The Last Mission','POPULARITY_DESC','Action'),
    ('Everyday Demons','SCORE_DESC','Supernatural'),
    ('Laugh to the Last Panel','SCORE_DESC','Comedy'),
    ('One-Way Adventures','POPULARITY_DESC','Adventure'),
    ('Shadows in the Hall','SCORE_DESC','Horror'),
    ('Trending now', 'TRENDING_DESC', None),
    ('Masterpieces', 'SCORE_DESC', None),
    ('Swords & Magic', 'POPULARITY_DESC', 'Fantasy'),
    ('Hearts Racing', 'POPULARITY_DESC', 'Romance'),
    ('Psychological Thrillers', 'POPULARITY_DESC', 'Psychological'),
    ('Everyday Japan', 'POPULARITY_DESC', 'Slice of Life'),
    ('Beyond Earth', 'POPULARITY_DESC', 'Sci-Fi'),
    ('On the Field', 'POPULARITY_DESC', 'Sports'),
]
GENRES = {'Mystery':7,'Action':1,'Supernatural':37,'Comedy':4,'Adventure':2,'Horror':14,'Fantasy':10, 'Romance':22, 'Psychological':40, 'Slice of Life':36, 'Sci-Fi':24, 'Sports':30}
QUERY = """
query ($search:String, $sort:[MediaSort], $genre:String) {
  Page(perPage:50) {
    media(type:MANGA, format:MANGA, countryOfOrigin:"JP", isAdult:false,
          search:$search, sort:$sort, genre:$genre) {
      id title {english romaji native} synonyms description genres
      coverImage {extraLarge large} startDate {year month day} status volumes chapters
      averageScore stats {scoreDistribution {amount}}
      staff(perPage:8) {edges {role node {name {full}}}}
    }
  }
}
"""
STATUS = {'FINISHED':'Completed','RELEASING':'Ongoing','HIATUS':'On hiatus',
          'NOT_YET_RELEASED':'Announced','CANCELLED':'Canceled',
          'Publishing':'Ongoing','Finished':'Completed','On Hiatus':'On hiatus'}
_lock = threading.Lock()
_cache = {}
_retry = {}


def document(x, mal=False):
    if mal:
        key = x['mal_id']
        titles = [x.get('title_english'), x.get('title'), x.get('title_japanese'), *(x.get('title_synonyms') or [])]
        names = [' '.join(reversed(a['name'].split(', '))) for a in x.get('authors', [])]
        start = x['published']['prop']['from']
        cover = x['images']['jpg'].get('large_image_url')
        genres = [g['name'] for g in x.get('genres', [])]
        provider, url = 'MyAnimeList', f'https://myanimelist.net/manga/{key}'
        score, count = (x.get('score') or 0)/2, x.get('scored_by')
        desc = x.get('synopsis')
    else:
        key = x['id']
        titles = [x['title'].get(k) for k in ('english','romaji','native')] + (x.get('synonyms') or [])
        names = [e['node']['name']['full'] for e in (x.get('staff') or {}).get('edges') or []
                 if re.search('story|art|original creator', e['role'], re.I) and 'assistant' not in e['role'].lower()]
        start = x.get('startDate') or {}
        cover = (x.get('coverImage') or {}).get('extraLarge') or (x.get('coverImage') or {}).get('large')
        genres = x.get('genres') or []
        provider, url = 'AniList', f'https://anilist.co/manga/{key}'
        score = (x.get('averageScore') or 0)/20
        count = sum(d['amount'] for d in (x.get('stats') or {}).get('scoreDistribution') or [])
        desc = x.get('description')
    year = start.get('year')
    try:
        published = date(year, start.get('month'), start.get('day')).isoformat()
    except (TypeError, ValueError):
        published = ''
    aliases = list(dict.fromkeys(t.strip() for t in titles if t and t.strip()))
    status = x.get('status')
    fields = {'Published':published, 'Original title':titles[2], 'Rōmaji':titles[1] if not mal else None,
              'Status':STATUS.get(status,status), 'Volumes':x.get('volumes'), 'Chapters':x.get('chapters')}
    return dict(id=f'{provider}:{key}', kind='manga', title=aliases[0], aliases=aliases[1:12],
                author=', '.join(dict.fromkeys(n for n in names if n)), authorNames=[n for n in names if n],
                year=year, cover=cover or '',
                description=html.unescape(re.sub('<[^>]+>', ' ', desc or ''))[:6000],
                subjects=genres, metadataSource=provider, seriesUrl=url,
                metadata={k:v for k,v in fields.items() if v and v!=aliases[0]},
                rating=dict(average=score,count=count,provider=provider,url=url,scope='Series') if score and count else None)


def lookup(q=None, sort='SEARCH_MATCH', genre=None):
    key = (q,sort,genre)
    with _lock:
        now = time.monotonic()
        if key in _cache and _cache[key][0]>now:
            return _cache[key][1]
    for provider in ('anilist','jikan'):
        if _retry.get(provider,0)>time.monotonic():
            continue
        try:
            if provider=='anilist':
                r=requests.post('https://graphql.anilist.co',timeout=8,
                                json=dict(query=QUERY,variables=dict(search=q,sort=[sort],genre=genre)))
                r.raise_for_status()
                raw=r.json()['data']['Page']['media']
            else:
                params=dict(type='manga',sfw='true',limit=25)
                if q:params['q']=q
                elif genre:params.update(genres=GENRES[genre],order_by='members',sort='desc')
                elif sort=='TRENDING_DESC':params['filter']='bypopularity'
                path='manga' if q or genre else 'top/manga'
                r=requests.get('https://api.jikan.moe/v4/'+path,params=params,timeout=8)
                r.raise_for_status()
                raw=r.json()['data']
            rows=[]
            for item in raw:
                try:rows.append(document(item,provider=='jikan'))
                except (ValueError,TypeError,KeyError,IndexError,AttributeError):continue
            if not rows and provider=='anilist':continue
            if raw and not rows:raise ValueError('Malformed manga results')
            with _lock:
                if len(_cache)>=200:_cache.pop(next(iter(_cache)))
                _cache[key]=(time.monotonic()+1800,rows)
            return rows
        except (requests.RequestException,ValueError,TypeError,KeyError,IndexError):
            _retry[provider]=time.monotonic()+60
    raise RuntimeError('Manga catalog unavailable')


def shelves():
    groups=[]
    for title,sort,genre in SHELVES:
        try:rows=lookup(sort=sort,genre=genre)
        except RuntimeError:rows=[]
        groups.append((title,rows))
        time.sleep(.5)
    return groups


def starter(q=''):
    """Offline selection for installations with no successful snapshot yet."""
    rows=[]
    for title,original,author,year in [
        ('One Piece','ワンピース','Eiichiro Oda',1997),
        ('Naruto','ナルト','Masashi Kishimoto',1999),
        ('Monster','モンスター','Naoki Urasawa',1994),
        ('Fullmetal Alchemist','鋼の錬金術師','Hiromu Arakawa',2001),
        ('Death Note','デスノート','Tsugumi Ohba, Takeshi Obata',2003),
        ('Slam Dunk','スラムダンク','Takehiko Inoue',1990),
        ('Dragon Ball','ドラゴンボール','Akira Toriyama',1984),
        ('Sailor Moon','美少女戦士セーラームーン','Naoko Takeuchi',1991)]:
        if q.casefold() in f'{title} {original} {author}'.casefold():
            rows.append(dict(id='manga:'+title,title=title,kind='manga',author=author,year=year,
                             aliases=[original],cover='',description='',metadata={'Original title':original},
                             metadataSource='Offline selection · Manga services unavailable'))
    return rows
