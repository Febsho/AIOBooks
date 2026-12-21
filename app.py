from flask import Flask,request,send_file,jsonify,abort
import covers
import chapters
import connections,languages,orbit,catalog,matching,ratings
import requests,providers as p,os,time,secrets,re,shutil,tempfile,json,html
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
app=Flask(__name__)
app.config['MAX_CONTENT_LENGTH']=65536
absurl='http://audiobookshelf'
lib='/api/libraries/5a586c18-596b-46ea-a5ea-e4ae2aa3863a'
sessions={}
import threading,unicodedata
gate=threading.RLock()
history=Path('/settings/jobs.json')
jobs=json.loads(history.read_text()) if history.exists() else {}
for path in (Path('/local').iterdir() if not history.exists() and Path('/local').is_dir() else []):
    if path.name.startswith('.') or path.is_symlink() or not path.is_dir():continue
    if any(v.get('ino')==path.stat().st_ino for v in jobs.values()):continue
    key='local-'+str(path.stat().st_ino)
    jobs[key]=dict(id=key,active=False,committed=True,ino=path.stat().st_ino,title=path.name,kind='ebook' if path.name.endswith('[E-Book]') else 'audio',status='Gespeichert',detail='Lokal gespeichert',progress=100)
def persist():
    with gate:
        tmp=history.with_suffix('.tmp')
        tmp.write_text(json.dumps({k:v for k,v in jobs.items() if not v.get('active')}))
        tmp.replace(history)

def norm(t):
    t=t.casefold().replace('ä','ae').replace('ö','oe').replace('ü','ue')
    return ' '.join(re.findall('[a-z0-9]+',unicodedata.normalize('NFKD',t).encode('ascii','ignore').decode()))
def rank(data,books,q):
    term=norm(q)
    if not term:return data
    words=set(term.split())
    matches=[]
    seen=set()
    candidates=[(b,norm(b['title']),set(norm(b['author']).split())) for b in books]
    for x in data:
        t=norm(x['title']);tokens=set(t.split())
        key=(t,x['kind'],x['size'],x['source'])
        if key in seen:continue
        seen.add(key)
        coverage=len(words&tokens)/len(words)
        if coverage<0.5 and term not in t:continue
        score=coverage*80+20*(' '+term+' ' in ' '+t+' ')+10*t.startswith(term)-min(12,len(t)/15)
        if re.search(r'\b(cd ?[0-9]+|teil [0-9]+ von|sample|leseprobe)\b',t):score-=16
        if x['source']=='TorBox Cache':score+=6
        options=[(len(title),b) for b,title,author in candidates if b['kind']==x['kind'] and title and (' '+title+' ') in (' '+t+' ') and (title==t or any(len(w)>2 and w in tokens for w in author))]
        if options:
            best=max(options,key=lambda pair:pair[0])[1]
            x['cover']=best['cover'];x['author']=best['author'];score+=5
        matches.append((score,x))
    return [x for _,x in sorted(matches,key=lambda item:-item[0])]

pool=ThreadPoolExecutor(8)
worker=ThreadPoolExecutor(1)
@app.get('/')
def home():
    response=send_file('index.html',conditional=False)
    response.headers['Cache-Control']='no-store'
    return response
@app.before_request
def check():
    if request.method=='GET':return
    if not request.is_json or request.headers.get('Origin') not in (None,'https://'+os.getenv('AIOBOOKS_HOSTNAME','aiobooks.febsho.me')):abort(403)
    if not isinstance(request.json,dict):abort(400)
    request.sid=request.cookies.get('sid','')
    request.user=sessions.get(request.sid)
    if request.path!='/login' and (not request.user or request.user['until']<time.time()):return jsonify(error='Bitte anmelden'),401
@app.post('/login')
def login():
    for key,v in list(sessions.items()):
        if v['until']<time.time():sessions.pop(key,None)
    d=request.json
    r=requests.post(absurl+'/login',json={'username':d['username'],'password':d['password']},timeout=12)
    u=r.json().get('user',{}) if r.ok else {}
    if u.get('type') not in ('root','admin'):return jsonify(error='Admin-Anmeldung fehlgeschlagen'),401
    sid=secrets.token_urlsafe(32)
    sessions[sid]=dict(username=u['username'],token=u.get('token') or u.get('accessToken'),until=time.time()+43200,books=[],results={})
    res=jsonify(username=u['username'])
    res.set_cookie('sid',sid,secure=True,httponly=True,samesite='Strict',max_age=43200)
    return res
