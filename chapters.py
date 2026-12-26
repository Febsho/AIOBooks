"""Manga and comic sources: pasted links, source lists, MangaDex and Cubari."""
import base64
import hashlib
import json
import re
import time
import threading
import zipfile
from functools import lru_cache
from urllib.parse import urlsplit, quote, parse_qs
from uuid import UUID
import requests
import connections
import matching
import aidoku_runtime as runtime
import opds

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
        if not isinstance(sources,list):raise ValueError('The URL is not a source list.')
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
    if not isinstance(value,str) or not value.strip():raise ValueError('Enter your own HTTPS source list URL.')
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


UUID_PATH=r'/([0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})(?:/|$)'


def mangadex_title(series):
    """One MangaDex series, for titles the automatic matching does not find."""
    attributes=dex('/manga/'+str(UUID(series)))['data']['attributes']
    names=[v for field in [attributes.get('title') or {},*(attributes.get('altTitles') or [])] for v in field.values() if v]
    if not names:raise ValueError('MangaDex has no title for this link.')
    main=attributes['title'].get('en') or names[0]
    return dict(adapter='multi.mangadex',series=str(UUID(series)),titles=names[:40],index='',name='MangaDex · '+main[:100])


def direct_pages(data):
    """Whether a series file lists image links that can be downloaded."""
    return any(isinstance(pages,list) and pages and all(isinstance(p,str) and p.startswith('https://') for p in pages)
               for chapter in data['chapters'].values() if isinstance(chapter,dict)
               for pages in (chapter.get('groups') or {}).values())


def series_entry(url,data):
    if not data.get('title') or not direct_pages(data):raise ValueError('This series file has no direct image links.')
    return dict(adapter='multi.cubari',series=url,index='',name='Cubari · '+str(data['title'])[:100])


def cubari_reader(path):
    """The series file behind a cubari.moe reader link."""
    found=re.match(r'/read/gist/([A-Za-z0-9_=-]+)',path)
    if not found:raise ValueError('This Cubari link is not supported. Paste the link of the series JSON.')
    try:target=base64.urlsafe_b64decode(found[1]+'='*(-len(found[1])%4)).decode()
    except (ValueError,UnicodeDecodeError):raise ValueError('This Cubari link is damaged.') from None
    host,_,rest=target.partition('/')
    if host in ('raw','gist'):return 'https://'+host+'.githubusercontent.com/'+rest
    if target.startswith('https://'):return target
    raise ValueError('This Cubari link is not supported. Paste the link of the series JSON.')


def package(url):
    """A single source package behind a link."""
    data=public_bytes(url,16<<20)
    info=runtime.manifest(data)
    return dict(key=info['id'],name=str(info.get('name') or info['id'])[:80],languages=info.get('languages') or [],
                url=url,data=data,sha=hashlib.sha256(data).hexdigest())


def package_entry(found):
    """Install a package and return its source entry."""
    if found['key'] in SUPPORTED:
        if found['key']!='multi.mangadex':raise ValueError('Paste the link of the series instead of this package.')
        return dict(adapter=found['key'],index='',name=SUPPORTED[found['key']])
    runtime.install_data(found['key'],found['data'])
    invalidate(found['key'])
    return dict(adapter=found['key'],index=found['url'],languages=found['languages'],
                name=found['name']+' · '+found['key'])


def reinstall(entry):
    """Load a connected extension again from where it came from."""
    key,url=entry['adapter'],entry['index']
    invalidate(key,url)
    if urlsplit(url).path.lower().endswith('.aix'):
        found=package(url)
        if found['key']!=key:raise ValueError('The link now holds a different source.')
        runtime.install_data(key,found['data'])
    else:runtime.install(repository(url)[key],url)


