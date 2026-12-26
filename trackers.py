"""Reading progress on AniList and Hardcover, with one account per signed-in user."""
import json,os,re,time,threading,unicodedata,requests
from pathlib import Path
import profiles
from flask import request,jsonify,abort

store=Path('/settings/tracking.json')
lock=threading.Lock()
lock_for_links=threading.Lock()
_anilist_writes=[threading.Lock() for _ in range(16)]
URLS={'anilist':'https://graphql.anilist.co','hardcover':'https://api.hardcover.app/v1/graphql'}
NAMES={'anilist':'AniList','hardcover':'Hardcover'}

class TrackingError(Exception):pass

def read():
    try:return json.loads(store.read_text())
    except FileNotFoundError:return {}

def change(user,edit):
    with lock:
        data=read()
        edit(data.setdefault(user,{}))
        temp=store.with_suffix('.tmp')
        temp.touch(mode=0o600)
        temp.write_text(json.dumps(data))
        os.replace(temp,store)

def graphql(service,token,query,variables=None):
    name=NAMES[service]
    try:
        response=requests.post(URLS[service],json={'query':query,'variables':variables or {}},
            headers={'Authorization':'Bearer '+token,'Accept':'application/json','User-Agent':'AIOBooks'},timeout=(5,20),allow_redirects=False)
        if response.status_code in (401,403):raise TrackingError(name+' rejected the token. Create a new one and connect again.')
        if response.status_code==429:raise TrackingError(name+' is rate limiting. Try again later.')
        body=response.json()
    except requests.RequestException:raise TrackingError('The server cannot reach '+name+'.')
    except ValueError:raise TrackingError(name+' sent an unreadable response.')
    if body.get('errors') or not body.get('data'):
        errors=body.get('errors') or [{}]
        message=errors[0].get('message') if isinstance(errors[0],dict) else str(errors[0])
        raise TrackingError(name+': '+str(message or body.get('error') or 'request failed')[:160])
    return body['data']

def viewer(service,token):
    if service=='anilist':return graphql(service,token,'query{Viewer{name}}')['Viewer']['name']
    me=graphql(service,token,'query{me{id username}}')['me']
    me=me[0] if isinstance(me,list) else me
    return me['username']

def plain(text):
    text=unicodedata.normalize('NFKD',str(text or '')).casefold()
    return ' '.join(re.findall(r'[^\W_]+',''.join(c for c in text if not unicodedata.combining(c))))

def variants(title):
    """The title and its main part, so that subtitles and translations of them still match."""
    base=re.sub(r'\([^)]*\)|\[[^\]]*\]',' ',str(title or ''))
    found=[plain(base),plain(re.split(r':| [-–—] ',base)[0])]
    return [v for v in dict.fromkeys(found) if v]

def number(name):
    """Which volume or chapter a file holds, as AniList's field name and value."""
    stem=re.sub(r'\.[^.]+$','',str(name or ''))
    stem=re.sub(r'\([^)]*\)|\[[^\]]*\]',' ',stem).strip()
    for field,pattern in (('progressVolumes',r'(?:\bvol(?:ume)?\.?|\bv(?=\d)|\bband)\s*(\d+)'),
                          ('progress',r'(?:\bch(?:ap(?:ter)?)?\.?|\bc(?=\d)|\bkapitel|#)\s*(\d+)'),
                          ('progress',r'(?<![\d.])(\d+)(?:\.\d+)?$')):
        match=re.search(pattern,stem,re.I)
        if match:return field,int(match[1])
    return None,None

