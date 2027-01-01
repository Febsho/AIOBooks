"""Public catalog metadata. Download sources are resolved separately by AIOBooks."""
import functools
import json, copy
from typing import Any
from pathlib import Path
import languages
import difflib
import matching
import manga
import random
import storecharts
import time, threading, re, html
from concurrent.futures import Future, ThreadPoolExecutor
import requests
import dnb
import ratings

_cache={}
_fetching: dict[tuple, Future[Any]]={}
_lock=threading.Lock()
_apple_lock=threading.BoundedSemaphore(3)
_regions_pool=ThreadPoolExecutor(4)
# Details wait on the network only, and hovering a shelf asks for many at once.
_detail_pool=ThreadPoolExecutor(16)
_parts_pool=ThreadPoolExecutor(24)
_detail_futures={}
_pool=ThreadPoolExecutor(6)
_fields='key,title,author_name,cover_i,cover_edition_key,isbn,first_publish_year,subject,language,ratings_average,ratings_count,edition_count,number_of_pages_median'

def get(url,params=None):
    key=(url,tuple(sorted((params or {}).items())))
    with _lock:
        item=_cache.get(key)
        if item and item[0]>time.monotonic():return item[1]
        future=_fetching.get(key)
        if future is None:
            future=_fetching[key]=Future()
            fetch=True
        else:fetch=False
    if not fetch:return future.result()
    try:
        data=_fetch(url,params)
        with _lock:
            if len(_cache)>=1000:_cache.pop(next(iter(_cache)))
            _cache[key]=(time.monotonic()+1800,data)
        future.set_result(data)
        return data
    except BaseException as error:
        future.set_exception(error)
        raise
    finally:
        with _lock:_fetching.pop(key,None)


def _fetch(url,params):
    if url.startswith('https://itunes.apple.com/'):
        with _apple_lock:
            for attempt in range(3):
                r=requests.get(url,params=params,timeout=12,headers={'User-Agent':'AIOBooks/1.0'})
                if r.status_code!=429:break
                time.sleep(1+attempt*2)
            time.sleep(.25)
    else:
        r=requests.get(url,params=params,timeout=5 if 'googleapis.com/' in url else 12,headers={'User-Agent':'AIOBooks/1.0 (personal catalog)'})
    r.raise_for_status()
    return r.json()

def ol_doc(d,kind):
    key=d.get('key') or ''
    if re.fullmatch(r'OL[0-9]+W',key):key='/works/'+key
    cover=d.get('cover_i') or d.get('cover_id')
    art=f'https://covers.openlibrary.org/b/id/{cover}-L.jpg' if str(cover).isdigit() and int(cover)>0 else ''
    if not art and re.fullmatch(r'OL[0-9]+M',d.get('cover_edition_key') or ''):
        art='https://covers.openlibrary.org/b/olid/'+d['cover_edition_key']+'-L.jpg?default=false'
    return dict(id=key,kind=kind,coverEdition=d.get('cover_edition_key'),coverIsbns=(d.get('isbn') or [])[:2],title=d.get('title',''),author=', '.join((d.get('author_name') or [])[:3]),
                authorNames=(d.get('author_name') or [])[:3], language=d['language'][0] if len(d.get('language') or [])==1 else '',
                cover=art,
                year=d.get('first_publish_year'),description='',subjects=(d.get('subject') or [])[:8],
                rating=ratings.ol_score(d.get('ratings_average'),d.get('ratings_count'),key) if key else None,
                popularity=d.get('edition_count') or 0,pages=d.get('number_of_pages_median') or 0)

def audio_doc(d):
    return dict(id='apple:'+str(d.get('collectionId','')),kind='audio',title=d.get('collectionName',''),
                author=d.get('artistName') or '',cover=(d.get('artworkUrl100') or '').replace('100x100','800x800'),
                year=(d.get('releaseDate') or '')[:4],description=html.unescape(re.sub('<[^>]+>',' ',d.get('description') or ''))[:6000],
                subjects=[d['primaryGenreName']] if d.get('primaryGenreName') else [],
                metadata={k:v for k,v in {
                    'Published':(d.get('releaseDate') or '')[:10],
                    'Duration':str(round(d['trackTimeMillis']/60000))+' min' if d.get('trackTimeMillis') else '',
                    'Publisher':d.get('copyright') or '',
                }.items() if v})

REGIONS=('US','DE','FR','ES','JP','GB')
def interleave(groups):
    from itertools import zip_longest
    return [x for row in zip_longest(*groups) for x in row if x is not None]

def apple(q,lang=None,country=None,stores=None):
    def region(region):
        try:
            d=get('https://itunes.apple.com/search',dict(term=q,media='audiobook',country=region,limit=60))
            return [dict(audio_doc(x), market=region) for x in d.get('results',[]) if x.get('collectionName') and x.get('collectionId')]
        except requests.RequestException:return []
    if country:return unique(region(country))
    return unique(interleave(list(_regions_pool.map(region,stores or REGIONS))))

def unique(rows):
    seen=set();out=[]
    for x in sorted(rows,key=lambda x:not x.get('cover')):
        k=((x.get('title') or '').casefold(),''.join(matching.tokens(x.get('author') or '')))
        if k not in seen and x['title'] and x.get('id'):
            seen.add(k);out.append(x)
    return out

def excluded_comic(title,author):
    return ('maus' in matching.tokens(title) and 'spiegelman' in matching.tokens(author)) or 'mausklick' in matching.tokens(title)


def comic_subject(d):
    if excluded_comic(d.get('title'), ' '.join((d.get('author_name') or []))):return False
    subjects=[str(x).lower().strip() for x in (d.get('subject') or [])]
    if any(re.search(r'criticism|history and criticism|study and teaching|bibliograph|reference works|coloring books|how to draw|juvenile prose|novelizations|\bmanga\b',x) for x in subjects):return False
    if re.search(r'\b(companion|encyclopedia|guidebook|coloring book|art of|how to draw|novelization)\b',d.get('title',''),re.I):return False
    return any(re.match(r'^(?:superhero |adult |juvenile )?(?:comic books(?:, strips, etc[.]?)?|comics(?: & graphic novels)?|graphic novels?|comic strips|bandes dessinées)(?:$|[ ,:/-])',x) for x in subjects)