@app.post('/session')
def session():return jsonify(username=request.user['username'])
@app.post('/logout')
def logout():
    sessions.pop(request.sid,None)
    return jsonify(ok=True)
def ebookmeta(q,lang):
    r=requests.get('https://openlibrary.org/search.json',params=dict(q=q,limit=12,fields='title,author_name,cover_i,first_publish_year',lang=lang or 'de'),timeout=12)
    return [dict(kind='ebook',title=x['title'],author=', '.join(x.get('author_name',[])[:3]),cover='https://covers.openlibrary.org/b/id/'+str(x['cover_i'])+'-M.jpg' if x.get('cover_i') else '',description=str(x.get('first_publish_year',''))) for x in r.json()['docs'] if 'title' in x]
def metadata(q,lang):
    r=requests.get('https://itunes.apple.com/search',params=dict(term=q,media='audiobook',country='US' if lang=='en' else 'DE',limit=12),timeout=10)
    return [dict(kind='audio',title=x['collectionName'],author=x['artistName'],cover=x.get('artworkUrl100','').replace('100x100','400x400'),description=html.unescape(re.sub('<[^>]+>',' ',x.get('description','')))[:3000]) for x in r.json()['results'] if x.get('collectionName')]
@app.get('/cover/<int:key>')
def cover_preview(key):
    user=sessions.get(request.cookies.get('sid',''))
    if not user or user['until']<time.time():abort(401)
    book=user.get('covers',{}).get(str(key))
    if not book:abort(404)
    data=covers.preview(book)
    if data is False:return '',202,{'Cache-Control':'no-store','Retry-After':'1'}
    if not data:abort(404)
    return data,200,{'Content-Type':'image/jpeg','Cache-Control':'private, max-age=604800'}


@app.post('/catalog')
def catalog_api():
    d=request.json;kind=d.get('kind','audio');lang='global';q=(d.get('q') or '').strip()[:130]
    if kind not in ('audio','ebook','comic','manga'):abort(400)
    try:
        groups=[('Suchergebnisse',catalog.search(q,kind,lang))] if q else catalog.shelves(kind,lang)
    except Exception as e:
        print('catalog',type(e).__name__,flush=True)
        return jsonify(error='Metadaten-Katalog derzeit nicht erreichbar'),502
    if kind=='comic':
        groups=[(t,[b for b in rows if not catalog.excluded_comic(b['title'],b.get('author'))]) for t,rows in groups]
    u=request.user
    with gate:
        if 'catalog' not in u:u['catalog']={}
        # Keep prefetched shelves available while users run unrelated searches.
        if not q:
            u.setdefault('shelf_ids',{})[kind]={b['id'] for _,rows in groups for b in rows}
        if len(u['catalog'])>5000:
            keep=set().union(*u.get('shelf_ids',{}).values(),list(u['catalog'])[-500:])
            u['catalog']={k:v for k,v in u['catalog'].items() if k in keep}
        for _,rows in groups:
            for b in rows:
                b['catalogLang']=lang
                u['catalog'][b['id']]=b
                key=covers.cover_id(b)
                if key:
                    cache=u.setdefault('covers',{})
                    cache[key]=dict(cover=b['cover'],coverEdition=b.get('coverEdition'),coverIsbns=b.get('coverIsbns'))
                    if len(cache)>6000:cache.pop(next(iter(cache)))
    if kind=='comic':
        # Start fetching the first row before the browser requests individual images.
        for b in next((rows[:8] for _,rows in groups if rows),[]):
            if covers.cover_id(b):covers.preview(b)
    response=jsonify(groups=[dict(title=t,items=r) for t,r in groups])
    if request.accept_encodings['gzip'] and response.content_length>4096:
        import gzip
        response.set_data(gzip.compress(response.get_data(),compresslevel=2))
        response.headers['Content-Encoding']='gzip'
        response.vary.add('Accept-Encoding')
    return response

@app.post('/ratings')
def ratings_api():
    ids=request.json.get('ids',[])
    if not isinstance(ids,list) or len(ids)>8 or any(not isinstance(i,str) for i in ids):abort(400)
    entries=request.user.get('catalog',{})
    books=[entries[i] for i in dict.fromkeys(ids) if i in entries and entries[i]['kind']!='manga']
    return jsonify(ratings=ratings.lookup_many(books))