def search(service,token,query):
    """Candidates as {id,title,names,authors,format,detail}."""
    if service=='anilist':
        data=graphql(service,token,'query($s:String){Page(perPage:8){media(search:$s,type:MANGA){id format synonyms startDate{year} title{romaji english native}}}}',{'s':query})
        found=[]
        for media in data['Page']['media']:
            names=[n for n in [*media['title'].values(),*(media.get('synonyms') or [])] if n]
            year=(media.get('startDate') or {}).get('year')
            found.append(dict(id=media['id'],title=media['title'].get('english') or media['title'].get('romaji'),names=names,authors=[],
                format=media.get('format'),detail=' · '.join(str(x) for x in (media.get('format'),year) if x)))
        return found
    data=graphql(service,token,'query($s:String!){search(query:$s,query_type:"Book",per_page:8){results}}',{'s':query})
    results=data['search']['results']
    if isinstance(results,str):results=json.loads(results)
    found=[]
    for hit in (results or {}).get('hits',[]):
        book=hit.get('document') or {}
        authors=book.get('author_names') or []
        found.append(dict(id=int(book['id']),title=book.get('title'),names=[book.get('title'),*(book.get('alternative_titles') or [])],authors=authors,
            format='',detail=' · '.join(str(x) for x in (', '.join(authors[:2]),book.get('release_year')) if x)))
    return found

def match(service,token,item):
    """Only an exact title (and author, where both are known) counts: a wrong entry is worse than none."""
    wanted=variants(item['title'])
    if not wanted:return None
    surname={plain(a).split()[-1] for a in str(item.get('author') or '').split(',') if plain(a)}
    for query in dict.fromkeys((item['title'],wanted[-1])):
        for found in search(service,token,query):
            if service=='anilist' and (found['format']=='NOVEL')!=(item['kind']=='ebook'):continue
            if not any(plain(name) in wanted for name in found['names']):continue
            words={w for a in found['authors'] for w in plain(a).split()}
            if service=='hardcover' and surname and not surname&words:continue
            return found
    return None

def anilist(token,media_id,item):
    media=graphql('anilist',token,'query($id:Int){Media(id:$id){chapters volumes mediaListEntry{status progress progressVolumes}}}',{'id':media_id})['Media']
    entry=media.get('mediaListEntry') or {}
    if entry.get('status')=='COMPLETED':return 'Already completed'
    if not item.get('fileDone'):
        return 'Waiting for finished reading'
    update={}
    chapter, volume = item.get('chapterNumber'), item.get('chapterVolume')
    if chapter is not None:
        field, value = 'progress', int(float(chapter))
    elif volume is not None:
        field, value = 'progressVolumes', int(float(volume))
    else:
        field,value=number(item.get('file'))
    if item.get('fileDone') and field and value>(entry.get(field) or 0):update[field]=value
    total=media.get('volumes' if field=='progressVolumes' else 'chapters')
    finished=item.get('fileDone') and ((total and field and value>=total) or (not field and item.get('files')==1))
    status='COMPLETED' if finished else 'REPEATING' if entry.get('status')=='REPEATING' else 'CURRENT'
    if update or status!=entry.get('status'):
        graphql('anilist',token,'mutation($mediaId:Int,$status:MediaListStatus,$progress:Int,$progressVolumes:Int){SaveMediaListEntry(mediaId:$mediaId,status:$status,progress:$progress,progressVolumes:$progressVolumes){id}}',
            dict(update,mediaId=media_id,status=status))
    if finished:return 'Completed'
    reached={**entry,**update}
    if field=='progressVolumes':return f"Reading · volume {reached.get(field) or 0}"
    return f"Reading · chapter {reached.get('progress') or 0}"

def written(result):
    if result.get('error'):raise TrackingError('Hardcover: '+str(result['error'])[:160])