def comic_search(q):
    params=dict(q=q,limit=60,lang='en',fields=_fields)
    docs=get('https://openlibrary.org/search.json',params).get('docs',[])
    return unique([ol_doc(d,'comic') for d in docs if comic_subject(d) and comic_subject(dict(d,subject=d['subject'][:6]))])

_COMIC_SEEDS={
    'Between the Panels · True Stories':[('They Called Us Enemy','George Takei'),('Persepolis','Marjane Satrapi'),('March','John Lewis'),('Fun Home','Alison Bechdel')],
    'North American Indies':[('Blankets','Craig Thompson'),('Ghost World','Daniel Clowes'),('Essex County','Jeff Lemire'),('This One Summer','Mariko Tamaki'),('Black Hole','Charles Burns')],
    'British Invasion':[('Judge Dredd','John Wagner'),('From Hell','Alan Moore'),('The Invisibles','Grant Morrison'),('When the Wind Blows','Raymond Briggs'),('The Ballad of Halo Jones','Alan Moore')],
    'Around the World in Panels':[('The Arrival','Shaun Tan'),('The Eternaut','Héctor Germán Oesterheld'),('Daytripper','Fábio Moon'),('Palestine','Joe Sacco'),('The Arab of the Future','Riad Sattouf')],
    'Europe in Color':[('Asterix','René Goscinny'),('Tintin','Hergé'),('Blacksad','Juan Díaz Canales'),('Valerian','Pierre Christin')],
    'Under Alien Skies':[('Saga','Brian K Vaughan'),('Descender','Jeff Lemire'),('Paper Girls','Brian K Vaughan'),('The Incal','Alejandro Jodorowsky')],
    'After Midnight':[('Hellboy','Mike Mignola'),('Harrow County','Cullen Bunn'),('Locke & Key','Joe Hill'),('The Walking Dead','Robert Kirkman')],
    'Crime in the Rain':[('Sin City','Frank Miller'),('Criminal','Ed Brubaker'),('Gotham Central','Greg Rucka'),('100 Bullets','Brian Azzarello')],
    'When Animals Talk':[('Calvin and Hobbes','Bill Watterson'),('Garfield','Jim Davis'),('Bone','Jeff Smith'),('Peanuts','Charles Schulz')],
    'Cities After the End':[('Y the Last Man','Brian K Vaughan'),('Sweet Tooth','Jeff Lemire'),('East of West','Jonathan Hickman')],
    'Magic Between the Lines':[('Fables','Bill Willingham'),('Monstress','Marjorie Liu'),('The Books of Magic','Neil Gaiman')],
    'Rebellion in Color':[('V for Vendetta','Alan Moore'),('Transmetropolitan','Warren Ellis'),('The Invisibles','Grant Morrison')],
}

_PUBLISHERS={
    'Marvel':'Marvel','DC':'DC Comics','Image Comics':'Image Comics',
    'Dark Horse':'Dark Horse Comics','IDW':'IDW Publishing','BOOM! Studios':'BOOM! Studios',
    'Fantagraphics':'Fantagraphics Books','Dynamite':'Dynamite Entertainment','Archie':'Archie Comics'
}
_COMIC_THEMES={
    'Clues in the Shadows':'detective','Yesterday’s Future':'science fiction',
    'Magic & Myths':'fantasy','Behind the Mask':'superheroes','Lives in Panels':'biography',
    'Strange Encounters':'horror','For Laughs':'humor','Rebellion & Resistance':'revolution',
    'On the High Seas':'adventure','First Love':'romance'
}

def comic_records(docs,publisher=None):
    rows=[]
    for d in docs:
        if not (d.get('cover_i') and d.get('author_name') and d.get('title') and comic_subject(d)):continue
        if not re.fullmatch(r'/works/OL\d+W',d.get('key') or ''):continue
        if publisher:
            imprint={'Marvel':'Marvel','Archie Comics':'Archie Comic'}.get(publisher,publisher)
            if not any(re.match(re.escape(imprint)+r'(?=s?\b)',p,re.I) for p in d.get('publisher') or []):continue
        # A prose work can have a single graphic adaptation among hundreds of editions.
        if not comic_subject(dict(d,subject=d['subject'][:6 if publisher else 3])):continue
        if not publisher and any(re.search(r'audiobooks?|large (type|print)|prose fiction',str(t),re.I) for t in d['subject']):continue
        if re.search(r'\b(novella|the laughing corpse|bloom into you|anita blake|the man with the golden gun)\b',d['title']+' '+(d.get('subtitle') or ''),re.I):continue
        if re.search(r'[ぁ-ヿ]|\b(?:manga|dork diaries|death note|naruto|one piece)\b',d['title'],re.I):continue
        b=ol_doc(d,'comic')
        b['title']=' '.join(b['title'].split())
        sub=' '.join((d.get('subtitle') or '').split())
        if sub and sub.casefold() not in b['title'].casefold():
            b['title']+=' — '+sub
        rows.append(b)
    return comic_unique(rows)

def comic_unique(rows):
    seen=set();titles=set();result=[]
    for b in rows:
        key=tuple(matching.tokens(b['title']))
        if not key or b['id'] in seen or key in titles:continue
        seen.add(b['id']);titles.add(key);result.append(b)
    return result

def comic_page(name,page=1):
    publisher=_PUBLISHERS.get(name)
    params=dict(limit=100,fields=_fields+',subtitle')
    if publisher:params.update(publisher=publisher,page=page,fields=_fields+',publisher,subtitle')
    else:params.update(q='(subject:"graphic novels" OR subject:"comic books, strips, etc.") AND subject:"'+_COMIC_THEMES[name]+'"',lang='en')
    docs=get('https://openlibrary.org/search.json',params).get('docs',[])
    return comic_records(docs,publisher)