@app.post('/detail')
def catalog_detail():
    b=request.user.get('catalog',{}).get(request.json.get('id'))
    if not b:return jsonify(error='Bitte Katalog erneut öffnen'),404
    return jsonify(book=catalog.detail(b))

def source_kind(book):
    return 'comic' if book['kind']=='manga' else book['kind']


def manga_edition(book,release):
    volumes=matching.VOLUME.findall(release)
    if len(volumes)!=1 or re.search(r'\d\s*[-–]\s*\d',release):
        return dict(book,title=book['title']+' · '+release)
    return dict(book,title=book['title']+' · Band '+str(int(volumes[0])))


def requested_chapters():
    try:return chapters.selection(request.json.get('chapters',''))
    except ValueError:abort(400,description='Ungültige Kapitelauswahl')


@app.post('/search')
def search():
    q=request.json['q'].strip()[:130];lang=request.json.get('lang')
    if len(q)<2:return jsonify(error='Mindestens zwei Zeichen eingeben'),400
    data=[];books=[];warnings=[]
    marker=secrets.token_hex(8);request.user['searching']=marker
    kind=request.json.get('kind','')
    if kind not in ('','audio','ebook','comic') or lang not in ('',None,*languages.SUPPORTED):abort(400)
    target=None
    if request.json.get('catalogId'):
        target=request.user.get('catalog',{}).get(request.json['catalogId'])
        if not target or source_kind(target)!=kind:return jsonify(error='Titel erneut öffnen'),400
        target=catalog.detail(target)
        q=target['title']
    selected=requested_chapters()
    if selected and (not target or target['kind']!='manga'):abort(400)
    local=pool.submit(orbit.search,q,kind,lang)
    tasks={}
    localized=[]
    for code in languages.SUPPORTED.get(lang,())[:2]:
        localized.extend((target or {}).get('localizedTitles',{}).get(code,[]))
    variants=matching.queries(q,kind) if target else [q]
    terms=list(dict.fromkeys(variants[:1]+localized+variants[1:]+[a for a in (target or {}).get('aliases',[]) if a and a!=q]))[:3]
    if selected:
        # Bound external requests on large ranges and filter the full series results locally.
        terms=[q+' c'+n.zfill(3) for n in selected[:3]]+[q]
        if len(selected)==1:terms.insert(0,q+' Chapter '+selected[0])
    for term in terms:
        tasks[pool.submit(lambda t:list(p.cached(t,kind)),term)]='TorBox Cache'
        tasks[pool.submit(lambda t:list(p._cloud(t)),term)]='TorBox Cloud'
        if kind in ('','audio'):
            tasks[pool.submit(lambda t:list(p.librivox(t,lang)),term)]='LibriVox'
            if not target:tasks[pool.submit(metadata,term,lang)]='Metadaten Hörbuch'
            tasks[pool.submit(lambda t:list(p._newznab(t)),term)]='Usenet Hörbuch'
        if kind in ('','ebook'):
            tasks[pool.submit(lambda t:list(p.gutenberg(t,lang)),term)]='Gutenberg'
            if not target:tasks[pool.submit(ebookmeta,term,lang)]='Metadaten Buch'
            tasks[pool.submit(lambda t:list(p._newznab(t,'ebook')),term)]='Usenet Buch'
        if kind=='comic':
            tasks[pool.submit(lambda t:list(p._newznab(t,'comic')),term)]='Usenet Comic'
        for src in connections.read()['sources']:
            for k in ([kind] if kind else ['audio','ebook','comic']):
                tasks[pool.submit(lambda s,t,k:list(connections.direct(s,t,k)),src,term,k)]=src['name']
    def collect(tasks):
        for future,name in tasks.items():
            try:
                if name.startswith('Metadaten'):books.extend(future.result())
                else:data.extend(future.result())
            except Exception as e:
                print(name,type(e).__name__,flush=True);warnings.append(name+' nicht verfügbar')
    collect(tasks)
    if target:
        eligible=[x for x in data if x['kind']==kind and (not lang or languages.identify(x)==lang)]
        found=chapters.matching_rows(eligible,target,selected)
        if not any(x['match']['status'] in ('confirmed','plausible','title','edition') for x in found):
            # Some indexers file comics under general Books or use broader audio categories.
            # Repeat with parent categories before declaring that nothing was found.
            fallback={}
            for term in terms[:2]:
                fallback[pool.submit(lambda t:list(p._newznab(t,kind,True)),term)]='Usenet · alle Unterkategorien'
                for src in connections.read()['sources']:
                    fallback[pool.submit(lambda s,t:list(connections.direct(s,t,kind,True)),src,term)]=src['name']
            collect(fallback)
    for x in data:x['lang']=languages.identify(x)
    data=[x for x in data if (not kind or x['kind']==kind) and (not lang or x['lang']==lang)]
    data=chapters.matching_rows(data,target,selected) if target else rank(data,books,q)
    if lang:warnings.append('Nur eindeutig gekennzeichnete Treffer. '+('Hörproben werden vor dem Import geprüft.' if kind=='audio' else ''))
    if request.user.get('searching')!=marker:return jsonify(error='Neue Suche gestartet'),409
    request.user.update(books=books,matchedCatalog=request.json.get('catalogId') if target else None,results={x['id']:dict(x,requested=lang) for x in data})
    try:stored=local.result()
    except Exception:
        stored=[];warnings.append('BookOrbit ist vorübergehend nicht erreichbar.')
    if target:
        checked=chapters.matching_rows([dict(x,sourceAuthor=x.get('author','')) for x in stored if x['kind']==kind],target,selected)
        stored=[dict(x,match=dict(status='library',issues=[],sourceYears=[])) for x in checked
                if x['match']['status'] in ('confirmed','plausible') or x.get('chapterNumber')]
    return jsonify(results=stored+data,books=[],warnings=list(dict.fromkeys(warnings)),searched=len(terms))