def hardcover(token,book_id,item):
    me=graphql('hardcover',token,'query{me{id}}')['me']
    me=me[0] if isinstance(me,list) else me
    query='''query($user:Int!,$book:Int!){
      user_books(where:{user_id:{_eq:$user},book_id:{_eq:$book}},limit:1){id status_id
        user_book_reads(where:{finished_at:{_is_null:true}},order_by:{id:desc},limit:1){id edition{pages audio_seconds}}}
      books(where:{id:{_eq:$book}}){pages audio_seconds}}'''
    variables={'user':me['id'],'book':book_id}
    data=graphql('hardcover',token,query,variables)
    done=max(0,min(1,float(item.get('done') or 0)))
    finished=done>=.95 and (item.get('files')==1 or item['kind']=='audio')
    status=3 if finished else 2
    entry=(data['user_books'] or [None])[0]
    if entry and entry['status_id']==3:return 'Already read'
    if not entry:
        # Inline whole numbers keep these to the documented shape of each mutation.
        written(graphql('hardcover',token,f'mutation{{insert_user_book(object:{{book_id:{int(book_id)},status_id:{status}}}){{id error}}}}')['insert_user_book'])
    elif entry['status_id']!=status:
        written(graphql('hardcover',token,f'mutation{{update_user_book(id:{int(entry["id"])},object:{{status_id:{status}}}){{id error}}}}')['update_user_book'])
    if finished:return 'Read'
    # A file of a multi-part title says nothing about the whole book.
    if item.get('files')!=1 and item['kind']!='audio':return 'Currently reading'
    data=graphql('hardcover',token,query,variables)
    reads=(data['user_books'] or [{}])[0].get('user_book_reads') or []
    key,field=('audio_seconds','progress_seconds') if item['kind']=='audio' else ('pages','progress_pages')
    total=(reads and (reads[0].get('edition') or {}).get(key)) or ((data.get('books') or [{}])[0] or {}).get(key)
    if reads and total:
        written(graphql('hardcover',token,f'mutation{{update_user_book_read(id:{int(reads[0]["id"])},object:{{{field}:{round(done*total)}}}){{id error}}}}')['update_user_book_read'])
        return f'Currently reading · {round(done*100)}%'
    return 'Currently reading'

STATUS={'CURRENT':'reading','REPEATING':'reading','PLANNING':'planned','COMPLETED':'completed','PAUSED':'paused','DROPPED':'paused'}

def anilist_list(token):
    user=graphql('anilist',token,'query{Viewer{id}}')['Viewer']['id']
    data=graphql('anilist',token,'''query($user:Int){MediaListCollection(userId:$user,type:MANGA,sort:UPDATED_TIME_DESC){lists{entries{
      status progress progressVolumes media{id format chapters volumes synonyms title{romaji english native} coverImage{extraLarge large} siteUrl}}}}}''',{'user':user})
    entries={}
    for group in data['MediaListCollection']['lists']:
        for entry in group['entries']:
            media=entry['media']
            chapter,volume=entry.get('progress') or 0,entry.get('progressVolumes') or 0
            unit,value,total=('Volume',volume,media.get('volumes')) if volume and not chapter else ('Chapter',chapter,media.get('chapters'))
            title=media['title']
            entries[media['id']]=dict(id=media['id'],title=title.get('english') or title.get('romaji'),
                names=[n for n in [*title.values(),*(media.get('synonyms') or [])] if n],authors=[],
                cover=(media.get('coverImage') or {}).get('extraLarge') or (media.get('coverImage') or {}).get('large') or '',url=media.get('siteUrl') or 'https://anilist.co/manga/'+str(media['id']),
                status=STATUS.get(entry['status'],'paused'),progress=f'{unit} {value}'+(f' of {total}' if total else ''),
                percent=value/total if total else None,next=value+1 if value else None,
                kinds=['ebook'] if media.get('format')=='NOVEL' else ['manga'])
    return list(entries.values())

