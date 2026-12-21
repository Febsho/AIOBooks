"""Native adapters for supported entries in Aidoku source lists."""
import json
import re
import time
import threading
import zipfile
from urllib.parse import urlsplit, quote, parse_qs
from uuid import UUID
import requests
import connections
import matching
import aidoku_runtime as runtime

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
    return connections.fetch(url,limit,depth=1)


def repository(url):
    url=list_url(url)
    u=urlsplit(url)
    if not u.hostname or u.username or u.password:raise ValueError('Source lists must use a valid HTTPS URL.')
    def load():
        data=json.loads(public_bytes(url,4<<20))
        sources=data.get('sources') if isinstance(data,dict) else None
        if not isinstance(sources,list):raise ValueError('The URL is not an Aidoku source list.')
        rows={}
        for source in sources:
            if not isinstance(source,dict):continue
            key=source.get('id')
            if not isinstance(key,str) or not re.fullmatch(r'[A-Za-z0-9._-]{1,120}',key):continue
            package=source.get('downloadURL')
            if not isinstance(package,str):continue
            path=urlsplit(package)
            if path.scheme or path.netloc or path.query or path.fragment or not re.fullmatch(r'[A-Za-z0-9._/-]{1,240}',package):continue
            if any(part in ('','.','..') for part in package.split('/')):continue
            rows[key]=source
        return rows
    return cached(('index',url),load,3600)


def list_url(value):
    """Accept the forms people actually paste and return the address of the JSON list."""
    if not isinstance(value,str) or not value.strip():raise ValueError('Enter your own HTTPS Aidoku source list URL.')
    url=value.strip()
    if url.startswith('aidoku://'):url=(parse_qs(urlsplit(url).query).get('url') or [''])[0]
    url=url.split('#')[0]
    if not url.lower().startswith('https://'):
        if '://' in url:raise ValueError('Source lists must use a valid HTTPS URL.')
        url='https://'+url
    # A folder or site address: the list itself has a fixed file name.
    if not urlsplit(url).path.endswith('.json'):url=url.rstrip('/')+'/index.min.json'
    return url


def index(url):
    return {key:SUPPORTED.get(key) or (s['name']+' · '+key+(' · 18+' if s.get('contentRating')==2 else ''))
            for key,s in repository(url).items()}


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
    url=list_url(d.get('index'))
    adapter=d['adapter']
    if adapter not in index(url):raise ValueError('That source is not in this list. Load the list again.')
    entry=dict(adapter=adapter,index=url,name=index(url)[adapter])
    if adapter not in SUPPORTED:
        source=repository(url)[adapter]
        runtime.install(source,url)
        entry['languages']=source.get('languages') or []
        return entry
    if adapter=='multi.cubari':
        series=d['series'].strip()
        entry.update(series=series,name='Cubari · '+cubari(series)['title'][:100])
    else:dex('/manga',limit=1)
    return entry


def series_book(book):
    """Comic catalogs name a collected volume, sources name the series. Subtitles stay, they tell series apart."""
    name=' '.join(matching.VOLUME.sub(' ',matching.core(book['title'])).split()).strip(' ,:#–—-')
    if not name or name==book['title']:return book
    return dict(book,title=name,aliases=[book['title'],*(book.get('aliases') or [])])


def titles(book):
    return {tuple(matching.tokens(t)) for t in [book['title'],*book.get('aliases',[])] if t}


def dex_id(book):
    wanted=titles(book)
    for title in [book['title'],*book.get('aliases',[])][:3]:
        results=dex('/manga',title=title,limit=20)['data']
        hits=[]
        for row in results:
            a=row['attributes']
            if a.get('originalLanguage') not in ('ja','ko','zh','zh-hk'):continue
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


