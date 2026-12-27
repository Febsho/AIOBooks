"""Library editing and cached audio chapter inspection."""
import base64
import hashlib
import secrets
import html
import json
import math
import os
import re
import subprocess
import tempfile
import unicodedata
from functools import lru_cache
from threading import RLock
from flask import abort, jsonify, request
from urllib.parse import urlsplit
import requests
import connections
import covers
import profiles
import ratings
import streaming
from languages import AUDIO_DEMUXERS

FIELDS = ('title','subtitle','authors','narrators','series','genres','tags','description',
          'publisher','publishedYear','pages','language','isbn','asin')
LISTS = {'authors','narrators','series','genres','tags'}
_pool = profiles.Pool(4)
_edit = RLock()


def values(data):
    result = {}
    for key in FIELDS:
        value = data.get(key)
        if isinstance(value,list):
            value = ', '.join(str(x.get('name','') if isinstance(x,dict) else x) for x in value)
        if value:
            result[key] = str(value)[:12000]
    return result


@lru_cache(maxsize=4096)
def probe(path,mtime,size):
    remote = str(path).startswith(streaming.PROBE_BASE)
    raw = subprocess.check_output(['ffprobe','-v','error','-protocol_whitelist','http,tcp' if remote else 'file',
        '-format_whitelist',AUDIO_DEMUXERS,
        '-show_entries','format=duration:format_tags=title:chapter=start_time,end_time:chapter_tags=title',
        '-of','json',str(path)],timeout=60 if remote else 12,stderr=subprocess.DEVNULL)
    obj = json.loads(raw)
    duration = float(obj['format']['duration'])
    if not math.isfinite(duration) or duration<=0:raise ValueError()
    chapters = []
    for c in obj.get('chapters',[]):
        start = float(c['start_time'])
        if 0<=start<duration:
            chapters.append(dict(start=start,title=c.get('tags',{}).get('title','')))
    chapters.sort(key=lambda c:c['start'])
    if not chapters or chapters[0]['start']>0:
        chapters.insert(0,dict(start=0,title=obj['format'].get('tags',{}).get('title','')))
    return dict(duration=duration,chapters=chapters)


def probe_file(path):
    """Duration and chapters of a library file, whether it is on disk or streamed."""
    found = streaming.entry(path.parent, path.name) if not path.exists() else None
    if not found:
        st = path.stat()
        return probe(path, st.st_mtime_ns, st.st_size)
    if not found[1].get('probe'):
        result = probe.__wrapped__(streaming.probe_url(*found), 0, 0)
        streaming.remember(path.parent, path.name, 'probe', result)
        return result
    return found[1]['probe']


def audible(query,region,author=''):
    params=dict(num_results=10,image_sizes='1024,500',response_groups='contributors,product_desc,series,product_attrs,category_ladders,media')
    searches=[dict(title=query)]
    if author:searches.insert(0,dict(title=query,author=author))
    searches.append(dict(keywords=(query+' '+author).strip()))
    products={}
    for search in searches:
        data=ratings.request_json('https://api.audible.'+region+'/1.0/catalog/products',dict(params,**search))
        for p in data.get('products',[]):
            products.setdefault(p.get('asin') or p.get('title'),p)
        if len(products)>=10:break
    for p in products.values():
        images = p.get('product_images') or {}
        genres = [g['name'] for ladder in p.get('category_ladders') or []
                  for g in ladder.get('ladder',[]) if g.get('name')]
        yield dict(title=p.get('title'),subtitle=p.get('subtitle'),authors=p.get('authors'),
                   narrators=p.get('narrators'),genres=list(dict.fromkeys(genres)),
                   publisher=p.get('publisher_name'),publishedYear=(p.get('release_date') or '')[:4],
                   asin=p.get('asin'),series=[x.get('title','') for x in p.get('series') or []],
                   language=p.get('language'),cover=images.get('1024') or images.get('500'),
                   description=html.unescape(re.sub('<[^>]+>',' ',p.get('publisher_summary') or '')))


def lookup(provider,q,author=''):
    if provider in ('Audible','Audible DE'):
        yield from audible(q,'com' if provider=='Audible' else 'de',author)
    elif provider=='Open Library':
        data=ratings.request_json('https://openlibrary.org/search.json',dict(q=q,limit=10,
            fields='title,subtitle,author_name,first_publish_year,number_of_pages_median,subject,cover_i,series'))
        for p in data.get('docs',[]):
            yield dict(title=p.get('title'),authors=p.get('author_name'),subtitle=p.get('subtitle'),
                       publishedYear=p.get('first_publish_year'),pages=p.get('number_of_pages_median'),
                       genres=(p.get('subject') or [])[:25],series=p.get('series'),
                       cover=f"https://covers.openlibrary.org/b/id/{p['cover_i']}-L.jpg" if p.get('cover_i') else '')
    elif provider in ('Apple Books','AniList'):
        import catalog
        for b in catalog.search(q,'audio' if provider=='Apple Books' else 'manga','en')[:10]:
            yield dict(title=b['title'],authors=b.get('author'),publishedYear=b.get('year'),
                       genres=b.get('subjects'),description=b.get('description'),cover=b.get('cover'))
    else:abort(400)


