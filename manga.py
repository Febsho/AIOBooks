"""Series metadata for Japanese manga. Never treat a series score as a volume score."""
import html
import re
import threading
import time
import requests

SHELVES = [
    ('Unter der Oberfläche','SCORE_DESC','Mystery'),
    ('Die letzte Mission','POPULARITY_DESC','Action'),
    ('Dämonen im Alltag','SCORE_DESC','Supernatural'),
    ('Lachen bis zum letzten Panel','SCORE_DESC','Comedy'),
    ('Reise ohne Rückfahrkarte','POPULARITY_DESC','Adventure'),
    ('Schatten im Flur','SCORE_DESC','Horror'),
    ('Gerade im Gespräch', 'TRENDING_DESC', None),
    ('Meisterwerke', 'SCORE_DESC', None),
    ('Schwerter & Magie', 'POPULARITY_DESC', 'Fantasy'),
    ('Herzklopfen', 'POPULARITY_DESC', 'Romance'),
    ('Psychologische Abgründe', 'POPULARITY_DESC', 'Psychological'),
    ('Alltag in Japan', 'POPULARITY_DESC', 'Slice of Life'),
    ('Jenseits der Erde', 'POPULARITY_DESC', 'Sci-Fi'),
    ('Auf dem Spielfeld', 'POPULARITY_DESC', 'Sports'),
]
GENRES = {'Mystery':7,'Action':1,'Supernatural':37,'Comedy':4,'Adventure':2,'Horror':14,'Fantasy':10, 'Romance':22, 'Psychological':40, 'Slice of Life':36, 'Sci-Fi':24, 'Sports':30}
QUERY = """
query ($search:String, $sort:[MediaSort], $genre:String) {
  Page(perPage:50) {
    media(type:MANGA, format:MANGA, countryOfOrigin:"JP", isAdult:false,
          search:$search, sort:$sort, genre:$genre) {
      id title {english romaji native} synonyms description genres
      coverImage {extraLarge large} startDate {year} status volumes chapters
      averageScore stats {scoreDistribution {amount}}
      staff(perPage:8) {edges {role node {name {full}}}}
    }
  }
}
"""
STATUS = {'FINISHED':'Abgeschlossen','RELEASING':'Laufend','HIATUS':'Pausiert',
          'NOT_YET_RELEASED':'Angekündigt','CANCELLED':'Eingestellt',
          'Publishing':'Laufend','Finished':'Abgeschlossen','On Hiatus':'Pausiert'}
_lock = threading.Lock()
_cache = {}
_retry = {}


def document(x, mal=False):
    if mal:
        key = x['mal_id']
        titles = [x.get('title_english'), x.get('title'), x.get('title_japanese'), *(x.get('title_synonyms') or [])]
        names = [' '.join(reversed(a['name'].split(', '))) for a in x.get('authors', [])]
        year = x['published']['prop']['from'].get('year')
        cover = x['images']['jpg'].get('large_image_url')
        genres = [g['name'] for g in x.get('genres', [])]
        provider, url = 'MyAnimeList', f'https://myanimelist.net/manga/{key}'
        score, count = (x.get('score') or 0)/2, x.get('scored_by')
        desc = x.get('synopsis')
    else:
        key = x['id']
        titles = [x['title'].get(k) for k in ('english','romaji','native')] + (x.get('synonyms') or [])
        names = [e['node']['name']['full'] for e in x['staff']['edges']
                 if re.search('story|art|original creator', e['role'], re.I) and 'assistant' not in e['role'].lower()]
        year = x['startDate'].get('year')
        cover = x['coverImage'].get('extraLarge') or x['coverImage'].get('large')
        genres = x.get('genres') or []
        provider, url = 'AniList', f'https://anilist.co/manga/{key}'
        score = (x.get('averageScore') or 0)/20
        count = sum(d['amount'] for d in x['stats']['scoreDistribution'])
        desc = x.get('description')
    aliases = list(dict.fromkeys(t.strip() for t in titles if t and t.strip()))
    status = x.get('status')
    fields = {'Originaltitel':titles[2], 'Rōmaji':titles[1] if not mal else None,
              'Status':STATUS.get(status,status), 'Bände':x.get('volumes'), 'Kapitel':x.get('chapters')}
    return dict(id=f'{provider}:{key}', kind='manga', title=aliases[0], aliases=aliases[1:12],
                author=', '.join(dict.fromkeys(n for n in names if n)), year=year, cover=cover or '',
                description=html.unescape(re.sub('<[^>]+>', ' ', desc or ''))[:6000],
                subjects=genres, metadataSource=provider, seriesUrl=url,
                metadata={k:v for k,v in fields.items() if v and v!=aliases[0]},
                rating=dict(average=score,count=count,provider=provider,url=url,scope='Reihe') if score and count else None)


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
                rows=[document(x) for x in r.json()['data']['Page']['media']]
            else:
                params=dict(type='manga',sfw='true',limit=25)
                if q:params['q']=q
                elif genre:params.update(genres=GENRES[genre],order_by='members',sort='desc')
                elif sort=='TRENDING_DESC':params['filter']='bypopularity'
                path='manga' if q or genre else 'top/manga'
                r=requests.get('https://api.jikan.moe/v4/'+path,params=params,timeout=8)
                r.raise_for_status()
                rows=[document(x,True) for x in r.json()['data']]
            with _lock:
                if len(_cache)>=200:_cache.pop(next(iter(_cache)))
                _cache[key]=(time.monotonic()+1800,rows)
            return rows
        except (requests.RequestException,ValueError,TypeError,KeyError,IndexError):
            _retry[provider]=time.monotonic()+60
    raise RuntimeError('Manga-Katalog nicht erreichbar')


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
                             aliases=[original],cover='',description='',metadata={'Originaltitel':original},
                             metadataSource='Offline-Auswahl · Manga-Dienste derzeit nicht erreichbar'))
    return rows