def link(value,username='',password=''):
    """Work out what a pasted link is: ('list', address), ('entry', source) or ('package', details)."""
    if not isinstance(value,str) or not value.strip() or len(value)>2000:raise ValueError('Paste a link to add.')
    url=value.strip()
    if url.lower().startswith('aidoku://'):return 'list',list_url(url)
    url=url.split('#')[0]
    if '://' not in url:url='https://'+url
    u=urlsplit(url)
    if re.search(r'(^|/)opds(/|\.|$)',u.path,re.I) and not u.path.lower().endswith(('.json','.aix')) and u.scheme.lower() in ('http','https'):
        return 'entry',opds.configure(url,username,password)
    if not url.lower().startswith('https://'):raise ValueError('Links must start with https://.')
    host=(u.hostname or '').removeprefix('www.')
    if host=='mangadex.org':
        found=re.match(r'/title'+UUID_PATH,u.path)
        if found:return 'entry',mangadex_title(found[1])
        if u.path.strip('/'):raise ValueError('Paste the link of a MangaDex title.')
        dex('/manga',limit=1)
        return 'entry',dict(adapter='multi.mangadex',index='',name='MangaDex')
    if host=='cubari.moe':
        found=re.match(r'/read/mangadex'+UUID_PATH,u.path)
        if found:return 'entry',mangadex_title(found[1])
        url=cubari_reader(u.path)
        return 'entry',series_entry(url,cubari(url))
    if host=='github.com':
        # The page of a file is not the file.
        url=re.sub(r'^https://(?:www\.)?github\.com/([^/]+/[^/]+)/(?:blob|raw)/',r'https://raw.githubusercontent.com/\1/',url,flags=re.I)
    path=urlsplit(url).path.lower()
    if path.endswith('.aix'):return 'package',package(url)
    if not path.endswith('.json'):return 'list',list_url(url)
    data=json.loads(public_bytes(url,8<<20))
    if isinstance(data,dict) and isinstance(data.get('chapters'),dict):return 'entry',series_entry(url,data)
    if isinstance(data,list) and any(isinstance(x,dict) and 'pkg' in x for x in data):
        raise ValueError('This is a Mihon (Tachiyomi) extension list, which is not supported yet.')
    return 'list',url


def series_book(book):
    """Comic catalogs name a collected volume, sources name the series. Subtitles stay, they tell series apart."""
    name=' '.join(matching.VOLUME.sub(' ',matching.core(book['title'])).split()).strip(' ,:#–—-')
    if not name or name==book['title']:return book
    return dict(book,title=name,aliases=[book['title'],*(book.get('aliases') or [])])


def titles(book):
    return {tuple(matching.tokens(t)) for t in [book['title'],*book.get('aliases',[])] if t}


def dex_id(book):
    wanted=titles(book)
    key=str(book.get('id') or '')
    for title in [book['title'],*book.get('aliases',[])][:5]:
        results=dex('/manga',title=title,limit=20)['data']
        if key.startswith(('AniList:','MyAnimeList:')):
            field='al' if key.startswith('AniList:') else 'mal'
            for row in results:
                if str((row['attributes'].get('links') or {}).get(field))==key.split(':')[1]:return str(UUID(row['id']))
        hits=[]
        for row in results:
            a=row['attributes']
            if a.get('originalLanguage') not in ('ja','ko','zh','zh-hk'):continue
            names=[v for field in [a['title'],*a.get('altTitles',[])] for v in field.values()]
            if not any(tuple(matching.tokens(n)) in wanted for n in names):continue
            links=a.get('links') or {}
            if key.startswith(('AniList:','MyAnimeList:')) and links.get('al' if key.startswith('AniList:') else 'mal'):
                continue
            if book.get('year') and a.get('year') and int(book['year'])!=a['year']:continue
            hits.append(row)
        if len(hits)==1:return str(UUID(hits[0]['id']))
    return None


UPDATES='https://api.mangaupdates.com/v1/series'


def latest_chapter(book):
    """The newest released chapter, also for series whose chapters no source may list."""
    wanted=titles(book)
    for title in [book['title'],*book.get('aliases',[])][:3]:
        r=requests.post(UPDATES+'/search',json=dict(search=title,perpage=10),headers={'User-Agent':'AIOBooks/1.0'},timeout=8)
        r.raise_for_status()
        for row in r.json().get('results') or []:
            record=row.get('record') or {}
            if 'novel' in str(record.get('type') or '').lower():continue
            if not any(tuple(matching.tokens(n)) in wanted for n in (record.get('title'),row.get('hit_title'))):continue
            detail=requests.get(UPDATES+'/'+str(int(record['series_id'])),headers={'User-Agent':'AIOBooks/1.0'},timeout=8)
            detail.raise_for_status()
            return int(detail.json().get('latest_chapter') or 0)
    return 0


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
    latest=0
    if str(book.get('id') or '').startswith(('AniList:','MyAnimeList:')):
        try:latest=cached(('latest',book['id']),lambda:latest_chapter(book),21600)
        except (requests.RequestException,ValueError,KeyError,TypeError,AttributeError):pass
    # Chapters are numbered through: up to the newest one, every number exists.
    newest=max([latest,*(int(float(n)) for n in found)],default=0)
    if newest<=5000:found.update(str(i) for i in range(1,newest+1))
    return sorted(found,key=float)


def volume_map(book):
    """{volume: chapter numbers} as MangaDex lists them. Empty when nothing is known."""
    def load():
        series=cached(('id',book['id']),lambda:dex_id(book),86400)
        if not series:return {}
        volumes=cached(('aggregate',series),lambda:dex('/manga/'+series+'/aggregate'),3600).get('volumes') or {}
        found={}
        for volume in (volumes.values() if isinstance(volumes,dict) else volumes):
            n=number(volume.get('volume'))
            if n is None:continue
            chapters=volume.get('chapters') or {}
            rows=chapters.values() if isinstance(chapters,dict) else chapters
            found[n]={c for c in (number(row.get('chapter')) for row in rows) if c is not None}
        return found
    try:return load()
    except (requests.RequestException,ValueError,KeyError,TypeError,AttributeError):return {}