def _words(value):
    value=str(value or '').casefold().replace('ä','ae').replace('ö','oe').replace('ü','ue').replace('ß','ss')
    return re.findall('[a-z0-9]+',unicodedata.normalize('NFKD',value).encode('ascii','ignore').decode())


def _core(title):
    """Drop edition noise such as brackets, so only the work title is compared."""
    return _words(re.sub(r'[\(\[\{].*?[\)\]\}]|\b(un)?abridged\b|\b(un)?gek(ü|ue)rzte?\b',' ',str(title or ''),flags=re.I))


def relevance(row,query,author=''):
    """0..1 score of how well a catalog row describes the requested work."""
    wanted=_core(query)
    title=_core(row.get('title'))
    if not wanted or not title:return 0
    names=[x.get('name','') if isinstance(x,dict) else x for x in
           (row['authors'] if isinstance(row.get('authors'),list) else [row.get('authors')])]
    mine,theirs=set(_words(author)),set(_words(' '.join(str(n or '') for n in names)))
    extra=_words(row.get('subtitle'))+[w for s in (row.get('series') or []) for w in _words(s)]
    # "Dune – Der Wüstenplanet" may be listed under either half of its name.
    parts=[_core(p) for p in re.split(r'\s[–—-]\s|:',str(query)) if _core(p)]
    best=0
    for part in [wanted,*parts]:
        a,b=set(part),set(title)
        score=len(a&b)/len(a|b)
        if part==title:score=1 if part==wanted else .9
        elif a and a<=b|set(extra):score=max(score,.6)
        best=max(best,score)
    covered=len(set(wanted)&(set(title)|set(extra)))/len(set(wanted))
    score=.65*best+.15*covered
    if mine and theirs:score+=.2 if mine&theirs else -.3
    return max(0,min(1,score))


def _german(text):
    return bool(re.search(r'[äöüß]|\b(der|die|das|und|ein|eine)\b',str(text).casefold()))


def search_auto(query,author,kind,language):
    """Audible first (matching region first); other catalogs only when it has nothing convincing.
    A profile may set its own order of catalogs."""
    import metadata_prefs
    custom=None if kind=='manga' else metadata_prefs.custom(kind,'lookup')
    language=language or metadata_prefs.value(kind,'language') or ''
    if kind=='manga':order=['AniList']
    elif custom is not None:order=list(custom)
    else:
        german=str(language).casefold()[:2] in ('de','ge') or _german(query)
        order=['Audible DE','Audible'] if german else ['Audible','Audible DE']
        order+=['Open Library']
    found=[]
    for provider in order:
        if custom is None and provider=='Open Library' and any(r[0]>=.6 for r in found):break
        # A chosen order: the first catalog with a sure match settles it.
        if custom is not None and any(r[0]>=.82 for r in found):break
        try:
            for position,row in enumerate(lookup(provider,query,author)):
                score=relevance(row,query,author)
                wanted={'de':'german','en':'english'}.get(str(language).casefold()[:2])
                if wanted and row.get('language'):
                    score+=.08 if str(row['language']).casefold() in (wanted,wanted[:2]) else -.08
                score-=.002*position+.04*order.index(provider)
                found.append((score,provider,row))
        except Exception:
            if kind=='manga':raise
    found.sort(key=lambda r:-r[0])
    return found[:12]


def enrich(directory, language=''):
    """Fill in what a new download lacks from the best matching catalog entry. No sure match, no change."""
    try:
        import library
        files, cover = library._find_files(directory)
        metadata = library._metadata(directory)
        if not files or metadata.get('chapterSeries'):
            return False
        kind = library._kind(directory.name, files, metadata)
        if kind not in ('audio', 'ebook', 'comic'):
            return False
        book = cover_book(directory, metadata, kind)
        title, author = book['title'], str(book['author'] or '').split(',')[0]
        matches = search_auto(title[:180], author[:80], kind, language or metadata.get('language') or '')
        if not matches or matches[0][0] < .82 or _core(matches[0][2].get('title')) != _core(title) and not author:
            return False
        row = matches[0][2]
        data = dict(metadata)
        for key, value in values(row).items():
            if value and key not in ('title', 'authors') and not data.get(key):
                data[key] = [x.strip() for x in value.split(',') if x.strip()] if key in LISTS else value
        if data != metadata:
            atomic(directory / 'metadata.json', json.dumps(data, ensure_ascii=False, indent=2).encode())
        url = row.get('cover') or ''
        if not cover and url.startswith('https://') and library.own_cover(directory, kind)[1] < covers.GOOD:
            image = provider_image(url)
            if image.startswith((b'\xff\xd8\xff', b'\x89PNG\r\n\x1a\n')) and len(image) <= 5 << 20:
                target = directory / ('cover.jpg' if image.startswith(b'\xff') else 'cover.png')
                atomic(target, image)
                atomic(directory / '.aio-cover', target.name.encode())
        return True
    except Exception as error:
        print('metadata', type(error).__name__, flush=True)
        return False