def download_sources(x,alternatives,tmp,update):
    errors=[]
    for n,source in enumerate([x]+alternatives):
        update(None,'Quelle '+str(n+1)+' wird heruntergeladen')
        try:
            p.download(source['id'],tmp,source['kind'],update)
            if not any(Path(tmp).iterdir()):
                raise p.UsenetFailed('Keine unterstützte Buchdatei enthalten')
            return
        except p.Cancelled:raise
        except p.UsenetFailed as e:
            errors.append(str(e))
            for f in Path(tmp).iterdir():
                if f.is_dir():shutil.rmtree(f)
                else:f.unlink()
    raise RuntimeError(' · '.join(dict.fromkeys(errors))+' · '+str(len(errors))+' Quellen versucht')

def import_metadata(book,language):
    data={'language':language} if language else {}
    if not book:return data
    data.update(title=book['title'],authors=[book['author']],description=book.get('description'),
                publishedYear=str(book.get('year') or ''),genres=book.get('subjects'))
    if book['kind']=='audio':
        try:data.update(ratings.audio_metadata(book))
        except Exception:pass
    return {k:v for k,v in data.items() if v and v!=['']}

def run(x,b,j,token,alternatives=()):
    try:
        def check():
            if j.get('cancel'):raise p.Cancelled('Abgebrochen')
        check()
        j.update(status='Download läuft',detail='Quelle wird verbunden')
        def update(percent,detail):
            check()
            j.update(progress=percent,detail=detail)
        update.check=check
        with tempfile.TemporaryDirectory(dir='/downloads') as tmp:
            download_sources(x,alternatives,tmp,update)
            update(92,'Dateien werden geprüft')
            files=list(Path(tmp).iterdir())
            if not files:raise RuntimeError('Keine passenden Dateien gefunden')
            languages.verify(files,x['kind'],x['requested'],update)
            if b or x['requested']:
                update(94,'Titel und Metadaten abgleichen')
                meta=import_metadata(b,x.get('chapterLang') or x['requested'])
                Path(tmp,'metadata.json').write_text(json.dumps(meta,ensure_ascii=False))
            if b:
                if len(files)==1 and files[0].is_file():
                    files[0].rename(Path(tmp,j['title']+files[0].suffix.lower()))
                if b['cover'].startswith('https://'):
                    try:
                        r=requests.get(b['cover'],timeout=10)
                        if r.ok and r.content.startswith(b'\xff\xd8'):Path(tmp,'cover.jpg').write_bytes(r.content)
                    except requests.RequestException:pass
            update(95,'In die Bibliothek kopieren')
            dest=Path('/local')/j['title']
            if dest.exists():raise RuntimeError('Bereits vorhanden')
            stage=Path('/local/.import-'+secrets.token_hex(8))
            try:
                shutil.copytree(tmp,stage)
                with gate:
                    check()
                    stage.rename(dest)
                    j.update(committed=True,ino=dest.stat().st_ino)
            finally:shutil.rmtree(stage,ignore_errors=True)
        update(98,'Audiobookshelf wird aktualisiert')
        r=requests.post(absurl+lib+'/scan',headers={'Authorization':'Bearer '+token},timeout=30)
        if r.ok:
            for _ in range(15):
                time.sleep(2)
                res=requests.get(absurl+lib+'/items?limit=0',headers={'Authorization':'Bearer '+token},timeout=15)
                if res.ok and any(i.get('path')==str(dest) and not i.get('isMissing') for i in res.json()['results']):
                    j.update(status='Import abgeschlossen',progress=100,detail='In Audiobookshelf verfügbar')
                    return
        j.update(status='Gespeichert',detail='Bestätigung des Scans steht aus',progress=98)
    except p.Cancelled:j.update(status='Abgebrochen',progress=0,detail='Download gestoppt')
    except RuntimeError as e:j.update(status='Fehler',progress=0,detail=str(e))
    except Exception as e:print(type(e).__name__,flush=True);j.update(status='Fehler',progress=0,detail='Import fehlgeschlagen')
    finally:
        with gate:
            j['active']=False
            persist()