def comic_base():
    groups=json.loads(Path(__file__).with_name('comic-shelves.json').read_text())
    return [(name,rows) for name,rows in groups.items()]

_COMIC_TOPICS={
    'Between the Panels · True Stories':r'biograph|memoir|autobiograph',
    'Under Alien Skies':r'space opera|outer space|space travel|alien|extraterrestrial|star wars|star trek',
    'After Midnight':r'horror|ghost|vampire|zombie|haunted',
    'Crime in the Rain':r'noir|detective|crime|murder|criminal',
    'When Animals Talk':r'talking animals|anthropomorph|animal fiction|donald duck|garfield|snoopy|peanuts',
    'Cities After the End':r'apocalyp|dystopi|survival|end of the world|walking dead',
    'Magic Between the Lines':r'witchcraft|magic|wizard|sorcer|fairy tales',
    'Rebellion in Color':r'revolution|resistance|rebellion|protest|civil rights'
}

def comic_mix(groups,lang,rank=True):
    collections=dict(groups)
    pool=comic_unique(interleave([rows for _,rows in groups]))
    for name,pattern in _COMIC_TOPICS.items():
        matches=[b for b in pool if re.search(pattern,' '.join([b['title'],*b.get('subjects',[])]),re.I)]
        collections[name]=comic_unique(collections.get(name,[])+matches)[:80]
    groups=list(collections.items())
    picks=pool[:150]
    top=[('Stories in Pictures',picks)]
    if rank:
        month,annual=charts('comic-v4',lang,picks)
        top.extend([('Top 10 · This Month',month),('Top 10 · This Year',annual)])
    return top+groups

def comic_shelves(lang):
    groups=[]
    for name,backup in comic_base():
        fresh=[]
        for page in range(1,4 if name in ('Marvel','DC') else 2):
            try:fresh.extend(comic_page(name,page))
            except (requests.RequestException,ValueError,TypeError,KeyError):pass
            time.sleep(1)
        groups.append((name,comic_unique(fresh+backup)))
    def lookup(pair):
        title,author=pair
        try:
            docs=get('https://openlibrary.org/search.json',dict(title=title,author=author,lang='en',limit=12,fields=_fields)).get('docs',[])
            surname=author.casefold().split()[-1]
            for d in docs:
                title_words=set(matching.tokens(title))
                if (d.get('cover_i') and comic_subject(d)
                    and title_words.issubset(matching.tokens(d.get('title')))
                    and any(surname in a.casefold() for a in (d.get('author_name') or []))):
                    return ol_doc(d,'comic')
        except Exception:pass
        return None
    for name,seeds in _COMIC_SEEDS.items():
        rows=unique([x for x in _pool.map(lookup,seeds) if x])
        groups.append((name,rows))
    return comic_mix(groups,lang)

def olsearch(q,kind,sort=None,year=None):
    params=dict(q=q or '*:*',limit=75,fields=_fields)
    if kind=='comic':return comic_search(q)
    if sort:params['sort']=sort
    if year:params['first_publish_year']=str(year)
    docs=get('https://openlibrary.org/search.json',params).get('docs',[])
    return unique([ol_doc(x,kind) for x in docs if kind!='ebook' or not comic_subject(x)])

def known_titles(kind):
    """Titles and authors this server has already seen, for correcting typos."""
    with _lock:
        groups=[g for _,cached in _daily.values() for g in cached]
    books=[b for _,rows in groups for b in rows]
    if kind in storecharts.FEEDS:
        books+=[b for rows in storecharts.cached(_directory/f'apple-charts-{kind}.json') for b in rows]
    names=[name for name,_ in _CLASSICS]+[writer for _,writer in _CLASSICS]
    names+=[matching.work_title(b.get('title') or '') for b in books]+[b.get('author') or '' for b in books]
    return [n for n in dict.fromkeys(names) if n]

def suggest(q,kind):
    """The known title or author that a mistyped query most likely means, or nothing."""
    typed=matching.words(q)
    wanted=' '.join(typed)
    if len(wanted)<4:return None
    best,name=0,None
    matcher=difflib.SequenceMatcher(None,b=wanted,autojunk=False)
    for candidate in known_titles(kind):
        words=matching.words(candidate)
        # A long title also counts by its first words: "Hary Poter" means "Harry Potter and …".
        for size in dict.fromkeys((len(words),len(typed))):
            text=' '.join(words[:size])
            # A name that only contains the query is found by the catalogs themselves.
            if not text or wanted in text:continue
            matcher.set_seq1(text)
            if matcher.real_quick_ratio()<=best or matcher.quick_ratio()<=best:continue
            score=matcher.ratio()
            if score>best:
                # The shown words, as written rather than as compared.
                best,name=score,candidate if size==len(words) else ' '.join(candidate.split()[:size])
    return name if best>=.78 else None

def answers(rows,q):
    """Whether the results contain what was typed, as the start of a title or in an author's name."""
    typed=matching.words(q)
    return any(matching.words(b.get('title'))[:len(typed)]==typed
               or set(typed)<=set(matching.words(b.get('author'))) for b in rows)