def catalog_host(url):
    try:
        parts=urlsplit(url)
        host=parts.hostname or ''
        return (parts.scheme=='https' and parts.port in (443,None) and parts.username is None and
                (host in ('archive.org','covers.openlibrary.org','m.media-amazon.com','s4.anilist.co','s.anilist.co','assets.hardcover.app','books.google.com','books.googleusercontent.com','uploads.mangadex.org')
                 or host.endswith(('.mzstatic.com','.archive.org'))))
    except ValueError:
        return False


def provider_image(url):
    return covers.image(url)


def private_item_path(item_id, suffix):
    folder = profiles.connections_file(profiles.key()).with_suffix('.library')
    return folder / (item_id + suffix)


def private_path(directory, suffix):
    from library import _item_id
    return private_item_path(_item_id(directory), suffix)


def manual_cover(directory):
    path = private_path(directory, '.cover')
    if not path.is_symlink() and path.is_file():
        return path
    return None


def cover_book(directory, metadata, kind):
    from library import _title_from_folder
    title, author = _title_from_folder(directory.name)
    fields = values(metadata)
    return dict(title=fields.get('title', title), author=fields.get('authors', author),
                kind=kind, isbn=metadata.get('isbn'), language=metadata.get('language'))


def cover_response(path):
    from flask import send_file
    with path.open('rb') as handle:
        header = handle.read(16)
    from library import _mime
    response=send_file(path, mimetype=_mime(header), conditional=True, max_age=0)
    response.headers['Cache-Control']='private, no-cache'
    return response


def atomic(path,content):
    with tempfile.NamedTemporaryFile(dir=path.parent,delete=False) as out:
        out.write(content)
    try:
        os.chmod(out.name,0o644)
        os.replace(out.name,path)
    finally:
        if os.path.exists(out.name):os.unlink(out.name)