def known_numbers(book):
    """Every chapter number the series is known to have, also while it is still running."""
    found=set()
    total=(book.get('metadata') or {}).get('Chapters')
    if str(total or '').isdigit() and int(total)<=5000:
        found.update(str(i) for i in range(1,int(total)+1))
    try:
        series=cached(('id',book['id']),lambda:dex_id(book),86400)
        if series:
            volumes=cached(('aggregate',series),lambda:dex('/manga/'+series+'/aggregate'),3600).get('volumes') or {}
            for volume in (volumes.values() if isinstance(volumes,dict) else volumes):
                chapters=volume.get('chapters') or {}
                for row in (chapters.values() if isinstance(chapters,dict) else chapters):
                    n=number(row.get('chapter'))
                    if n is not None:found.add(n)
    except (requests.RequestException,ValueError,KeyError,TypeError,AttributeError):pass
    return sorted(found,key=float)


def number(value):
    raw=str(value)
    if not re.fullmatch(r'\d{1,6}(?:\.\d{1,3})?',raw):return None
    whole,_,fraction=raw.partition('.')
    return (str(int(whole))+'.'+fraction.rstrip('0')).rstrip('.')


def selection(value):
    if not isinstance(value,str) or len(value)>600:raise ValueError()
    if not value.strip():return ()
    result={}
    for part in value.replace('–','-').split(','):
        bounds=[number(v.strip()) for v in part.split('-')]
        if None in bounds:raise ValueError()
        if len(bounds)==1:result[bounds[0]]=None
        elif len(bounds)==2 and all(v.isdigit() for v in bounds):
            first,last=map(int,bounds)
            if not 0<=last-first<100:raise ValueError()
            result.update((str(i),None) for i in range(first,last+1))
        else:raise ValueError()
        if len(result)>100:raise ValueError()
    return tuple(result)


CHAPTER=re.compile(r'(?<![^\W_])(?:chapters?|chap|ch|kapitel|kap|c)[\s._#-]*(\d{1,6}(?:\.\d{1,3})?)(?!\d)',re.I)


def matching_rows(rows,book,selected):
    if not selected and book.get('kind')!='manga':return matching.select(rows,book)
    checked=[]
    for row in rows:
        title=row['title']
        hits=list(CHAPTER.finditer(title))
        if len(hits)!=1:continue
        hit=hits[0]
        if selected and number(hit[1]) not in selected:continue
        if re.match(r'\s*(?:[-–+&]|to\b)\s*\d',title[hit.end():],re.I):continue
        stripped=title[:hit.start()]+' '+title[hit.end():]
        result=matching.match(dict(row,title=stripped),book)
        if result:
            result['status']='edition'
            result['issues'].insert(0,'Chapter '+number(hit[1])+' according to the release title')
            checked.append(dict(row,match=result,chapterNumber=number(hit[1])))
    unique={(x['source'],x['title'],x['size']):x for x in checked}
    singles=sorted(unique.values(),key=lambda x:(float(x['chapterNumber']),-x['match']['score']))[:100]
    if selected:return singles
    # Keep volumes and bundles in the unrestricted search without duplicating single chapters.
    other=[x for x in rows if (x['source'],x['title'],x['size']) not in unique]
    return singles+matching.select(other,book)