def search(q,kind,lang):
    import metadata_prefs
    source=metadata_prefs.value(kind,'catalogSource')
    try:
        if source=='remote':return _search(q,kind,lang)
        rows=[] if source=='charts' else _search(q,kind,lang)
    except (requests.RequestException,RuntimeError,ValueError):
        if source=='remote':raise
        rows=None
    if rows and kind!='comic':return rows
    query=matching.words(q)
    words=set(query)
    with _lock:
        groups=[] if source=='charts' else _daily.get(kind,(-1,[]))[1]
    hits={}
    if kind in storecharts.FEEDS:
        path=_directory/f'apple-charts-{kind}.json'
        for books in storecharts.cached(path):
            for book in books:
                if words and words.issubset(matching.words(book['title']+' '+book['author'])):
                    hits[book['id']]=book
    for _,books in groups:
        for b in books:
            fields=[b['title'],b.get('author') or '',*(b.get('aliases') or [])]
            if words and words.issubset(matching.words(' '.join(fields))):hits[b['id']]=b
    if kind=='comic' and (hits or rows):return comic_unique(copy.deepcopy(list(hits.values()))+(rows or []))[:100]
    if hits:return copy.deepcopy(sorted(hits.values(),key=lambda b:matching.words(matching.work_title(b['title']))!=query)[:100])
    if rows is None:raise RuntimeError('Catalog unavailable')
    if kind=='manga':
        # An empty provider list disables remote lookups, not the built-in starter catalog.
        if metadata_prefs.custom('manga','providers')==():return manga.starter(q)
    return []


def _search(q,kind,lang):
    import metadata_prefs
    if kind=='manga':
        try:return manga.lookup(q)
        except RuntimeError:
            cached=_daily.get('manga',(-1,[]))[1]
            hits={b['id']:b for _,books in cached for b in books
                  if q.casefold() in ' '.join([b['title'],b['author'],*b.get('aliases',[])]).casefold()}
            if hits:return list(hits.values())
            rows=manga.starter(q)
            if rows:return rows
            raise
    if kind=='audio':
        order=metadata_prefs.custom('audio','stores')
        if order is None:rows=apple(q,lang)
        else:
            stores=[x for x in order if x in REGIONS]
            if not stores:return []
            rows=apple(q,lang,stores=stores)
    else:rows=olsearch(q,kind)
    # "A Game of Thrones" is what "game of thrones" asks for; among equal titles the much
    # published original stands before the companion books that borrow its name.
    def core(tokens):return tokens[1:] if len(tokens)>1 and tokens[0] in ('the','a','an','der','die','das') else tokens
    words=core(matching.words(q))
    def exact(title):return core(matching.words(matching.work_title(title)))==words
    def score(book):
        title=core(matching.words(book['title']))
        combined=set(title+matching.words(book['author']))
        return (title==words,exact(book['title']),len(combined.intersection(words)),title[:len(words)]==words,
                len(set(title).intersection(words)),book.get('popularity',0))
    rows=sorted(rows,key=score,reverse=True)
    if metadata_prefs.value(kind,'catalogSource')=='remote':return rows
    # A search for a famous title starts with that book, whatever the source calls it.
    for name,writer in _CLASSICS:
        if core(matching.words(name))!=words:continue
        surname=set(matching.words(matching.surname(writer)))
        known=next((b for b in classics(kind) if exact(b['title'])
                    and surname&set(matching.words(b.get('author')))),None)
        if known:return [known]+[b for b in rows if b['id']!=known['id']]
    return rows

def audio_from_books(rows,lang):
    def match(b):
        try:
            candidates=apple(b['title']+' '+b['author'],lang)
            title=b['title'].casefold().split(':')[0].strip()
            return next((x for x in candidates if x['title'].casefold().split(':')[0].strip()==title and b['author'].casefold().split()[-1:] and b['author'].casefold().split()[-1] in x['author'].casefold()),None)
        except Exception:return None
    return unique([x for x in _pool.map(match,rows[:10]) if x])

def charts(kind,lang,rows):
    # Rank by the daily catalog snapshots observed on this installation.
    from pathlib import Path
    import json, datetime
    if not rows:return [],[]
    now=datetime.datetime.now(datetime.timezone.utc)
    path=Path('/settings/catalog-charts.json')
    with _lock:
        try:history=json.loads(path.read_text())
        except (OSError,ValueError):history={}
        key=kind+'-'+lang
        days=history.setdefault(key,{})
        today=now.date().isoformat()
        days[today]=rows[:30]
        year=str(now.year)
        history[key]={d:v for d,v in days.items() if d.startswith(year)}
        tmp=path.with_suffix('.tmp')
        try:tmp.write_text(json.dumps(history));tmp.replace(path)
        except OSError:pass
        days=history[key]
    def ranking(prefix):
        scores={};items={}
        for d,entries in days.items():
            if not d.startswith(prefix):continue
            for i,b in enumerate(entries):
                k=b['id'];scores[k]=scores.get(k,0)+30-i;items[k]=b
        return [items[k] for k in sorted(scores,key=scores.get,reverse=True)[:10]]
    return ranking(now.strftime('%Y-%m')),ranking(year)

_directory=Path('/settings')
_daily={}
_refresh=ThreadPoolExecutor(4)
_pending={}
_themes=[
    ('Time Loops & Second Chances','Zeitreise','time travel'),
    ('Just One More Night','Psychothriller','psychological thrillers'),
    ('Nordic Noir','Nordic Noir','noir fiction'),
    ('The Ocean Below','Tiefsee','oceans'),
    ('Secrets of Old Houses','Familiengeheimnis','family secrets'),
    ('In the Footsteps of Gods','Mythologie','mythology'),
    ('Tomorrow’s World','Künstliche Intelligenz','artificial intelligence'),
    ('Ghosts After Sunset','Geistergeschichten','ghost stories'),
    ('The Last Spaceship','Science Fiction','space opera'),
    ('Rainy Sunday Mysteries','Cosy Crime','cozy mysteries'),
    ('Dragons & Ancient Magic','Drachen Fantasy','dragons'),
    ('Letters from the Past','Historische Romane','historical fiction'),
    ('Love on the Road','Liebesroman','romance'),
    ('Lives That Changed History','Biografie','biography'),
    ('Into the Unknown','Expedition Abenteuer','exploration'),
    ('What Drives Us','Psychologie','psychology')]