def hardcover_list(token):
    me=graphql('hardcover',token,'query{me{id}}')['me']
    me=me[0] if isinstance(me,list) else me
    data=graphql('hardcover',token,'''query($user:Int!){user_books(where:{user_id:{_eq:$user},status_id:{_in:[1,2,3,4,5]}},order_by:{id:desc},limit:200){
      status_id user_book_reads(order_by:{id:desc},limit:1){progress_pages progress_seconds edition{pages audio_seconds}}
      book{id slug title pages audio_seconds image{url} contributions{author{name}}}}}''',{'user':me['id']})
    entries=[]
    for row in data['user_books']:
        book=row['book']
        read=(row.get('user_book_reads') or [{}])[0]
        edition=read.get('edition') or {}
        status={1:'planned',2:'reading',3:'completed'}.get(row['status_id'],'paused')
        percent,label=None,{'planned':'Want to read','reading':'Currently reading','completed':'Read','paused':'Paused'}[status]
        if status=='reading':
            seconds,pages=read.get('progress_seconds'),read.get('progress_pages')
            total=edition.get('audio_seconds') or book.get('audio_seconds') if seconds else edition.get('pages') or book.get('pages')
            position=seconds or pages
            if position and total:
                percent=min(1,position/total)
                label=f'{round(percent*100)}% listened' if seconds else f'Page {pages} of {total}'
        entries.append(dict(id=book['id'],title=book['title'],names=[book['title']],
            authors=[c['author']['name'] for c in book.get('contributions') or [] if c.get('author')][:3],
            cover=(book.get('image') or {}).get('url') or '',url='https://hardcover.app/books/'+str(book.get('slug') or ''),
            status=status,progress=label,percent=percent,next=None,kinds=['ebook','audio','comic']))
    return entries

LISTS={'anilist':anilist_list,'hardcover':hardcover_list}

def listing(user,service):
    account=read().get(user,{})
    settings=account.get('services',{}).get(service)
    if not settings:raise TrackingError(NAMES[service]+' is not connected.')
    linked={}
    for local,link in account.get('links',{}).get(service,{}).items():
        if link.get('id'):linked.setdefault(link['id'],[]).append(local)
    return [dict(e,service=service,local=linked.get(e['id'],[])) for e in LISTS[service](settings['token'])]

SYNC={'anilist':anilist,'hardcover':hardcover}
KINDS={'anilist':('manga','ebook'),'hardcover':('ebook','audio','comic')}

def clean(raw):
    if not isinstance(raw,dict):abort(400)
    item={k:str(raw.get(k) or '')[:300] for k in ('id','title','author','kind','file')}
    if not item['id'] or not item['title']:abort(400)
    try:item.update(done=float(raw.get('done') or 0),files=int(raw.get('files') or 1),fileDone=bool(raw.get('fileDone')))
    except (TypeError,ValueError):abort(400)
    return item

def sync(user,item):
    results={}
    account=read().get(user,{})
    for service,settings in account.get('services',{}).items():
        if item['kind'] not in KINDS[service] or service=='anilist' and not item.get('fileDone'):continue
        try:
            link=account.get('links',{}).get(service,{}).get(item['id'])
            # An unmatched title is searched again after a day.
            if not link or (not link['id'] and time.time()-link.get('at',0)>86400):
                canonical=item.get('anilistId') if service=='anilist' else None
                found=dict(id=canonical,title=item['title']) if canonical else match(service,settings['token'],item)
                link={'id':found['id'] if found else None,'title':found['title'] if found else '','at':time.time()}
                with lock_for_links:
                    current=read().get(user,{}).get('links',{}).get(service,{}).get(item['id'])
                    if current and current.get('manual'):
                        link=current
                    else:
                        change(user,lambda a:a.setdefault('links',{}).setdefault(service,{}).__setitem__(item['id'],link))
            state='No match found'
            if link['id']:
                token=settings['token']
                if service=='anilist':
                    with _anilist_writes[hash(token)%len(_anilist_writes)]:
                        state=SYNC[service](token,link['id'],item)
                else:
                    state=SYNC[service](token,link['id'],item)
            results[service]={'ok':bool(link['id']),'state':state,'match':link['title']}
        except TrackingError as error:results[service]={'ok':False,'state':str(error),'match':''}
    if results:
        def remember(a):
            log=a.setdefault('log',{})
            log[item['id']]=dict(title=item['title'],author=item['author'],kind=item['kind'],at=time.time(),services=results)
            for old in sorted(log,key=lambda k:log[k]['at'])[:-30]:del log[old]
        change(user,remember)
    return results