def holds(volume,selected,mapping):
    """Whether a volume can contain one of the selected chapters."""
    if mapping.get(volume):return bool(mapping[volume]&set(selected))
    known=set().union(*mapping.values()) if mapping else set()
    # A chapter listed in another volume is not in this one. A volume holds at least one chapter.
    return any(c not in known and float(volume)<=max(float(c),1) for c in selected)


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


def volume_lookup(book):
    """Share one lazy lookup across the rows and search terms of a request."""
    return lru_cache(maxsize=1)(lambda:volume_map(book))


def matching_rows(rows,book,selected,lookup=None):
    if not selected and book.get('kind')!='manga':return matching.select(rows,book)
    checked=[];volumes=[]
    lookup=lookup or volume_lookup(book)
    for row in rows:
        title=row['title']
        hits=list(CHAPTER.finditer(title))
        if selected and not hits:
            found=list(matching.VOLUME.finditer(title))
            if len(found)!=1 or re.match(r'\s*(?:[-–+&]|to\b)\s*v?\d',title[found[0].end():],re.I):continue
            volume=str(int(found[0][1]))
            if not holds(volume,selected,lookup()):continue
            result=matching.match(dict(row,title=title[:found[0].start()]+' '+title[found[0].end():]),book)
            if result:
                result['status']='edition'
                certain=bool(lookup().get(volume))
                result['issues'].insert(0,'Volume '+volume+(' holds the chapter' if certain else ' · may hold the chapter'))
                volumes.append(dict(row,match=result,chapterVolume=volume))
            continue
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
    if selected:
        # Volumes nobody can vouch for are offered only when no single chapter turned up.
        if singles:volumes=[x for x in volumes if lookup().get(x['chapterVolume'])]
        return singles+sorted(volumes,key=lambda x:(float(x['chapterVolume']),-x['match']['score']))[:50]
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
    if entry['adapter']=='opds':return opds_feed(entry,book,lang,offset,selected,normalize)
    if entry['adapter'] not in SUPPORTED:
        key=entry['adapter']
        queries=list(dict.fromkeys([book['title'],*book.get('aliases',[])]))[:3]
        def load():
            return runtime.resolve(key,queries,titles(book),normalize)
        chapters=cached(('wasm',key,book['id']),load)
        lookup=volume_lookup(book)
        rows=[]
        for ch in chapters:
            if ch.get('locked') or ch.get('trashed'):continue
            n=number(ch.get('chapter_number'))
            if not n:
                match=CHAPTER.search(ch.get('title') or '')
                n=number(match[1]) if match else None
            volume=number(ch.get('volume_number'))
            if volume=='0':volume=None
            if selected and n not in selected and not (n is None and volume and holds(volume,selected,lookup())):continue
            languages=entry.get('languages') or []
            code=ch.get('language') or (languages[0] if len(languages)==1 else '')
            code=code.lower().split('-')[0]
            if code and lang and code!=lang:continue
            label=ch.get('title') or ''
            if volume:label=' · '.join(filter(None,['Vol. '+volume,label]))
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
    if entry.get('series'):
        # Added from a title link: only for that series.
        if not {tuple(matching.tokens(t)) for t in entry.get('titles') or []}&titles(book):return [],False
        series=entry['series']
    else:series=cached(('id',book['id']),lambda:dex_id(book),86400)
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


def opds_feed(entry,book,lang,offset,selected,normalize):
    queries=list(dict.fromkeys([book['title'],*book.get('aliases',[])]))[:3]
    found=cached(('opds',entry.get('id'),book.get('id')),lambda:opds.books(entry,queries,titles(book),normalize))
    lookup=volume_lookup(book)
    rows=[]
    for title,address,kind in found:
        chapter,volume=opds.numbers(title,CHAPTER)
        n=number(chapter) if chapter else None
        held=number(volume) if volume else None
        if selected and n not in selected and not (n is None and held and holds(held,selected,lookup())):continue
        label='Vol. '+volume+' · '+title if volume and not n else title
        rows.append((n or 'Special',label,'',0,('opds',(entry.get('id'),address,kind))))
    rows.sort(key=lambda r:float(r[0]) if number(r[0]) else float('inf'))
    return rows[offset:offset+100],len(rows)>offset+100


def download(ref,folder,update):
    kind,value=ref
    if kind=='opds':
        ident,address,extension=value
        entry=next((e for e in connections.read().get('aidoku',[]) if e.get('id')==ident),None)
        if not entry:raise RuntimeError('This source was disconnected.')
        opds.download(entry,address,extension,folder,update)
        update(90,'Download complete')
        return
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
