"""Native adapters for supported entries in Aidoku source lists."""
import json
import re
import time
import threading
import zipfile
from urllib.parse import urlsplit, quote
from uuid import UUID
import requests
import connections
import matching

INDEX='https://aidoku-community.github.io/sources/index.min.json'
API='https://api.mangadex.org'
SUPPORTED={'multi.mangadex':'MangaDex','multi.cubari':'Cubari'}
_cache={}
_lock=threading.Lock()


def cached(key,load,ttl=600):
    with _lock:
        item=_cache.get(key)
        if item and item[0]>time.monotonic():return item[1]
    value=load()
    with _lock:
        if len(_cache)>=128:_cache.pop(next(iter(_cache)))
        _cache[key]=(time.monotonic()+ttl,value)
    return value


def public_bytes(url,limit):
    u=urlsplit(url)
    if u.scheme!='https' or not u.hostname or u.username is not None or u.password is not None:
        raise ValueError()
    if url==INDEX:
        r=requests.get(INDEX,timeout=12,allow_redirects=False)
        r.raise_for_status()
        if len(r.content)>limit:raise ValueError()
        return r.content
    return connections.fetch(url,limit,depth=1)


def index(url):
    def load():
        data=json.loads(public_bytes(url,4<<20))
        return {s['id']:SUPPORTED[s['id']] for s in data['sources'] if s.get('id') in SUPPORTED}
    return cached(('index',url),load,3600)


def cubari(url):
    def load():
        data=json.loads(public_bytes(url,8<<20))
        if not data.get('title') or not isinstance(data.get('chapters'),dict):raise ValueError()
        return data
    return cached(('series',url),load)


def dex(path,**params):
    r=requests.get(API+path,params=params,headers={'User-Agent':'AIOBooks/1.0'},timeout=12)
    r.raise_for_status()
    return r.json()


def configure(d):
    url=d.get('index') or INDEX
    adapter=d['adapter']
    if adapter not in index(url):raise ValueError()
    entry=dict(adapter=adapter,index=url,name=SUPPORTED[adapter])
    if adapter=='multi.cubari':
        series=d['series'].strip()
        entry.update(series=series,name='Cubari · '+cubari(series)['title'][:100])
    else:dex('/manga',limit=1)
    return entry


def titles(book):
    return {tuple(matching.tokens(t)) for t in [book['title'],*book.get('aliases',[])] if t}


def dex_id(book):
    wanted=titles(book)
    for title in [book['title'],*book.get('aliases',[])][:3]:
        results=dex('/manga',title=title,limit=20)['data']
        hits=[]
        for row in results:
            a=row['attributes']
            if a.get('originalLanguage')!='ja':continue
            names=[v for field in [a['title'],*a.get('altTitles',[])] for v in field.values()]
            if not any(tuple(matching.tokens(n)) in wanted for n in names):continue
            links=a.get('links') or {}
            key=book['id']
            if key.startswith(('AniList:','MyAnimeList:')):
                external=links.get('al' if key.startswith('AniList:') else 'mal')
                if external:
                    if str(external)==key.split(':')[1]:return str(UUID(row['id']))
                    continue
            if book.get('year') and a.get('year') and int(book['year'])!=a['year']:continue
            hits.append(row)
        if len(hits)==1:return str(UUID(hits[0]['id']))
    return None


def feed(entry,book,lang,offset):
    if entry['adapter']=='multi.cubari':
        data=cubari(entry['series'])
        if tuple(matching.tokens(data['title'])) not in titles(book):return [],False
        rows=[]
        for number,chapter in data['chapters'].items():
            for group,pages in chapter.get('groups',{}).items():
                if isinstance(pages,list) and pages and all(isinstance(p,str) and p.startswith('https://') for p in pages):
                    rows.append((number,chapter.get('title',''),group,len(pages),('cubari',pages)))
        rows.sort(key=lambda r:float(r[0]) if re.fullmatch(r'\d+(?:\.\d+)?',r[0]) else float('inf'))
        return rows[offset:offset+100],len(rows)>offset+100
    series=cached(('id',book['id']),lambda:dex_id(book),86400)
    if not series:return [],False
    params={'translatedLanguage[]':lang,'limit':100,'offset':offset,'order[chapter]':'asc',
            'includeExternalUrl':0,'includeEmptyPages':0}
    data=cached((series,lang,offset),lambda:dex('/manga/'+series+'/feed',**params))
    rows=[]
    for row in data['data']:
        a=row['attributes']
        if a.get('externalUrl') or not a.get('pages') or a.get('translatedLanguage')!=lang:continue
        rows.append((a.get('chapter') or row['id'][:8],a.get('title') or '',lang,a['pages'],('dex',str(UUID(row['id'])))))
    return rows,offset+100<min(data['total'],10000)


def download(ref,folder,update):
    kind,value=ref
    if kind=='dex':
        info=dex('/at-home/server/'+value)
        chapter=info['chapter']
        pages=[info['baseUrl']+'/data/'+quote(chapter['hash'],safe='')+'/'+quote(f,safe='') for f in chapter['data']]
    else:pages=value
    if not 1<=len(pages)<=600:raise RuntimeError('Ungültige Seitenzahl')
    total=0
    with zipfile.ZipFile(folder/'chapter.cbz','x') as archive:
        for i,url in enumerate(pages,1):
            update(90*(i-1)/len(pages),f'Seite {i} von {len(pages)}')
            image=public_bytes(url,24<<20)
            total+=len(image)
            if total>1<<30:raise RuntimeError('Kapitel zu groß')
            if image.startswith(b'\xff\xd8\xff'):ext='jpg'
            elif image.startswith(b'\x89PNG\r\n\x1a\n'):ext='png'
            elif image.startswith(b'RIFF') and image[8:12]==b'WEBP':ext='webp'
            else:raise RuntimeError(f'Seite {i} ist kein unterstütztes Bild')
            archive.writestr(f'{i:04d}.{ext}',image)
    update(90,'Kapitel vollständig')