@app.post('/job')
def job_action():
    k=request.json.get('id');action=request.json.get('action')
    with gate:
        j=jobs.get(k)
        if not j:return jsonify(error='Eintrag nicht mehr vorhanden'),404
        if j.get('active'):
            if action!='cancel' or j.get('committed'):return jsonify(error='Import wird abgeschlossen'),409
            j.update(cancel=True,status='Wird abgebrochen')
            return jsonify(ok=True)
        if action=='delete' and j.get('committed'):
            dest=Path('/local')/j['title']
            if dest.parent!=Path('/local') or dest.is_symlink() or not dest.is_dir() or dest.stat().st_ino!=j['ino']:
                return jsonify(error='Ordner wurde verändert. Löschen abgelehnt.'),409
            h={'Authorization':'Bearer '+request.user['token']}
            res=requests.get(absurl+lib+'/items?limit=0',headers=h,timeout=12)
            res.raise_for_status()
            item=next((x for x in res.json()['results'] if x['path']==str(dest)),None)
            if not item:return jsonify(error='Bibliothekseintrag nicht gefunden'),409
            trash=Path('/local/.delete-'+secrets.token_hex(12))
            dest.rename(trash)
            try:
                requests.delete(absurl+'/api/items/'+item['id'],headers=h,timeout=15).raise_for_status()
            except Exception:
                trash.rename(dest)
                return jsonify(error='Löschen fehlgeschlagen'),409
            shutil.rmtree(trash)
        elif action!='dismiss':abort(400)
        del jobs[k]
        persist()
        return jsonify(ok=True)

@app.post('/aidoku')
def aidoku():
    d=request.json
    try:
        if d['action']=='index':
            return jsonify(sources=chapters.index(d.get('index') or chapters.INDEX))
        if d['action']=='connect':
            entry=chapters.configure(d)
            with connections.lock:
                cfg=connections.read()
                entries=cfg.setdefault('aidoku',[])
                cfg['aidoku']=[e for e in entries if (e['adapter'],e.get('series'))!=(entry['adapter'],entry.get('series'))]
                cfg['aidoku'].append(dict(entry,id=secrets.token_hex(8)))
                connections.save(cfg)
        elif d['action']=='remove':
            with connections.lock:
                cfg=connections.read()
                cfg['aidoku']=[e for e in cfg.get('aidoku',[]) if e['id']!=d['id']]
                connections.save(cfg)
        elif d['action']!='list':abort(400)
        return jsonify(entries=connections.read().get('aidoku',[]),index=chapters.INDEX)
    except Exception:return jsonify(error='AIDoku-Index oder Quelle nicht erreichbar. HTTPS-Adresse und Format prüfen.'),400


@app.post('/chapters')
def chapter_list():
    d=request.json
    u=request.user
    book=u.get('catalog',{}).get(d.get('id'))
    offset=d.get('offset',0)
    lang=d.get('lang') or 'de'
    if not book or book['kind']!='manga' or lang not in languages.SUPPORTED or type(offset)!=int or not 0<=offset<10000:abort(400)
    selected=requested_chapters()
    entries=connections.read().get('aidoku',[])
    rows=[];warnings=[];more=False
    for entry in entries:
        try:items,has_more=chapters.feed(entry,book,lang,offset,selected)
        except Exception:
            warnings.append(entry['name']+' nicht erreichbar')
            continue
        more|=has_more
        for number,label,group,count,ref in items:
            title='Kapitel '+str(number)
            row=p._result(title,0,entry['name'],('chapter',ref),'comic')
            language=lang if ref[0]=='dex' else ''
            with gate:
                tickets=u.setdefault('chapters',{})
                if len(tickets)>=1200:tickets.pop(next(iter(tickets)))
                tickets[row['id']]=dict(row,requested='',chapterBook=book['id'],chapterLang=language)
            rows.append(dict(row,label=label,group=group,pages=count,lang=language))
    return jsonify(rows=rows,more=more,warnings=warnings,configured=bool(entries))