def install(app,sessions,lib):
    @app.get('/timeline/<item_id>')
    def timeline(item_id):
        lib._authenticated(sessions)
        directory,files,_=lib._locate(item_id)
        def inspect(i):
            if files[i][1] not in lib._AUDIO:return None
            path,ext=lib._file(directory,files,i)
            try:
                return probe_file(path)
            except (OSError,ValueError,KeyError,RuntimeError,subprocess.SubprocessError):return None
        return jsonify(tracks=list(_pool.map(inspect,range(len(files)))))

    @app.post('/library/<item_id>/metadata')
    def metadata(item_id):
        user=lib._authenticated(sessions)
        directory,files,_=lib._locate(item_id)
        d=request.json
        original=directory/'metadata.json'
        overlay=private_path(directory, '.json')
        path=overlay if len(profiles.owners(directory))>1 or overlay.exists() else original
        if d.get('action')=='lookup':
            try:
                rows=[]
                query=str(d['query'])[:180]
                local=lib._metadata(directory)
                inferred=lib._title_from_folder(directory.name)[1]
                known=local.get('authors') or local.get('author') or inferred
                author=', '.join(str(a) for a in known) if isinstance(known,list) else str(known or '')
                author=author.split(',')[0][:80]
                if d['provider']=='Auto':
                    kind=d.get('kind') if d.get('kind') in ('audio','ebook','comic','manga') else 'audio'
                    matches=search_auto(query,author,kind,local.get('language') or '')
                else:
                    matches=[(relevance(b,query,author),d['provider'],b) for b in lookup(d['provider'],query,author)]
                    matches.sort(key=lambda m:-m[0])
                for _,provider,b in matches:
                    url=b.get('cover') or ''
                    rows.append(dict(values=values(b),cover=url if url.startswith('https://') else '',provider=provider))
                user.setdefault('editorCovers',{})[item_id]=[r['cover'] for r in rows]
                return jsonify(rows=rows)
            except Exception:return jsonify(error='Provider unavailable. Try another source.'),502
        if d.get('action')!='save':return jsonify(values=values(lib._metadata(directory)))
        changes=d.get('changes')
        if not isinstance(changes,dict) or any(k not in FIELDS or not isinstance(v,str) or len(v)>12000 for k,v in changes.items()):abort(400)
        image=None
        if d.get('cover'):
            local=isinstance(d['cover'],str) and d['cover'].startswith('data:image/jpeg;base64,')
            if not local and d['cover'] not in user.get('editorCovers',{}).get(item_id,[]):abort(400)
            try:
                image=base64.b64decode(d['cover'].split(',',1)[1],validate=True) if local else provider_image(d['cover'])
                if len(image)>5<<20:raise ValueError()
                if not image.startswith((b'\xff\xd8\xff',b'\x89PNG\r\n\x1a\n')):raise ValueError()
            except Exception:return jsonify(error='Cover unavailable. Choose a JPEG or PNG from another match.'),400
        with _edit:
            if path.is_symlink():abort(400)
            data=lib._metadata(directory)
            if path.exists() and not data and (path.stat().st_size>1048576 or path.read_bytes().strip()!=b'{}'):
                return jsonify(error='Existing metadata cannot be read safely.'),409
            for key,v in changes.items():
                if key in LISTS:v=[x.strip() for x in v.split(',') if x.strip()]
                if v:data[key]=v
                else:data.pop(key,None)
            if path == overlay:
                path.parent.mkdir(parents=True, exist_ok=True)
            if image:
                if path == overlay or manual_cover(directory):
                    target = private_path(directory, '.cover')
                    target.parent.mkdir(parents=True, exist_ok=True)
                    atomic(target, image)
                else:
                    target = directory / ('cover.jpg' if image.startswith(b'\xff') else 'cover.png')
                    atomic(target, image)
                    atomic(directory/'.aio-cover', target.name.encode())
            atomic(path,json.dumps(data,ensure_ascii=False,indent=2).encode())
            if image and getattr(request, 'profile', None) and lib._kind(directory.name,files,data)=='manga':
                from series import cover_page
                cover_page(request.profile, item_id, {})
        return jsonify(ok=True)

    @app.post('/library/<item_id>/covers')
    def cover_choices(item_id):
        user=lib._authenticated(sessions)
        directory, files, _=lib._locate(item_id)
        metadata=lib._metadata(directory)
        kind=lib._kind(directory.name,files,metadata)
        book=metadata.get('chapterSeries') or cover_book(directory,metadata,kind)

        def clear_page():
            if getattr(request, 'profile', None) and kind=='manga':
                from series import cover_page
                cover_page(request.profile, item_id, {})

        return cover_action(user,item_id,book,'/library/'+item_id,'/media/'+item_id+'/cover',clear_page)

    @app.get('/library/<item_id>/covers/<candidate>')
    def cover_candidate(item_id,candidate):
        user=lib._authenticated(sessions)
        lib._locate(item_id)
        return preview_candidate(user,item_id,candidate)


def candidate_image(user,item_id,candidate):
    if not isinstance(candidate,str):
        abort(400)
    choice=user.get('coverChoices',{}).get(item_id,{}).get(candidate)
    if not choice:
        abort(404)
    url, digest=choice
    image=provider_image(url)
    covers.dimensions(image)
    if hashlib.sha256(image).hexdigest()!=digest:
        raise ValueError('The cover has changed. Search again.')
    return image


def preview_candidate(user,item_id,candidate):
    from flask import Response
    from library import _mime
    try:
        image=candidate_image(user,item_id,candidate)
    except (OSError,ValueError,RuntimeError,connections.urllib3.exceptions.HTTPError):
        abort(404)
    return Response(image,mimetype=_mime(image),headers={'Cache-Control':'private, no-store'})


def cover_action(user,item_id,book,endpoint,cover_url,after_choose=None):
    data=request.json
    action=data.get('action','search')
    key=private_item_path(item_id,'.cover')
    if action=='reset':
        key.unlink(missing_ok=True)
        return jsonify(ok=True,cover=cover_url)
    if action=='choose':
        try:
            image=candidate_image(user,item_id,data.get('candidate'))
            key.parent.mkdir(parents=True,exist_ok=True)
            atomic(key,image)
            if after_choose:
                after_choose()
        except (OSError,ValueError,RuntimeError,connections.urllib3.exceptions.HTTPError):
            return jsonify(error='That cover is unavailable. Try another match.'),502
        return jsonify(ok=True,cover=cover_url)
    if action!='search':
        abort(400)
    ranked=covers.ranked(book)
    if ranked is None:
        return jsonify(status='searching',candidates=[]),202,{'Retry-After':'2'}
    choices=user.setdefault('coverChoices',{})
    if item_id not in choices and len(choices)>=12:
        choices.pop(next(iter(choices)))
    chosen=choices[item_id]={}
    rows=[]
    for row,image in ranked:
        token=secrets.token_urlsafe(16)
        chosen[token]=(row['url'],hashlib.sha256(image).hexdigest())
        rows.append(dict(id=token,provider=row['provider'],width=row['width'],height=row['height'],
                         cover=endpoint+'/covers/'+token))
    return jsonify(candidates=rows)
