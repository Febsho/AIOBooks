"""Public catalog ratings. Each score is attributed to its own work or edition."""
from functools import lru_cache,wraps
from threading import BoundedSemaphore,Lock
from concurrent.futures import ThreadPoolExecutor
import re,time
import requests
from langdetect import detect,LangDetectException
import matching

_pool=ThreadPoolExecutor(4)
_slots=BoundedSemaphore(3)
_ol_lock=Lock()
_last=[0.0]
REGIONS={'de':'de','en':'com','fr':'fr','es':'es','it':'it','pt':'com','ja':'co.jp'}

def request_json(url,params=None):
    with _slots:
        r=requests.get(url,params=params,timeout=10,headers={'User-Agent':'AIOBooks/1.0'})
        r.raise_for_status()
        return r.json()

def ol_rating(key):
    if not re.fullmatch(r'/works/OL[0-9]+W',key):return None
    return _ol_cached(key,int(time.time()//21600))

def cached_lookup(size):
    """Cache valid responses, including empty ones, but never a failed request."""
    def decorate(load):
        cached=lru_cache(maxsize=size)(load)
        @wraps(load)
        def lookup(*args,**kwargs):
            try:return cached(*args,**kwargs)
            except requests.RequestException:return None
        lookup.cache_clear=cached.cache_clear
        return lookup
    return decorate

@cached_lookup(4000)
def _ol_cached(key,bucket):
    # Keep unauthenticated Open Library requests below its public rate limit.
    with _ol_lock:
        delay=0.4-(time.monotonic()-_last[0])
        if delay>0:time.sleep(delay)
        _last[0]=time.monotonic()
    s=request_json('https://openlibrary.org'+key+'/ratings.json').get('summary',{})
    return ol_score(s.get('average'),s.get('count'),key)

def ol_score(avg,count,key):
    try:avg,count=float(avg),int(count)
    except (ValueError,TypeError,OverflowError):return None
    if not 0<avg<=5 or count<1:return None
    return dict(provider='Open Library',average=round(float(avg),2),count=int(count),
                url='https://openlibrary.org'+key,scope='Work')

def audio_region(b):
    try:
        lang=detect((b.get('description') or '')[:1200])
    except LangDetectException:lang='en'
    return REGIONS.get(lang,'com')

def audible(b):
    return _audible_cached(b['title'],b.get('author',''),str(b.get('year') or ''),audio_region(b),int(time.time()//21600))

@cached_lookup(3000)
def _audible_cached(title,author,year,region,bucket,metadata=False):
    if not author:return {} if metadata else None
    target=matching.tokens(title)
    simple=matching.work_title(title)
    targets=[target,matching.tokens(simple)]
    names=[a for a in map(matching.tokens,matching.author_names(author)) if a]
    choices=[]
    for query in dict.fromkeys([title,simple]):
        data=request_json('https://api.audible.'+region+'/1.0/catalog/products',
            dict(title=query,author=author,num_results=8,response_groups='contributors,product_desc,rating,series,product_attrs'))
        for p in data.get('products') or []:
            if not isinstance(p,dict):continue
            authors=[matching.tokens(a.get('name')) for a in p.get('authors') or [] if isinstance(a,dict)]
            if not any(n[-1] in a and (len(n)==1 or n[0] in a) for n in names for a in authors):continue
            pt=matching.tokens(p.get('title'))
            if pt not in targets and pt+matching.tokens(p.get('subtitle')) not in targets:continue
            if metadata:
                if pt==target and year and str(p.get('release_date') or '')[:4]==year and any(n in authors for n in names) and re.fullmatch(r'[A-Z0-9]{10}',p.get('asin') or ''):
                    choices.append(p)
                continue
            s=(p.get('rating') or {}).get('overall_distribution') or {}
            avg=s.get('average_rating');count=s.get('num_ratings');asin=p.get('asin')
            if not avg or not count or not re.fullmatch(r'[A-Z0-9]{10}',asin or ''):continue
            release=str(p.get('release_date') or '')[:4]
            if pt!=target and len(pt)==1 and (not year or release!=year):continue
            score=2*int(pt==target)+int(bool(year and release==year))
            choices.append((score,dict(provider='Audible',average=round(float(avg),2),count=int(count),
                url='https://www.audible.'+region+'/pd/'+asin,scope='Audiobook edition',
                title=p.get('title'),narrators=', '.join(n.get('name','') for n in p.get('narrators') or []))))
        if metadata:break
        if choices and max(c[0] for c in choices)>=2:break
    if metadata:
        if len(choices)!=1:return {}
        product=choices[0]
        return dict(asin=product['asin'],publisher=product.get('publisher_name'),
                    narrators=[n['name'] for n in product.get('narrators') or [] if n.get('name')])
    return max(choices,key=lambda x:x[0])[1] if choices else None

def audio_metadata(book):
    return _audible_cached(book['title'],book.get('author',''),str(book.get('year') or ''),
                           audio_region(book),int(time.time()//21600),True) or {}

def lookup_many(books):
    def one(b):
        try:return b['id'],audible(b) if b['kind']=='audio' else ol_rating(b['id'])
        except (ValueError,TypeError,KeyError,AttributeError,OverflowError,requests.RequestException):return b['id'],None
    return dict(_pool.map(one,books))