def _build(kind,lang,path,old):
    groups=_shelves(kind,lang)
    if kind not in ('comic','manga'):
        def theme(entry):
            title,term,subject=entry
            try:
                if kind=='audio':
                    rows=unique(interleave([apple(subject,country='US'),apple(term,country='DE')]))
                else:rows=olsearch('subject:"'+subject+'"',kind)
                return title,rows[:48]
            except Exception:return title,[]
        groups.extend(_pool.map(theme,_themes))
    if not any(rows for _,rows in groups):raise RuntimeError('Empty catalog')
    previous=dict(old)
    groups=[(title,rows or previous.get(title,[])) for title,rows in groups]
    item=(int(time.time()//86400),groups)
    try:
        tmp=path.with_suffix('.tmp')
        tmp.write_text(json.dumps(item))
        tmp.replace(path)
    except OSError:pass
    with _lock:_daily[kind]=item
    return groups

def daily_refresh():
    while True:
        for kind in ('audio','ebook','comic','manga'):
            try:shelves(kind,'global',wait=False)
            except Exception as error:print('catalog refresh',kind,type(error).__name__,flush=True)
        time.sleep(86400-time.time()%86400+1)

# Upgrade daily snapshots and chart entries from pre-English versions.
_LEGACY_LABELS={
    "Seiten": "Pages",
    "Kapitel": "Chapters",
    "Zwischen den Panels · Gelebte Geschichte": "Between the Panels · True Stories",
    "Indie · Nordamerika": "North American Indies",
    "Weltreise in Panels": "Around the World in Panels",
    "Europa in Farbe": "Europe in Color",
    "Unter fremden Sternen": "Under Alien Skies",
    "Nach Mitternacht": "After Midnight",
    "Tatort im Regen": "Crime in the Rain",
    "Wenn Tiere reden": "When Animals Talk",
    "Städte nach dem Ende": "Cities After the End",
    "Magie zwischen den Zeilen": "Magic Between the Lines",
    "Rebellion in Farbe": "Rebellion in Color",
    "Zeitschleifen & zweite Chancen": "Time Loops & Second Chances",
    "Nur noch eine Nacht": "Just One More Night",
    "Tatort Polarkreis": "Nordic Noir",
    "Der Ozean unter uns": "The Ocean Below",
    "Geheimnisse alter Häuser": "Secrets of Old Houses",
    "Auf den Spuren der Götter": "In the Footsteps of Gods",
    "Die Welt von morgen": "Tomorrow’s World",
    "Spuk nach Sonnenuntergang": "Ghosts After Sunset",
    "Das letzte Raumschiff": "The Last Spaceship",
    "Ein Fall für verregnete Sonntage": "Rainy Sunday Mysteries",
    "Drachen & alte Magie": "Dragons & Ancient Magic",
    "Briefe aus der Vergangenheit": "Letters from the Past",
    "Herzklopfen auf Reisen": "Love on the Road",
    "Menschen, die Geschichte schreiben": "Lives That Changed History",
    "Expedition ins Unbekannte": "Into the Unknown",
    "Was uns antreibt": "What Drives Us",
    "Spuren im Schatten": "Clues in the Shadows",
    "Die Zukunft von gestern": "Yesterday’s Future",
    "Magie & Mythen": "Magic & Myths",
    "Jenseits der Maske": "Behind the Mask",
    "Leben in Panels": "Lives in Panels",
    "Unheimliche Begegnungen": "Strange Encounters",
    "Zum Schmunzeln": "For Laughs",
    "Rebellion & Widerstand": "Rebellion & Resistance",
    "Auf großer Fahrt": "On the High Seas",
    "Erste Liebe": "First Love",
    "Katalog leer": "Empty catalog",
    "Im Trend": "Trending",
    "Top 10 · Dieser Monat": "Top 10 · This Month",
    "Top 10 · Dieses Jahr": "Top 10 · This Year",
    "Beliebte Titel": "Popular titles",
    "Geschichten in Bildern": "Stories in Pictures",
    "Stimmen aus aller Welt": "Voices Around the World",
    "Falsche Fährten · Krimi": "False Leads · Crime",
    "Hinter dem Portal · Fantasy": "Beyond the Portal · Fantasy",
    "Beliebt · Neu aus": "Popular · New in",
    "Deutsche Nationalbibliothek · ISBN": "German National Library · ISBN",
    "Veröffentlicht": "Published",
    "Verlag": "Publisher",
    "Offline · Manga-Klassiker": "Offline · Manga classics",
    "Dauer": "Duration",
    "Abgeschlossen": "Completed",
    "Laufend": "Ongoing",
    "Pausiert": "On hiatus",
    "Angekündigt": "Announced",
    "Eingestellt": "Canceled",
    "Unter der Oberfläche": "Beneath the Surface",
    "Die letzte Mission": "The Last Mission",
    "Dämonen im Alltag": "Everyday Demons",
    "Lachen bis zum letzten Panel": "Laugh to the Last Panel",
    "Reise ohne Rückfahrkarte": "One-Way Adventures",
    "Schatten im Flur": "Shadows in the Hall",
    "Gerade im Gespräch": "Trending now",
    "Meisterwerke": "Masterpieces",
    "Schwerter & Magie": "Swords & Magic",
    "Herzklopfen": "Hearts Racing",
    "Psychologische Abgründe": "Psychological Thrillers",
    "Alltag in Japan": "Everyday Japan",
    "Jenseits der Erde": "Beyond Earth",
    "Auf dem Spielfeld": "On the Field",
    "Originaltitel": "Original title",
    "Bände": "Volumes",
    "Manga-Katalog nicht erreichbar": "Manga catalog unavailable",
    "Offline-Auswahl · Manga-Dienste derzeit nicht erreichbar": "Offline selection · Manga services unavailable"
}


def english_groups(groups):
    for title,rows in groups:
        for book in rows:
            if book.get('metadata'):
                book['metadata']={_LEGACY_LABELS.get(k,k):_LEGACY_LABELS.get(v,v) if k=='Status' else v
                                  for k,v in book['metadata'].items()}
            if book.get('metadataSource') in _LEGACY_LABELS:
                book['metadataSource']=_LEGACY_LABELS[book['metadataSource']]
            if book.get('rating') and book['rating'].get('scope')=='Werk':book['rating']['scope']='Work'
        yield _LEGACY_LABELS.get(title,title.replace('Beliebt · Neu aus','Popular · New in')),rows


_POPULAR=('Most Popular','Trending','Voices Around the World')

def daily_popular(groups,kind,day=None):
    """Reorder the most popular titles once per UTC day, so the featured picks change daily."""
    if not groups:return groups
    day=int(time.time()//86400) if day is None else day
    for prefix in _POPULAR:
        for i,(title,rows) in enumerate(groups):
            if title.startswith(prefix) and rows:
                head=list(rows[:24])
                random.Random(f'{kind}:{day}').shuffle(head)
                return groups[:i]+[(title,head+list(rows[24:]))]+groups[i+1:]
    return groups

def shelves(kind,lang,wait=True):
    rows=_ranked_shelves(kind,lang,wait)
    return daily_popular(rows,kind) if rows else rows

# The books everybody knows. Charts only show what sells this week.
_CLASSICS=(('Dune','Frank Herbert'),('The Hobbit','Tolkien'),('The Fellowship of the Ring','Tolkien'),
    ('The Two Towers','Tolkien'),('The Return of the King','Tolkien'),('A Game of Thrones','George R. R. Martin'),
    ('A Clash of Kings','George R. R. Martin'),("Harry Potter and the Sorcerer's Stone",'Rowling'),
    ('The Name of the Wind','Rothfuss'),('The Way of Kings','Sanderson'),('Mistborn','Sanderson'),
    ('The Eye of the World','Robert Jordan'),('The Last Wish','Sapkowski'),("The Hitchhiker's Guide to the Galaxy",'Douglas Adams'),
    ('Nineteen Eighty-Four','Orwell'),('Pride and Prejudice','Jane Austen'),('It','Stephen King'),
    ('Project Hail Mary','Andy Weir'),('The Hunger Games','Suzanne Collins'),('Foundation','Asimov'))
_classics={}

def _classic(kind,title,author):
    wanted=set(matching.words(title));surname=matching.words(matching.surname(author))
    if kind=='audio':rows=apple(title+' '+author,country='US')
    else:rows=[ol_doc(d,kind) for d in get('https://openlibrary.org/search.json',dict(title=title,author=author,limit=3,fields=_fields)).get('docs',[])]
    hits=[b for b in rows if b.get('cover') and wanted<=set(matching.words(b['title']))
          and set(surname)&set(matching.words(b.get('author')))
          and not re.search(r'\b(summary|analysis|study guide|companion|abridged)\b',b['title'],re.I)]
    # The plain title before box sets and dramatisations.
    head=matching.words(title)
    return min(hits,key=lambda b:(matching.words(b['title'])[:len(head)]!=head,len(b['title'])),default=None)

def _load_classics(kind,path):
    def one(pair):
        try:return _classic(kind,*pair)
        except Exception:return None
    rows=[b for b in _pool.map(one,_CLASSICS) if b]
    if len(rows)<5:raise RuntimeError('Classics unavailable')
    try:path.write_text(json.dumps(rows))
    except OSError:pass
    with _lock:_classics[kind]=(time.time()+7*86400,rows)

def classics(kind):
    """The shelf from the last load; a stale or missing one is fetched in the background."""
    if kind not in ('audio','ebook'):return []
    path=_directory/f'classics-v1-{kind}.json'
    with _lock:
        if kind not in _classics:
            try:_classics[kind]=(path.stat().st_mtime+7*86400,json.loads(path.read_text()))
            except (OSError,ValueError):_classics[kind]=(0,[])
        until,rows=_classics[kind]
        future,started=_pending.get('classics-'+kind,(None,0))
        if until<time.time() and (future is None or future.done() and time.monotonic()-started>300):
            _pending['classics-'+kind]=(_refresh.submit(_load_classics,kind,path),time.monotonic())
    return rows

def _ranked_shelves(kind,lang,wait=True):
    if kind=='manga':
        rows=_base_shelves(kind,lang,wait)
        if rows:rows.sort(key=lambda g:g[0] not in ('Trending now','Masterpieces'))
        return rows
    _base_shelves(kind,lang,False)
    feeds=storecharts.snapshot(_directory,kind,wait)
    if not wait:return
    top=storecharts.selections(feeds,kind)
    with _lock:
        ready=bool(_daily.get(kind,(-1,[]))[1])
    if top and not ready:return top
    groups=_base_shelves(kind,lang)
    if kind=='comic' and top:
        additions={'Marvel':[], 'DC':[], 'Image Comics':[], 'Dark Horse':[]}
        for rows in feeds.values():
            for book in rows:
                publisher=book['metadata'].get('Publisher','').casefold()
                for name in additions:
                    if publisher.startswith(name.casefold()):additions[name].append(book)
        groups=[(name,comic_unique(additions[name]+rows) if name in additions else rows) for name,rows in groups]
    if top and kind=='audio':
        ranked={b['id']:b for _,books in top for b in books}
        groups=[(name,[ranked.get(b['id'],b) for b in rows]) for name,rows in groups]
    known=classics(kind)
    return ([('Everyone Knows These',copy.deepcopy(known))] if known else [])+top+groups

def _base_shelves(kind,lang,wait=True):
    path=_directory/('daily-v7-comic.json' if kind=='comic' else f'daily-v6-{kind}.json')
    with _lock:
        if kind not in _daily:
            try:_daily[kind]=json.loads(path.read_text())
            except (OSError,ValueError):
                _daily[kind]=(-1,[])
                try:_daily[kind]=(-1,json.loads((_directory/f'daily-v5-{kind}.json').read_text())[1])
                except (OSError,ValueError,IndexError):pass
                if kind=='comic':
                    starter=comic_mix(comic_base(),lang,False)
                    old=dict(_daily[kind][1])
                    old.update(starter)
                    _daily[kind]=(-1,list(old.items()))
        day,rows=_daily[kind]
        if not rows or day!=int(time.time()//86400):
            future,started=_pending.get(kind,(None,0))
            if future is None or (future.done() and (time.monotonic()-started>300 or future.exception() is None)):
                future=_refresh.submit(_build,kind,lang,path,rows)
                _pending[kind]=(future,time.monotonic())
    if not wait:return
    try:return list(english_groups(copy.deepcopy(rows or future.result())))
    except RuntimeError:
        if kind=='manga':return [('Offline · Manga classics',manga.starter())]
        raise

def _shelves(kind,lang):
    if kind=='manga':return manga.shelves()
    year=time.gmtime().tm_year
    if kind=='comic':return comic_shelves('global')
    if kind=='audio':
        terms={
            'US':('audiobook bestseller','mystery audiobook','fantasy audiobook'),
            'DE':('Hörbuch Bestseller','Krimi Hörbuch','Fantasy Hörbuch'),
            'FR':('livre audio best seller','roman policier audio','fantasy audio'),
            'ES':('audiolibro bestseller','novela negra audiolibro','fantasía audiolibro'),
            'JP':('オーディオブック','ミステリー','ファンタジー'),
            'GB':('bestselling audiobooks','crime audiobook','fantasy audiobook')}
        def discover(pair):
            region,genre=pair
            return apple(terms[region][genre],country=region)
        groups=[unique(interleave(list(_pool.map(discover,[(r,g) for r in REGIONS])))) for g in range(3)]
        trend=groups[0][:90]
        month,annual=charts('audio-global-v1','global',trend)
        return [('Voices Around the World',trend),('Top 10 · This Month',month),('Top 10 · This Year',annual),
                ('False Leads · Crime',groups[1][:90]),('Beyond the Portal · Fantasy',groups[2][:90])]
    def safe(fn):
        try:return fn()
        except Exception:return []
    trend=safe(lambda:olsearch('',kind,'readinglog')) if kind=='comic' else safe(lambda:unique([ol_doc(x,kind) for x in get('https://openlibrary.org/trending/weekly.json',dict(limit=75)).get('works',[]) if kind!='ebook' or not comic_subject(x)]))
    popular=safe(lambda:olsearch('',kind,'readinglog'))
    recent=safe(lambda:olsearch('',kind,'readinglog',year))
    month,annual=charts(kind+'-global-v1','global',trend)
    return [('Trending',trend),('Top 10 · This Month',month),('Top 10 · This Year',annual),('Popular titles',popular[:60]),(f'Popular · New in {year}',recent[:60])]

@functools.lru_cache(maxsize=1024)
def _audio_description(ident):
    # Asked directly: the shared Apple queue can be busy rebuilding the catalog for a long time.
    r=requests.get('https://itunes.apple.com/lookup',params=dict(id=ident),timeout=6,headers={'User-Agent':'AIOBooks/1.0'})
    r.raise_for_status()
    rows=r.json().get('results') or []
    return html.unescape(re.sub('<[^>]+>',' ',(rows[0].get('description') or '') if rows else ''))[:6000]

def detail(b):
    if b['kind']=='audio' and not b.get('description') and re.fullmatch(r'apple:[0-9]+',b['id']):
        try:return dict(b,description=_audio_description(b['id'][6:]))
        except (requests.RequestException,ValueError,AttributeError):return b
    if b['kind'] in ('audio','manga'):return b
    key=(b['id'],b['kind'],b.get('title',''),int(time.time()//86400))
    with _lock:
        if len(_detail_futures)>1200:_detail_futures.clear()
        future=_detail_futures.get(key)
        if future is None:
            future=_detail_pool.submit(_detail,b)
            _detail_futures[key]=future
    try:return future.result()
    except Exception:
        with _lock:
            if _detail_futures.get(key) is future:_detail_futures.pop(key,None)
        return b

def _detail(b):
    if b['kind']=='audio' or not re.fullmatch(r'/works/OL[0-9]+W',b['id']):return b
    out=dict(b)
    work=_parts_pool.submit(get,'https://openlibrary.org'+b['id']+'.json')
    editions_future=_parts_pool.submit(get,'https://openlibrary.org'+b['id']+'/editions.json',dict(limit=30))
    try:
        d=work.result()
        if not out.get('author'):
            keys=[(a.get('author') or {}).get('key') for a in d.get('authors') or [] if isinstance(a,dict)]
            def resolve(key):
                if not re.fullmatch(r'/authors/OL[0-9]+A',key or ''):return ''
                try:return get('https://openlibrary.org'+key+'.json').get('name') or ''
                except requests.RequestException:return ''
            names=list(_parts_pool.map(resolve,keys[:3]))
            if any(names):out['author']=', '.join(dict.fromkeys(filter(None,names)))
        desc=d.get('description') or ''
        if isinstance(desc,dict):desc=desc.get('value','')
        out.update(aliases=[a for a in d.get('alternative_titles') or [] if isinstance(a,str)][:10],description=desc[:6000] or b.get('description',''),subjects=(d.get('subjects') or b.get('subjects') or [])[:12])
    except Exception:pass
    try:
        editions=editions_future.result().get('entries',[])
        def edition_title(e):
            title=(e.get('title') or '').strip()
            sub=(e.get('subtitle') or '').strip()
            return title+(' — '+sub if sub and sub.casefold() not in title.casefold() else '')
        base=b['title'].split(' — ',1)[0].casefold().strip()
        editions=[e for e in editions if isinstance(e,dict) and isinstance(e.get('title'),str)]
        def english(e):
            return any(x.get('key')=='/languages/eng' for x in e.get('languages') or [] if isinstance(x,dict))
        candidates=[e for e in editions if e['title'].strip().casefold()==base or
                    e['title'].casefold().startswith((base+':',base+' — ',base+' – '))]
        def priority(e):
            return (bool(b.get('coverEdition') and e.get('key')=='/books/'+b['coverEdition']),
                    english(e),e['title'].strip().casefold()==base,
                    sum(bool(e.get(k)) for k in ('isbn_13','publishers','number_of_pages','description','covers')))
        ed=max(candidates,key=priority) if candidates else None
        if ed:
            meta=dict(out.get('metadata') or {})
            for label,key in [('Published','publish_date'),('Pages','number_of_pages'),('Publisher','publishers'),('ISBN','isbn_13'),('Format','physical_format')]:
                value=ed.get(key) or (ed.get('isbn_10') if key=='isbn_13' else None)
                if value:meta[label]=', '.join(map(str,value[:3])) if isinstance(value,list) else str(value)
            out['metadata']=meta
            localized={}
            for e in editions:
                for language in e.get('languages') or []:
                    if not isinstance(language,dict):continue
                    code=language.get('key','').rsplit('/',1)[-1]
                    if code and e.get('title'):localized.setdefault(code,[]).append(edition_title(e))
            out['localizedTitles']={k:list(dict.fromkeys(v))[:3] for k,v in localized.items()}
            out['aliases']=list(dict.fromkeys((out.get('aliases') or [])+[edition_title(e) for e in candidates if english(e)]))[:10]
            if ed.get('covers') and isinstance(ed['covers'][0],int) and ed['covers'][0]>0:out['cover']='https://covers.openlibrary.org/b/id/'+str(ed['covers'][0])+'-L.jpg'
            if not out.get('description'):
                desc=ed.get('description') or ''
                if isinstance(desc,dict):desc=desc.get('value','')
                out['description']=desc[:6000]
    except Exception:pass
    if not out.get('author') or not out.get('description'):
        isbn=(out.get('metadata') or {}).get('ISBN','').split(',')[0].strip()
        if not isbn and out.get('coverIsbns'):isbn=out['coverIsbns'][0]
        if isbn:
            extra=isbn_details(isbn,out['title'])
            if extra and (extra['description'] or (not out.get('author') and extra['author'])):
                out['author']=out.get('author') or extra['author']
                out['description']=out.get('description') or extra['description']
                out['metadataSource']='Google Books · ISBN'
            extra=dnb.lookup(isbn,out['title']) if not out.get('author') else {}
            if extra:
                out['author']=extra['author']
                out['aliases']=list(dict.fromkeys((out.get('aliases') or [])+extra['aliases']))[:12]
                if not out.get('description'):out['description']=extra.get('description','')
                out['metadataSource']='German National Library · ISBN'
    return out


def isbn_details(isbn,title):
    # A title search alone cannot identify an edition.
    forms=dnb.isbn_forms(isbn)
    if not forms:return {}
    try:
        data=get('https://www.googleapis.com/books/v1/volumes',dict(q='isbn:'+isbn,maxResults=5))
        for item in data.get('items') or []:
            info=item.get('volumeInfo') or {}
            ids=info.get('industryIdentifiers') or []
            if not any(forms.intersection(dnb.isbn_forms(x.get('identifier'))) for x in ids):continue
            if matching.tokens(info.get('title'))!=matching.tokens(title):continue
            return dict(author=', '.join(info.get('authors') or []),
                        description=html.unescape(re.sub('<[^>]+>',' ',info.get('description') or ''))[:6000])
    except (requests.RequestException,ValueError,TypeError,AttributeError):pass
    return {}


_EDITION_NOISE = re.compile(
    r'\s*(?:[\[(]\s*(?:unabridged|abridged|ungekürzt|gekürzt|'
    r'(?:german|english|french) edition|deutsche ausgabe|édition française)\s*[\])]'
    r'|\s+(?:unabridged|ungekürzt)|:\s*a novel)\s*$', re.I)
_GENRES = {
    'Science Fiction': r'\b(?:science[ -]fiction|sci[ -]?fi)\b',
    'Fantasy': r'\bfantas(?:y|ies)\b',
    'Mystery': r'\b(?:myster(?:y|ies)|detective|krimi)\b',
    'Thriller': r'\bthrillers?\b',
    'Romance': r'\b(?:romance|liebesroman)\b',
    'Horror': r'\bhorror\b',
    'Historical Fiction': r'\bhistorical fiction\b',
    'Biography & Memoir': r'\b(?:biograph(?:y|ies)|memoirs?|autobiograph(?:y|ies))\b',
    'History': r'\bhistory\b',
    'Comics & Graphic Novels': r'\b(?:comics?|graphic novels?)\b',
    'Manga': r'\bmanga\b',
    'Nonfiction': r'\bnon[ -]?fiction\b',
    'Fiction': r'\bfiction\b',
}
_GENRE_PATTERNS = [(name, re.compile(pattern, re.I)) for name, pattern in _GENRES.items()]
_GENRE_LABEL = re.compile(r"[\w][\w &'/+-]{0,39}")


def present(book):
    """Add display fields without modifying the source book."""
    title = book.get('title') or ''
    short = title.strip()
    while (clean := _EDITION_NOISE.sub('', short).strip()) != short:
        short = clean
    genres = []
    for subject in book.get('subjects') or []:
        if not isinstance(subject, str):
            continue
        subject = subject.strip()
        names = [name for name, pattern in _GENRE_PATTERNS if pattern.search(subject)]
        if len(names) > 1 and 'Fiction' in names:
            names.remove('Fiction')
        if not names and _GENRE_LABEL.fullmatch(subject):
            names = [subject.title()]
        for name in names:
            if name not in genres:
                genres.append(name)
        if len(genres)>=3:break
    return dict(book, short=short or title.strip() or 'Untitled',
                lang=languages.catalog_language(book), genres=genres[:3])