def overview(user):
    account=read().get(user,{})
    log=sorted(account.get('log',{}).items(),key=lambda x:-x[1]['at'])
    return dict(accounts={k:v.get('name') for k,v in account.get('services',{}).items()},log=[dict(v,id=k) for k,v in log])

def install(app):
    @app.post('/tracking')
    def tracking():
        d,user=request.json,profiles.request_key()
        action,service=d.get('action'),d.get('service')
        if action not in ('status','sync') and (not isinstance(service,str) or service not in URLS):abort(400)
        try:
            if action=='sync':
                item=clean(d.get('item'))
                if item['kind']=='manga':
                    import library, series, sync as progress
                    directory, _, _=library._locate(item['id'])
                    chapter=series.track_item(directory)
                    if chapter:
                        record=progress.positions(user).get(item['id'],{})
                        if record.get('done',0)<1 or not record.get('fileDone'):
                            return jsonify(results={},**overview(user))
                        queued=series.track_finished(user,directory,item['id'])
                        return jsonify(results={},queued=bool(queued),**overview(user))
                return jsonify(results=sync(user,item),**overview(user))
            if action=='list':return jsonify(entries=listing(user,service))
            if action=='connect':
                token=re.sub(r'^bearer\s+','',str(d.get('token') or '').strip(),flags=re.I)
                if not 20<=len(token)<=4000 or not token.isascii() or any(c.isspace() for c in token):
                    return jsonify(error='That does not look like a token.'),400
                account=dict(token=token,name=viewer(service,token))
                change(user,lambda a:a.setdefault('services',{}).__setitem__(service,account))
            elif action=='disconnect':
                def forget(a):
                    a.get('services',{}).pop(service,None)
                    a.get('links',{}).pop(service,None)
                    for entry in a.get('log',{}).values():entry['services'].pop(service,None)
                change(user,forget)
            elif action in ('search','link','match'):
                settings=read().get(user,{}).get('services',{}).get(service)
                item_id=str(d.get('item') or '')[:300]
                if item_id.startswith('series-'):
                    if service!='anilist':abort(400)
                    import series
                    series.locate(item_id)
                if action=='match':
                    link=read().get(user,{}).get('links',{}).get(service,{}).get(item_id)
                    return jsonify(match=dict(id=link['id'],title=link['title']) if link and link.get('id') else None,
                                   connected=bool(settings))
                if not settings:return jsonify(error=NAMES[service]+' is not connected.'),400
                if action=='search':
                    found=search(service,settings['token'],str(d.get('query') or '')[:200])
                    return jsonify(found=[{k:f[k] for k in ('id','title','detail')} for f in found])
                try:link=dict(id=int(d['id']),title=str(d.get('title') or '')[:300],at=time.time(),manual=True)
                except (KeyError,TypeError,ValueError,OverflowError):abort(400)
                if link['id']<=0:abort(400)
                if item_id.startswith('series-'):
                    found=graphql(service,settings['token'],
                                  'query($id:Int){Media(id:$id,type:MANGA){id title{english romaji native}}}',{'id':link['id']})['Media']
                    if not found:abort(400,description='Choose an AniList manga entry.')
                    link['title']=next((name for name in found['title'].values() if name),'')
                with lock_for_links:
                    change(user,lambda a:a.setdefault('links',{}).setdefault(service,{}).__setitem__(item_id,link))
            elif action!='status':abort(400)
            return jsonify(overview(user))
        except TrackingError as error:return jsonify(error=str(error)),400
        except OSError as error:
            print('tracking',type(error).__name__,error,flush=True)
            return jsonify(error='The server cannot write to /settings. Check the volume permissions.'),400