def feed(entry,book,lang,offset,selected=()):
    if book.get('kind')=='comic':book=series_book(book)
    year=str(book.get('year') or '')[:4]
    def normalize(title):
        # "Saga (2012)" is the series the catalog dates 2012; other years stay different series.
        if year:title=str(title or '').replace('('+year+')','')
        return tuple(matching.tokens(title))
    if entry['adapter'] not in SUPPORTED:
        key=entry['adapter']
        queries=list(dict.fromkeys([book['title'],*book.get('aliases',[])]))[:3]
        def load():
            return runtime.resolve(key,queries,titles(book),normalize)
        chapters=cached(('wasm',key,book['id']),load)
        rows=[]
        for ch in chapters:
            if ch.get('locked') or ch.get('trashed'):continue
            n=number(ch.get('chapter_number'))
            if not n:
                match=CHAPTER.search(ch.get('title') or '')
                n=number(match[1]) if match else None
            if selected and n not in selected:continue
            languages=entry.get('languages') or []
            code=ch.get('language') or (languages[0] if len(languages)==1 else '')
            code=code.lower().split('-')[0]
            if code and lang and code!=lang:continue
            label=ch.get('title') or ''
            volume=number(ch.get('volume_number'))
            if volume:label='Vol. '+volume+' · '+label
            ref=('wasm',(int(ch['id']),code,volume))
            rows.append((n or 'Special',label,', '.join(ch.get('scanlators') or []),ch.get('pageCount') or 0,ref))
        rows.sort(key=lambda r:float(r[0]) if number(r[0]) else float('inf'))
        return rows[offset:offset+100],len(rows)>offset+100
    if entry['adapter']=='multi.cubari':
        data=cubari(entry['series'])
        if normalize(data['title']) not in titles(book):return [],False
        rows=[]
        for chapter_id,chapter in data['chapters'].items():
            if selected and number(chapter_id) not in selected:continue
            for group,pages in chapter.get('groups',{}).items():
                if isinstance(pages,list) and pages and all(isinstance(p,str) and p.startswith('https://') for p in pages):
                    rows.append((chapter_id,chapter.get('title',''),group,len(pages),('cubari',pages)))
        rows.sort(key=lambda r:float(r[0]) if re.fullmatch(r'\d+(?:\.\d+)?',r[0]) else float('inf'))
        return rows[offset:offset+100],len(rows)>offset+100
    lang=lang or 'en'
    series=cached(('id',book['id']),lambda:dex_id(book),86400)
    if not series:return [],False
    params={'translatedLanguage[]':lang,'limit':100,'offset':offset,'order[chapter]':'asc',
            'includes[]':'scanlation_group','includeExternalUrl':0,'includeEmptyPages':0}
    path='/manga/'+series+'/feed'
    if selected:
        path='/chapter'
        params.update({'manga':series,'chapter[]':list(selected)})
    data=cached((series,lang,offset,selected),lambda:dex(path,**params))
    rows=[]
    for row in data['data']:
        a=row['attributes']
        if selected and number(a.get('chapter')) not in selected:continue
        if a.get('externalUrl') or not a.get('pages') or a.get('translatedLanguage')!=lang:continue
        group=', '.join(r['attributes']['name'] for r in row.get('relationships',[])
                        if r.get('type')=='scanlation_group' and (r.get('attributes') or {}).get('name'))
        rows.append((a.get('chapter') or 'Special',a.get('title') or '',group,a['pages'],('dex',str(UUID(row['id'])))))
    return rows,offset+100<min(data['total'],10000)


def download(ref,folder,update):
    kind,value=ref
    if kind=='dex':
        info=dex('/at-home/server/'+value)
        chapter=info['chapter']
        pages=[info['baseUrl']+'/data/'+quote(chapter['hash'],safe='')+'/'+quote(f,safe='') for f in chapter['data']]
    elif kind=='wasm':pages=runtime.pages(value[0])
    else:pages=value
    if not 1<=len(pages)<=600:raise RuntimeError('Invalid page count')
    total=0
    with zipfile.ZipFile(folder/'chapter.cbz','x') as archive:
        for i,url in enumerate(pages,1):
            update(90*(i-1)/len(pages),f'Page {i} of {len(pages)}')
            image=runtime.call(url,image=True) if kind=='wasm' else public_bytes(url,24<<20)
            if len(image)>24<<20:raise RuntimeError('Page too large')
            total+=len(image)
            if total>1<<30:raise RuntimeError('Chapter too large')
            if image.startswith(b'\xff\xd8\xff'):ext='jpg'
            elif image.startswith(b'\x89PNG\r\n\x1a\n'):ext='png'
            elif image.startswith(b'RIFF') and image[8:12]==b'WEBP':ext='webp'
            else:raise RuntimeError(f'Page {i} is not a supported image')
            archive.writestr(f'{i:04d}.{ext}',image)
    update(90,'Chapter complete')


def invalidate(key,url=None):
    with _lock:
        if url:_cache.pop(('index',url+'index.min.json' if url.endswith('/') else url),None)
        for cache_key in list(_cache):
            if cache_key[:2]==('wasm',key):_cache.pop(cache_key,None)