@app.post('/download')
def download():
    u=request.user;x=u['results'].get(request.json['id']);b=request.json.get('book')
    if not x:x=u.get('chapters',{}).get(request.json['id'])
    if not x:return jsonify(error='Bitte erneut suchen'),400
    if x.get('chapterBook') and x['chapterBook']!=request.json.get('catalogId'):abort(409)
    if x.get('match') and request.json.get('catalogId')!=u.get('matchedCatalog'):
        return jsonify(error='Titel erneut suchen'),409
    if request.json.get('catalogId'):
        b=u.get('catalog',{}).get(request.json['catalogId'])
        if not b or source_kind(b)!=x['kind']:return jsonify(error='Titel erneut öffnen'),400
        b=catalog.detail(b)
        if x.get('chapterBook'):
            suffix=' ['+x['chapterLang'].upper()+']' if x['chapterLang'] else ''
            b=dict(b,title=b['title']+' · '+x['title']+suffix)
        elif x.get('chapterNumber'):b=dict(b,title=b['title']+' · Kapitel '+x['chapterNumber'])
        elif b['kind']=='manga':b=manga_edition(b,x['title'])
    elif b and (b not in u['books'] or b['kind']!=x['kind']):return jsonify(error='Bitte erneut suchen'),400
    if x['requested'] and (x['requested']!=languages.identify(x) or request.json.get('lang',x['requested'])!=x['requested']):return jsonify(error='Sprachauswahl geändert. Bitte erneut suchen.'),409
    title=re.sub(r'[/\\\x00-\x1f]',' ',' - '.join(filter(None,[b['author'],b['title']])) if b else x['title']).strip(' .').encode()[:210].decode(errors='ignore')
    if x['kind']=='ebook':title+=' [E-Book]'
    if x['kind']=='comic':title+=' [Manga]' if b and b['kind']=='manga' else ' [Comic]'
    if title and len(title.encode())>223:title=title.encode()[:223].decode(errors='ignore')
    if not title or Path('/local',title).exists() or shutil.disk_usage('/local').free<max(0,x['size'])*3+8*1024**3:return jsonify(error='Bereits vorhanden oder zu wenig Speicher'),409
    with gate:
        if any(v['title']==title and v.get('active') for v in jobs.values()):return jsonify(error='Bereits gestartet'),409
        key=secrets.token_hex(16)
        j=dict(id=key,active=True,title=title,kind=x['kind'],progress=None,detail='Warte auf Download',status='Warteschlange')
        jobs[key]=j
        alternatives=[]
        if request.json.get('allowFallback') is True and x['source'].startswith('Usenet') and x.get('match') and (not b or b['kind']!='manga'):
            seen={tuple(matching.tokens(x['title']))}
            years=set(x['match'].get('sourceYears',[]))
            for candidate in u['results'].values():
                m=candidate.get('match') or {}
                key=tuple(matching.tokens(candidate['title']))
                other=set(m.get('sourceYears',[]))
                if (candidate['source'].startswith('Usenet') and candidate['kind']==x['kind']
                    and candidate.get('lang')==x.get('lang') and candidate.get('requested')==x.get('requested')
                    and m.get('status') in ('confirmed','plausible','title') and key not in seen
                    and (not years or not other or bool(years & other))):
                    alternatives.append(candidate);seen.add(key)
                    if len(alternatives)==2:break
        worker.submit(run,x,b,j,u['token'],alternatives)
    return jsonify(ok=True,jobId=j['id'])
@app.post('/jobs')
def status():
    with gate:return jsonify(jobs=[dict(j) for j in reversed(jobs.values())])

connections.install(app)
if os.getenv('DAILY_CATALOG_REFRESH','').lower() in ('true','1'):
    threading.Thread(target=catalog.daily_refresh,daemon=True).start()
