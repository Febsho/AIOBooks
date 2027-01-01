from flask import Flask,g,request,send_file,send_from_directory,jsonify,abort,redirect
from werkzeug.exceptions import HTTPException
import covers
import chapters
import series
from urllib.parse import urlsplit,urlencode
import connections,languages,orbit,catalog,matching,ratings,library_tools,sync,searching,streaming,releases,folders,titles
import server
import torrentstream
import telemetry
import profiles
import metadata_prefs
import release_prefs
import userconfig
import requests,providers as p,os,hashlib,base64,time,secrets,re,shutil,tempfile,json,html,socket,zipfile,qbt
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
from collections import Counter
app=Flask(__name__)
app.config['MAX_CONTENT_LENGTH']=65536
import signins
import portal
import jellyfin
from functools import lru_cache
sessions=signins.Sessions()
import itertools,threading,contextvars
gate=threading.RLock()
history=Path('/settings/jobs.json')
jobs=json.loads(history.read_text()) if history.exists() else {}
for path in (Path('/local').iterdir() if not history.exists() and Path('/local').is_dir() else []):
    if path.name.startswith('.') or path.is_symlink() or not path.is_dir():continue
    if any(v.get('ino')==path.stat().st_ino for v in jobs.values()):continue
    key='local-'+str(path.stat().st_ino)
    jobs[key]=dict(id=key,active=False,committed=True,ino=path.stat().st_ino,title=path.name,kind='ebook' if path.name.endswith('[E-Book]') else 'audio',status='Saved',detail='Saved locally',progress=100)
# Only translate application-generated history labels, never file paths.
_legacy_jobs={
    "Gespeichert": "Saved",
    "Lokal gespeichert": "Saved locally",
    "Audiobookshelf wird aktualisiert": "Updating Audiobookshelf",
    "Download läuft": "Downloading",
    "Quelle wird verbunden": "Connecting to source",
    "Dateien werden geprüft": "Checking files",
    "In die Bibliothek kopieren": "Copying to library",
    "Bestätigung des Scans steht aus": "Awaiting scan confirmation",
    "Warte auf Download": "Waiting for download",
    "Warteschlange": "Queued",
    "Abgebrochen": "Canceled",
    "Download gestoppt": "Download stopped",
    "Fehler": "Error",
    "Import fehlgeschlagen": "Import failed",
    "Wird abgebrochen": "Canceling",
    "Import abgeschlossen": "Import complete",
    "In Audiobookshelf verfügbar": "Available in Audiobookshelf",
    "Import wird abgeschlossen": "Finishing import"
}
for _job in jobs.values():
    for _field in ('status','detail'):
        if _job.get(_field) in _legacy_jobs:_job[_field]=_legacy_jobs[_job[_field]]

def after_restart(j):
    """What a restart leaves of a job. An unfinished one cannot continue."""
    if not j.get('active'):return j
    if j.get('committed'):return dict(j,active=False,status='Saved',progress=100,detail='Available in My Library')
    if j.get('cancel'):return dict(j,active=False,status='Canceled',progress=0,detail='Download stopped')
    return dict(j,active=False,status='Error',progress=0,detail='Interrupted by a server restart')

def persist():
    with gate:
        tmp=history.with_suffix('.tmp')
        tmp.write_text(json.dumps({k:after_restart(v) for k,v in jobs.items()}))
        tmp.replace(history)

def persist_started():
    """Note running work. It goes on even when it cannot be noted."""
    try:persist()
    except OSError as error:print('jobs',type(error).__name__,flush=True)

def leftovers():
    """Folders of work that a restart cut off. A .delete- folder may still hold a title, so it stays."""
    found=[]
    def look(root,pattern):
        try:
            if Path(root).is_symlink():return
            with os.scandir(root) as scan:
                found.extend(Path(e.path) for e in scan if re.fullmatch(pattern,e.name) and e.is_dir(follow_symlinks=False))
        except OSError:pass
    try:look(server.download_dir(),r'\.aio-(?:job|work)-[a-z0-9_]{8}')
    except (OSError,ValueError):pass
    profile_roots=[]
    try:profile_roots=[x for x in library.ROOT.iterdir() if re.fullmatch(r'\.profile-[0-9a-f]{64}',x.name)]
    except OSError:pass
    for root in [library.ROOT,*profile_roots]:look(root,r'\.import-[0-9a-f]{16}|\.deleted-[0-9a-f]{24}')
    return found

def norm(t):
    return ' '.join(matching.words(t))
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
        matches.append((score,x,coverage))
    if any(row[2]==1 for row in matches):matches=[row for row in matches if row[2]>=.75]
    return [row[1] for row in sorted(matches,key=lambda item:-item[0])]

pool=ThreadPoolExecutor(8)
worker=profiles.Pool(1)
# Preparing a stream takes seconds and must not wait behind a long download.
stream_worker=profiles.Pool(4)
torrent_workers={}
def torrent_worker(key):
    """Torrents can wait for days, so every profile has its own places."""
    with gate:
        if key not in torrent_workers:torrent_workers[key]=profiles.Pool(4)
        return torrent_workers[key]
def page(name):
    response=send_file(name,conditional=False)
    response.headers['Cache-Control']='no-store'
    return response

@app.get('/')
def home():
    # Shortcuts of installed web apps from before the start page.
    if 'action' in request.args:return redirect('/app?'+urlencode(list(request.args.items(multi=True))))
    return page('portal.html')

@app.get('/app')
def web_app():
    return page('index.html')
_PWA_FILES = ('manifest.webmanifest', 'sw.js', 'icon-192.png', 'icon-512.png', 'apple-touch-icon.png')

def pwa_asset():
    name = request.path.rsplit('/', 1)[-1]
    mimetype = {'manifest.webmanifest':'application/manifest+json', 'sw.js':'text/javascript'}.get(name)
    return send_from_directory(app.static_folder, name, mimetype=mimetype, max_age=0)

for _asset in _PWA_FILES:
    app.add_url_rule('/'+_asset, view_func=pwa_asset)

def same_origin():
    origin=request.headers.get('Origin')
    if origin is None:return True
    host=os.getenv('AIOBOOKS_HOSTNAME')
    return origin in ('https://'+request.host, 'http://'+request.host) or bool(host) and origin=='https://'+host
@app.errorhandler(HTTPException)
def http_error(error):
    if request.method != 'POST' or not error.code or error.code < 400:
        return error
    response = error.get_response()
    response.set_data(app.json.dumps(dict(error=error.description)))
    response.content_type = 'application/json'
    return response


def string_field(data, key, default=None):
    value = data.get(key, default)
    if value is not None and not isinstance(value, str):
        abort(400, description=f'{key} must be a string.')
    return value


def signed_session(sid, app_ok=False):
    signed = sessions.get(sid) if sid else None
    if not signed or signed['until'] <= time.time():
        return None
    accounts = server.users()
    user = signed.get('account', signed.get('username'))
    # A sign-in with the app password is only good for the Jellyfin routes.
    if signed.get('app') and not (app_ok and signed['app'] == portal.mark(user)):
        return None
    name = server.identities(accounts).get(user)
    if name is not None:
        if server.generation(accounts[name]) != signed.get('generation', ''):
            return None
    elif signed.get('external') or signed.get('legacy'):
        state = profiles.state()
        if (user not in state.get('admins', []) or user in state.get('retired', [])
                or server.find_name(user, accounts)):
            return None
    elif 'account' in signed:
        return None
    return signed, user, name or signed.get('username','')


@app.before_request
def check():
    token = jellyfin.header_token()
    sid = token or request.cookies.get('sid', '')
    signed = signed_session(sid, bool(token) and (request.endpoint or '').startswith('jellyfin.'))
    if token and (not signed or not signed[0].get('jellyfin')):
        signed = None
    request.jellyfin_token = bool(token and signed)
    request.sid = sid
    request.user, request.profile, request.username = signed or (None, profiles.NOBODY, None)
    request.profile_context = profiles.current.set(request.profile)
    if request.method in ('GET', 'HEAD'):
        return
    if request.endpoint and request.endpoint.startswith('jellyfin.'):
        if request.cookies.get('sid') and not same_origin(): abort(403)
        return
    if request.jellyfin_token:
        if request.cookies.get('sid') and not same_origin(): abort(403)
        if not request.is_json: abort(403)
        if not isinstance(request.json, dict): abort(400)
        return
    if request.path=='/seed/upload':
        if not signed:return jsonify(error='Please sign in',setup=not server.users()),401
        if request.mimetype!='multipart/form-data' or not same_origin():abort(403)
        return
    if not request.is_json or not same_origin():
        abort(403)
    if not isinstance(request.json, dict):
        abort(400)
    if request.path not in ('/login', '/setup', '/register') and not signed:
        return jsonify(error='Please sign in', setup=not server.users()), 401
    if request.path == '/server' and request.json.get('action') in ('password', 'rename'):
        if not auth_limits.allow('account', [(request.profile, 10)], 300):
            return rate_limited()


def avatar_file(account):
    return profiles.FOLDER/(hashlib.sha256(('avatar\0'+account).encode()).hexdigest()[:32]+'.avatar')


@app.post('/profile/avatar')
def profile_avatar():
    """Everyone's own picture: read it, replace it with a small JPEG or PNG, or remove it."""
    path=avatar_file(request.user['account']);action=request.json.get('action')
    if action=='set':
        try:image=base64.b64decode(request.json.get('image') or '',validate=True)
        except (ValueError,TypeError):image=b''
        if not image.startswith((b'\xff\xd8\xff',b'\x89PNG\r\n\x1a\n')) or len(image)>45000:
            return jsonify(error='Choose a JPEG or PNG picture.'),400
        path.parent.mkdir(parents=True,exist_ok=True)
        part=path.with_suffix('.part');part.write_bytes(image);part.replace(path)
    elif action=='clear':path.unlink(missing_ok=True)
    try:image=base64.b64encode(path.read_bytes()).decode()
    except FileNotFoundError:image=''
    return jsonify(image=image)


@app.teardown_request
def reset_profile(error):
    if hasattr(request, 'profile_context'):
        profiles.current.reset(request.profile_context)


def start_session(username, row=None, auth=None):
    for key, value in list(sessions.items()):
        if value['until'] < time.time():
            sessions.pop(key, None)
    user = server.identity(username, row)
    sid = secrets.token_urlsafe(32)
    sessions[sid] = dict(username=username, account=user, generation=server.generation(row), external=bool(auth),
                         token='', until=time.time()+signins.LIFETIME, books=[], results={})
    jelly_login = request.endpoint == 'jellyfin.authenticate'
    if jelly_login:
        sessions[sid]['jellyfin'] = True
    sessions.remember(sid)
    telemetry.record('signin', profile=user, outcome='ok', source='jellyfin' if jelly_login else '')
    if auth:
        sync.signed_in(user, *auth)
    host = profiles.is_host(user)
    response = jsonify(username=username, profileKey=user, host=host,
                       pendingCount=len(server.pending()) if host else 0)
    if jelly_login:
        request.profile, request.username = user, username
        context = profiles.current.set(user)
        try:
            response = jsonify(**response.get_json(), User=jellyfin.user(), AccessToken=sid,
                               ServerId=jellyfin.SERVER_ID,
                               SessionInfo=dict(Id=jellyfin.guid('session:'+sid), UserId=jellyfin.user_id(),
                                                UserName=username, ServerId=jellyfin.SERVER_ID))
        finally:
            profiles.current.reset(context)
    kept = [sid]
    for other, _, key, _ in browser_sessions():
        if key == user:
            sessions.pop(other, None)
        elif not profiles.is_host(user) and profiles.is_host(key):
            sessions.pop(other, None)
        else:
            kept.insert(-1, other)
    set_session_cookie(response, 'sid', sid)
    if len(kept) > 1:
        set_session_cookie(response, 'sids', '.'.join(kept[-8:]))
    elif request.cookies.get('sids'):
        response.delete_cookie('sids')
    return response


@app.after_request
def renew_cookie(response):
    if request.path == '/session' and response.status_code == 200 and request.sid:
        set_session_cookie(response, 'sid', request.sid)
    # Routes that chose their own caching (covers, artwork) keep it.
    sensitive = request.path in ('/Users/AuthenticateByName', '/setup', '/login', '/register', '/session')
    if sensitive or (getattr(request, 'user', None) and 'Cache-Control' not in response.headers):
        response.headers['Cache-Control'] = 'private, no-store'
    return response


def set_session_cookie(res, name, value):
    res.set_cookie(name, value, secure=not request.headers.get('Origin', '').startswith('http://'),
                   httponly=True, samesite='Strict', max_age=signins.LIFETIME)


def browser_sessions():
    listed = request.cookies.get('sids', '').split('.')[-8:] + [request.sid]
    for sid in dict.fromkeys(listed):
        found = signed_session(sid)
        if found:
            yield sid, *found


class AuthLimits:
    def __init__(self):
        self.lock = threading.Lock()
        self.windows = {}

    def allow(self, action, limits, duration):
        now = time.monotonic()
        with self.lock:
            for key, (until, _) in list(self.windows.items()):
                if until <= now:
                    del self.windows[key]
            keys = [((action, i, value), maximum) for i, (value, maximum) in enumerate(limits)]
            if len(self.windows) + sum(key not in self.windows for key, _ in keys) > 4096:
                return False
            if any(self.windows.get(key, (0, 0))[1] >= maximum for key, maximum in keys):
                return False
            for key, _ in keys:
                until, count = self.windows.get(key, (now + duration, 0))
                self.windows[key] = until, count + 1
        return True

    def passed(self, action, index, value):
        with self.lock:
            self.windows.pop((action, index, value), None)


auth_limits = AuthLimits()
auth_work = threading.BoundedSemaphore(4)


def rate_limited():
    return jsonify(error='Too many attempts. Wait a few minutes.'), 429, {'Retry-After': '300'}


@app.post('/setup')
def setup():
    d = request.json
    if not auth_limits.allow('setup', [(request.remote_addr, 10), ('all', 30)], 300):
        return rate_limited()
    with server.lock:
        if server.users():
            return jsonify(error='Setup is already done. Sign in.'), 409
        code = str(d.get('code', '')).strip().encode()
        if not secrets.compare_digest(code, server.setup_code.encode()):
            return jsonify(error='Wrong setup code. It is printed in the server log.'), 403
        try:
            server.add_user(d.get('username'), d.get('password'))
        except ValueError as error:
            return jsonify(error=str(error)), 400
        except OSError:
            return jsonify(error='Setup cannot write to the settings volume.'), 503
        return start_session(d['username'], server.users()[d['username']])


@app.post('/register')
def register():
    if not auth_limits.allow('register', [(request.remote_addr, 5), ('all', 60)], 300) or not auth_work.acquire(False):
        return rate_limited()
    try:
        try:
            server.register(request.json.get('username'), request.json.get('password'))
        except ValueError as error:
            return jsonify(error=str(error)), 400
        except OverflowError as error:
            return jsonify(error=str(error)), 503, {'Retry-After': '300'}
        except OSError:
            return jsonify(error='Registration is unavailable. Try again later.'), 503
        return jsonify(ok=True, status='pending'), 202
    finally:
        auth_work.release()


@app.post('/login')
def login():
    d = request.json
    if request.endpoint == 'jellyfin.authenticate':
        if not same_origin(): abort(403)
        d = dict(username=d.get('Username'), password=d.get('Pw'))
    username, password = string_field(d, 'username'), string_field(d, 'password')
    if not username or not password or len(username) > 64 or len(password) > 200:
        abort(400, description='Enter your username and password.')
    key = username.casefold()
    if not auth_limits.allow('login', [(request.remote_addr, 50), (key, 10), ('all', 240)], 300) or not auth_work.acquire(False):
        return rate_limited()
    try:
        accounts = server.users()
        name = server.find_name(username, accounts)
        pending = server.pending(accounts) if name is None else {}
        waiting = server.find_name(username, pending)
        row = accounts.get(name) if name is not None else pending.get(waiting)
        if server.password_matches(row, password):
            if waiting is not None:
                auth_limits.passed('login', 1, key)
                return jsonify(error='Your registration is awaiting host approval.', status='pending'), 403
            with server.lock:
                if server.users().get(name) == row:
                    auth_limits.passed('login', 1, key)
                    return start_session(name, row)
        # Keep existing Audiobookshelf sign-ins for previously connected accounts.
        external = server.find_name(username, profiles.state().get('admins', []))
        if (row is None and external and external not in server.identities(accounts)
                and external not in profiles.state().get('retired', [])):
            auth = external_password(external, password)
            with server.lock:
                if (auth and external not in server.identities()
                        and external not in profiles.state().get('retired', [])
                        and not server.find_name(external, server.users()) and not server.find_name(external, server.pending())):
                    auth_limits.passed('login', 1, key)
                    return start_session(external, auth=auth)
        return jsonify(error='Wrong username or password'), 401
    finally:
        auth_work.release()


def external_password(username, password):
    url = server.get()['abs_url']
    if not url:
        return None
    try:
        response = requests.post(url+'/login', json={'username': username, 'password': password}, timeout=12, allow_redirects=False)
        found = response.json().get('user', {}) if response.ok else {}
        if found.get('username') == username and found.get('type') in ('root', 'admin'):
            token = found.get('token') or found.get('accessToken')
            if isinstance(token,str) and token:
                return url, token
    except (requests.RequestException, ValueError, AttributeError):
        return None


@app.post('/session')
def session():
    host = profiles.is_host()
    names = {name for _, _, _, name in browser_sessions()} if host else set()
    accounts = server.users() if host else {}
    waiting = 0
    if host:
        try:
            waiting = len(server.pending(accounts))
        except (OSError, ValueError, AttributeError) as error:
            print('session', type(error).__name__, flush=True)
    return jsonify(username=request.username, profileKey=request.profile, host=host,
                   profiles=[dict(name=n, signedIn=n in names) for n in sorted(names | accounts.keys())],
                   pendingCount=waiting)


@app.post('/switch')
def switch():
    if not profiles.is_host():
        return jsonify(error='Sign in to the other account with its password.'), 403
    name = request.json.get('username')
    found = next(((s, key) for s, _, key, n in browser_sessions() if n == name), None)
    if not found:
        return jsonify(error='Enter the password of this profile.'), 409
    sid, user = found
    res = jsonify(username=name, profileKey=user)
    set_session_cookie(res, 'sid', sid)
    if user != request.profile:
        sessions.pop(request.sid, None)
        res.delete_cookie('sids')
    return res


@app.post('/logout')
def logout():
    sessions.pop(request.sid, None)
    response = jsonify(ok=True)
    response.delete_cookie('sid')
    kept = '.'.join(s for s, _, _, _ in browser_sessions())
    if kept:
        set_session_cookie(response, 'sids', kept)
    else:
        response.delete_cookie('sids')
    return response
picks_db=Path('/settings/discover.sqlite3')

@app.post('/recommendations')
def recommendations():
    from contextlib import closing
    import sqlite3
    d=request.json
    kind=d.get('kind')
    if kind not in ('audio','ebook','comic','manga'):abort(400)
    username=request.profile
    prompt=d.get('prompt')
    book=d.get('id')
    if 'prompt' in d:
        if prompt not in ('favorite','surprise','escape','starter'):abort(400)
        if book is not None:
            if not isinstance(book,str) or request.user.get('catalog',{}).get(book,{}).get('kind')!=kind:
                return jsonify(error='Please reload the catalog.'),409
    try:
        with closing(sqlite3.connect(picks_db)) as db,db:
            db.execute('CREATE TABLE IF NOT EXISTS picks (kind TEXT, prompt TEXT, user TEXT, book TEXT, PRIMARY KEY(kind,prompt,user))')
            if prompt:
                if book is None:
                    db.execute('DELETE FROM picks WHERE kind=? AND prompt=? AND user=?',(kind,prompt,username))
                else:
                    db.execute('INSERT OR REPLACE INTO picks VALUES (?,?,?,?)',(kind,prompt,username,book))
            rows=db.execute('SELECT prompt,book,count(*),1 FROM picks WHERE user=? AND kind=? GROUP BY prompt,book ORDER BY count(*) DESC',(username,kind))
            return jsonify(picks=[dict(prompt=q,id=b,count=n,mine=bool(m)) for q,b,n,m in rows])
    except sqlite3.Error:
        return jsonify(error='Recommendations unavailable. Check the settings volume.'),503

def ebookmeta(q,lang):
    r=requests.get('https://openlibrary.org/search.json',params=dict(q=q,limit=12,fields='title,author_name,cover_i,first_publish_year',lang=lang or 'de'),timeout=12)
    return [dict(kind='ebook',title=x['title'],author=', '.join(x.get('author_name',[])[:3]),cover='https://covers.openlibrary.org/b/id/'+str(x['cover_i'])+'-M.jpg' if x.get('cover_i') else '',description=str(x.get('first_publish_year',''))) for x in r.json()['docs'] if 'title' in x]
def metadata(q,lang):
    r=requests.get('https://itunes.apple.com/search',params=dict(term=q,media='audiobook',country='US' if lang=='en' else 'DE',limit=12),timeout=10)
    return [dict(kind='audio',title=x['collectionName'],author=x['artistName'],cover=x.get('artworkUrl100','').replace('100x100','800x800'),description=html.unescape(re.sub('<[^>]+>',' ',x.get('description','')))[:3000]) for x in r.json()['results'] if x.get('collectionName')]
@app.get('/cover/<int:key>')
def cover_preview(key):
    user=request.user
    if not user:abort(401)
    book=user.get('covers',{}).get(str(key))
    if not book:abort(404)
    data=covers.preview(book)
    if data is False:return '',202,{'Cache-Control':'no-store','Retry-After':'1'}
    if not data:abort(404)
    return data,200,{'Content-Type':'image/jpeg','Cache-Control':'private, max-age=604800'}


@app.get('/artwork')
def artwork():
    user=request.user
    if not user:abort(401)
    url=request.args.get('url','')
    if len(url)>600 or not library_tools.catalog_host(url):abort(404)
    try:
        data=library_tools.provider_image(url)
        if len(data)>5<<20 or not data.startswith((b'\xff\xd8\xff',b'\x89PNG',b'RIFF')):raise ValueError()
    except Exception:abort(404)
    return data,200,{'Content-Type':library._mime(data),'Cache-Control':'private, max-age=604800'}


def remember_catalog(u,groups,shelf_kind=None,*,replace=True):
    with gate:
        if 'catalog' not in u:u['catalog']={}
        # Keep prefetched shelves available while users run unrelated searches.
        if shelf_kind:
            u.setdefault('shelf_ids',{})[shelf_kind]={b['id'] for _,rows in groups for b in rows}
        if len(u['catalog'])>5000:
            keep=set().union(*u.get('shelf_ids',{}).values(),list(u['catalog'])[-500:])
            u['catalog']={k:v for k,v in u['catalog'].items() if k in keep}
        for _,rows in groups:
            for b in rows:
                if replace or b['id'] not in u['catalog']:u['catalog'][b['id']]=b
                key=covers.cover_id(b)
                if key:
                    cache=u.setdefault('covers',{})
                    cache[key]=dict(cover=b['cover'],coverEdition=b.get('coverEdition'),coverIsbns=b.get('coverIsbns'))
                    if len(cache)>6000:cache.pop(next(iter(cache)))


@app.post('/catalog')
def catalog_api():
    d=request.json;kind=d.get('kind','audio');lang='global';q=(string_field(d,'q') or '').strip()[:130]
    if kind not in ('audio','ebook','comic','manga'):abort(400)
    corrected=None
    try:
        if q:
            found=catalog.search(q,kind,lang)
            if not catalog.answers(found,q):
                corrected=catalog.suggest(q,kind)
                better=catalog.search(corrected,kind,lang) if corrected else []
                if better and catalog.answers(better,corrected):found=better
                else:corrected=None
            groups=[('Search results',metadata_prefs.books(kind,found,q=corrected or q))]
        else:groups=metadata_prefs.shelves(kind,catalog.shelves(kind,lang))
    except Exception as e:
        print('catalog',type(e).__name__,flush=True)
        return jsonify(error='Metadata catalog temporarily unavailable'),502
    if not q:
        try:
            if metadata_prefs.value(kind,'personal'):
                import related
                mine=related.personal(library._library_items(kind),sync.positions(request.profile))
                # Behind the charts, where the first picture of the page comes from.
                groups=groups[:2]+metadata_prefs.shelves(kind,mine,personal=True)+groups[2:]
        except Exception as error:print('personal shelves',type(error).__name__,flush=True)
    if kind=='comic':
        groups=[(t,[b for b in rows if not catalog.excluded_comic(b['title'],b.get('author'))]) for t,rows in groups]
    presented={}
    def display(book):
        key=id(book)
        if key not in presented:presented[key]=dict(catalog.present(book),catalogLang=lang)
        return presented[key]
    groups=[(title,[display(book) for book in rows]) for title,rows in groups]
    remember_catalog(request.user,groups,kind if not q else None)
    if kind=='comic':
        # Start fetching the first row before the browser requests individual images.
        for b in next((rows[:8] for _,rows in groups if rows),[]):
            if covers.cover_id(b):covers.preview(b)
    return jsonify(groups=[dict(title=t,items=r) for t,r in groups if r or q],**({'corrected':corrected} if corrected else {}))


@app.after_request
def catalog_response(response):
    if request.endpoint not in ('catalog_api','saved_api'):
        return response
    response.headers['Cache-Control']='private, no-store'
    if response.content_length is not None and response.content_length>4096:
        response.vary.add('Accept-Encoding')
        if request.accept_encodings['gzip']>0:
            import gzip
            response.set_data(gzip.compress(response.get_data(),compresslevel=2))
            response.headers['Content-Encoding']='gzip'
    return response


@app.post('/ratings')
def ratings_api():
    ids=request.json.get('ids',[])
    if not isinstance(ids,list) or len(ids)>8 or any(not isinstance(i,str) for i in ids):abort(400)
    entries=request.user.get('catalog',{})
    books=[entries[i] for i in dict.fromkeys(ids) if i in entries and entries[i]['kind']!='manga'
           and metadata_prefs.value(entries[i]['kind'],'ratings')]
    return jsonify(ratings=ratings.lookup_many(books))

@app.post('/author')
def author_api():
    import related
    name=(string_field(request.json,'name') or '').strip()[:200]
    language=string_field(request.json,'lang') or ''
    kind=string_field(request.json,'kind') or 'audio'
    if not name:abort(400,description='Enter an author.')
    if kind not in ('audio','ebook','comic','manga'):abort(400)
    about=None
    preferred=language or metadata_prefs.value(kind,'language')
    if kind=='manga':
        found=related.mangaka(name)
        books,about=found['books'],found['about']
    elif kind=='comic':
        try:books=related.comic_author(name)
        except Exception:books=[]
    else:
        books=author_books(name.casefold(),name,preferred[:2],int(time.time()//21600))
        if kind=='ebook':books=[related.as_ebook(dict(b)) for b in books]
    found=[dict(catalog.present(b),catalogLang='global') for b in metadata_prefs.books(kind,books,language=language[:2])]
    remember_catalog(request.user,[('Author',found)])
    return jsonify(name=name,books=found,about=about)

@app.post('/related')
def related_api():
    """What to read next: the order of the series and similar titles."""
    import related
    d=request.json
    title,author,kind,series,language=((string_field(d,k) or '').strip()[:300] for k in ('title','author','kind','series','lang'))
    if not title or kind not in ('audio','ebook','comic','manga'):abort(400)
    subjects=d.get('subjects') or []
    if not isinstance(subjects,list):abort(400)
    found=related.lookup(string_field(d,'id') or '',title,author,kind,series,[s for s in subjects[:20] if isinstance(s,str)],language[:2] or metadata_prefs.value(kind,'language'))
    def show(b):return dict(catalog.present(metadata_prefs.book(kind,b)),catalogLang='global')
    for group in found['order']:
        for work in group['works']:
            if work['book']:
                work['book']=show(work['book'])
                if kind=='manga':work['title']=work['book']['title']
    found['similar']=[show(b) for b in metadata_prefs.books(kind,found['similar'],language=language[:2])]
    remember_catalog(request.user,[('Related',found['similar']+[w['book'] for g in found['order'] for w in g['works'] if w['book']])])
    return jsonify(found)

@lru_cache(maxsize=300)
def author_books(key,name,language,bucket):
    import authors
    return tuple(authors.lookup(name,language))

@app.post('/edition')
def edition_api():
    """Audible editions of an audiobook and their official chapter lists, for the web player."""
    query,asin,region=(string_field(request.json,k) or '' for k in ('query','asin','region'))
    try:
        if asin:
            if not re.fullmatch('[A-Z0-9]{10}',asin) or region not in ('us','de'):abort(400)
            return jsonify(catalog.get('https://api.audnex.us/books/'+asin+'/chapters',dict(region=region)))
        query=' '.join(query.split())[:200]
        if not query:abort(400)
        def shop(store):
            return catalog.get('https://api.audible.'+store+'/1.0/catalog/products',
                               dict(keywords=query,num_results=10,response_groups='product_desc,product_attrs,contributors')).get('products') or []
        found={}
        for store in ('com','de'):
            try:found[store]=shop(store)
            except requests.RequestException:pass
        if not found:raise requests.RequestException()
        return jsonify(stores=found)
    except (requests.RequestException,ValueError):return jsonify(error='Audible cannot be reached right now.'),502

@app.post('/detail')
def catalog_detail():
    b=request.user.get('catalog',{}).get(string_field(request.json,'id'))
    if not b:return jsonify(error='Please reopen the catalog'),404
    b=metadata_prefs.described(b['kind'],catalog.detail(b))
    return jsonify(book=catalog.present(metadata_prefs.book(b['kind'],b)))

@app.post('/library/catalog')
def library_catalog():
    """A catalog title for a library item, so Listen or Read can search sources again."""
    item_id=string_field(request.json,'id')
    directory,_files,_cover=library._locate(item_id)
    meta=library._metadata(directory)
    items=library._library_items()
    item=next((row for row in items if row['id']==item_id),None)
    if not item:abort(404)
    kind='comic' if item['kind']=='manga' else item['kind']
    catalog_id=str(meta.get('catalogId') or item.get('catalogId') or '')
    book=request.user.get('catalog',{}).get(catalog_id) if catalog_id else None
    if not book:
        try:
            lang=(request.json or {}).get('lang') or ''
            fallback=(request.json or {}).get('fallbackLang') or ''
            search_kind=kind if kind!='comic' or not item.get('chapter') else 'manga'
            found=catalog.search(item['title'], search_kind, lang or 'global') or []
            if not found and fallback and fallback!=lang:
                found=catalog.search(item['title'], search_kind, fallback) or []
            if not lang:found=metadata_prefs.books(search_kind,found,q=item['title'],hide=False)
        except Exception:
            found=[]
        author=(item.get('author') or '').casefold()
        book=next((row for row in found if not author or author in (row.get('author') or '').casefold()), found[0] if found else None)
    if not book:
        book=dict(id=catalog_id or ('library:'+item_id), title=item['title'], author=item.get('author') or '',
                  kind=item['kind'], year=item.get('facets',{}).get('year'), cover=item.get('cover') or '',
                  description='', metadata={}, aliases=[], localizedTitles={})
    request.user.setdefault('catalog',{})[book['id']]=book
    if not str(book.get('id','')).startswith('library:'):
        book=metadata_prefs.book(book['kind'],metadata_prefs.described(book['kind'],catalog.detail(book)))
    return jsonify(book=catalog.present(book))

def source_kind(book):
    return 'comic' if book['kind']=='manga' else book['kind']


def manga_edition(book,release):
    volumes=matching.VOLUME.findall(release)
    if len(volumes)!=1 or re.search(r'\d\s*[-–]\s*\d',release):
        return dict(book,title=book['title']+' · '+release)
    return dict(book,title=book['title']+' · Volume '+str(int(volumes[0])))


def requested_chapters(data=None):
    try:return chapters.selection((data if data is not None else request.json).get('chapters',''))
    except ValueError:abort(400,description='Invalid chapter selection')


@app.post('/search')
def search():
    return run_search(request.json)

@app.post('/release-preview')
def release_preview():
    d=request.json
    kind=d.get('kind')
    if not isinstance(kind,str) or kind not in release_prefs.KINDS:abort(400)
    chosen=release_prefs.Preferences(manga=kind=='manga')
    chosen.values[kind].update(release_prefs.page.checked({kind:d.get('values')}).get(kind,{}))
    source_kind='comic' if kind=='manga' else kind
    token=d.get('token')
    if token:
        cache=request.user.get('releasePreview')
        if not cache or cache[:3]!=(token,request.profile,kind) or time.monotonic()>cache[3]:
            return jsonify(error='Preview expired. Search again.'),409
        rows=cache[4]
    elif d.get('q'):
        q=(string_field(d,'q') or '').strip()[:130]
        if len(q)<2:abort(400)
        rows=run_search(dict(q=q,kind=source_kind),private=True,preview=True)
        if not isinstance(rows,list):return rows
        token=secrets.token_urlsafe(16)
        request.user['releasePreview']=(token,request.profile,kind,time.monotonic()+600,rows)
    else:
        formats=release_prefs.formats_of(kind)
        rows=[dict(title='Treasure Island '+label+' '+fmt,kind=source_kind,source=source,
                   size=mb*1000000,lang=lang,assumed=False,id=str(i))
              for i,(label,fmt,source,mb,lang) in enumerate([
                  ('192 kbps' if kind=='audio' else 'Illustrated',formats[0],'Usenet',420 if kind=='audio' else 42,'en'),
                  ('96 kbps' if kind=='audio' else 'Classic',formats[2],'Torrent',95 if kind=='audio' else 8,'de'),
                  ('Pocket',formats[1],'TorBox Cache',52,'')])]
    kept,reasons=chosen.filter(rows)
    ranked=releases.present(kept,None,metadata_prefs.release_languages(kind,''),chosen)
    visible,cut=chosen.limit(ranked)
    return jsonify(token=token,total=len(rows),count=len(visible),warnings=release_prefs.summary(reasons,cut),
                   items=[dict(title=x['title'],source=x['source'],size=releases.readable_size(x['size']) if x.get('size') else '')
                          for x in visible[:5]])


def run_search(asked_for,private=False,preview=False):
    """Search all connected sources. A private search returns the ranked rows and leaves
    the list on screen, and a search running for it, alone."""
    q=(string_field(asked_for,'q') or '').strip()[:130];lang=asked_for.get('lang')
    fallback=asked_for.get('fallbackLang') or ''
    catalog_id=string_field(asked_for,'catalogId')
    if len(q)<2 and not catalog_id:return jsonify(error='Enter at least two characters'),400
    data=[];books=[];warnings=[]
    kind=asked_for.get('kind','')
    if kind not in ('','audio','ebook','comic') or lang not in ('',None,*languages.SUPPORTED):abort(400)
    if fallback not in ('',*languages.SUPPORTED):abort(400)
    target=None
    if catalog_id:
        target=request.user.get('catalog',{}).get(catalog_id)
        if not target or source_kind(target)!=kind:return jsonify(error='Reopen the title'),400
    selected=requested_chapters(asked_for)
    if selected and (not target or target['kind']!='manga'):abort(400)
    marker=secrets.token_hex(8)
    if not private:
        with gate:request.user['searching']=marker
    if target:
        target=catalog.detail(target)
        q=target['title']
    # BookOrbit search uses the server's own key, so it follows the host's connections.
    local=pool.submit(orbit.search if profiles.is_host() else lambda *_:[],q,kind,lang)
    localized=[]
    for code in languages.SUPPORTED.get(lang,())[:2]:
        localized.extend((target or {}).get('localizedTitles',{}).get(code,[]))
    # Books and audiobooks are sold under a title of their own in other languages.
    foreign=titles.localized(q,(target or {}).get('author'),lang) if kind in ('','audio','ebook') and not selected else []
    localized=list(dict.fromkeys(foreign+localized))
    if target:
        if foreign:
            known=dict(target.get('localizedTitles') or {})
            code=languages.SUPPORTED[lang][1]
            known[code]=list(dict.fromkeys(foreign+known.get(code,[])))
            target=dict(target,localizedTitles=known)
        first,second=matching.queries(q,kind,target.get('author'),localized,target.get('aliases') or [],bool(localized))
    else:
        typed=matching.transliterate(matching.plain(q)) or q
        parts=typed.split()
        first=[typed]
        if foreign:
            first.insert(0,matching.transliterate(matching.plain(matching.main_title(foreign[0]))))
            first=list(dict.fromkeys(first))
        second=[' '.join(parts[1:])] if len(parts)>1 and parts[0].casefold() in matching.ARTICLES else []
    if selected:
        # Bound external requests on large ranges and filter the full series results locally.
        series=matching.plain(q)
        first=[series+' c'+n.zfill(3) for n in selected[:3]]+[series]
        if len(selected)==1:first.insert(0,series+' Chapter '+selected[0])
        second=[]
    title_words={w.casefold() for t in [q,*(target or {}).get('aliases',[]),*localized] for w in matching.plain(t).split()}
    def torrent_terms(term):
        # A German title finds German posts by itself. Only a shared title needs the language tag.
        return [term,term+' German'] if lang=='de' and not foreign and term==first[0] else [term]
    def sources(term,broad,libraries):
        """(name, key, work) for every source that can answer this term."""
        jobs=[]
        def add(name,key,work):jobs.append((name,key+(term.casefold(),),work))
        if libraries and torbox:
            add('TorBox Cache',('cache',torbox,kind),lambda:p.cached(term,kind))
            if profiles.is_host() or own_torbox:
                add('TorBox Cloud',('cloud',torbox),lambda:p._cloud(term))
        if libraries:
            if kind in ('','audio'):add('LibriVox',('librivox',lang),lambda:p.librivox(term,lang))
            if kind in ('','ebook'):add('Gutenberg',('gutenberg',lang),lambda:p.gutenberg(term,lang))
        for k in ([kind] if kind else ['audio','ebook','comic']):
            # One request per indexer, so a slow one does not hold back the others.
            for ident,name in prowlarr.items():
                add('Usenet · '+name,('prowlarr',request.profile,ident,k,broad),lambda k=k,ident=ident:p._newznab(term,k,broad,ident))
            for src in own:
                add(src['name'],('own',request.profile,src['id'],src['url'],k,broad),lambda k=k,src=src:connections.direct(src,term,k,broad))
            # Private torrent trackers are profile-scoped through each user's Prowlarr connection.
            for src in own:
                if torrents and src.get('type')=='prowlarr':
                    for torrent_term in torrent_terms(term):
                        add('Torrent · '+src['name'],('own-torrent',request.profile,src['id'],k,broad,torrent_term.casefold()),
                            lambda q=torrent_term,k=k,src=src:connections.direct(src,q,k,broad,'torrent'))
            if (torrents and os.getenv('NEWZNAB_URL') and os.getenv('NEWZNAB_API_KEY')
                    and not any(s['url']==os.environ['NEWZNAB_URL'].rstrip('/') for s in own)):
                host_indexer=dict(type='prowlarr',name='Host Prowlarr',url=os.environ['NEWZNAB_URL'].rstrip('/'),key=os.environ['NEWZNAB_API_KEY'],shared=True)
                for torrent_term in torrent_terms(term):
                    add('Host torrents',('host-torrent',request.profile,k,broad,torrent_term.casefold()),
                        lambda q=torrent_term,k=k:connections.direct(host_indexer,q,k,broad,'torrent'))
        return jobs
    own=connections.read()['sources']
    # Torrents run in the host's qBittorrent.
    torrents=profiles.uses_host()
    own_torbox=connections.own().get('torbox')
    torbox=own_torbox or (profiles.is_host() and os.getenv('TORBOX_API_KEY'))
    try:prowlarr=p.prowlarr_ids()
    except Exception:
        prowlarr={};warnings.append('Default Prowlarr unavailable')
    lookups={}
    if not target:
        for k,name,load in (('audio','Audiobook metadata',metadata),('ebook','Book metadata',ebookmeta)):
            if kind in ('',k):lookups[pool.submit(load,q,lang)]=name
    deadline=time.monotonic()+40
    asked=[]
    def ask(terms,broad,libraries,seconds):
        jobs=[job for i,term in enumerate(terms) for job in sources(term,broad,libraries and i<2)]
        rows,failed,slow=searching.collect(jobs,max(1,min(seconds,deadline-time.monotonic())))
        data.extend(rows);asked.extend(terms)
        warnings.extend(name+' unavailable' for name in failed)
        warnings.extend(name+' is slow · search again in a moment for its results' for name in slow)
    def prepare(rows):
        kept=[]
        for x in rows:
            if kind and x['kind']!=kind:continue
            if not releases.usable(x):continue
            found=languages.identify(x,title_words)
            if lang and found and found!=lang:continue
            # Most posts name no language. Keep them; the import checks the files.
            x['lang']=found or lang or ''
            x['assumed']=bool(lang) and not found
            kept.append(x)
        return kept
    volumes=chapters.volume_lookup(target) if selected else None
    chosen=release_prefs.Preferences(manga=bool(target) and target['kind']=='manga')
    hidden=Counter()
    def passing(rows):
        if preview:return rows
        kept,reasons=chosen.filter(rows)
        hidden.clear();hidden.update(reasons)
        return kept
    def judge():
        rows=prepare(data)
        if not target:return passing(rank(rows,books,q))
        found=passing(chapters.matching_rows(rows,target,selected,volumes))
        for x in found:
            if x['assumed'] and lang!='en':
                x['match']['issues'].append('Language not stated')
                if x['match']['status'] in ('confirmed','plausible'):x['match']['status']='title'
                elif x['match']['status'] in ('title','edition'):x['match']['status']='possible'
        order={'confirmed':0,'plausible':0,'title':1,'edition':1,'possible':2}
        if not selected:found.sort(key=lambda x:(order[x['match']['status']],x['assumed'],-x['match']['score']))
        return found
    def good(rows):
        if not target:return len(rows)>=3
        if selected:return set(selected).issubset(x.get('chapterNumber') for x in rows)
        return any(x['match']['status']!='possible' for x in rows)
    # One spelling at a time, so that indexers are only asked again when nothing convincing came back.
    ask(first[:1],bool(target),True,22)
    found=judge()
    for term in first[1:]:
        if good(found) or time.monotonic()>=deadline:break
        ask([term],bool(target),True,12)
        found=judge()
    if not selected and not good(found):
        # Broader spellings, and the parent categories some indexers file under.
        ask(second[:2] or first[:1],True,False,15)
        found=judge()
    for future,name in lookups.items():
        try:books.extend(future.result(timeout=max(1,deadline-time.monotonic())))
        except Exception as e:
            print(name,type(e).__name__,flush=True);warnings.append(name+' unavailable')
    data=judge()
    if preview:return [x for x in data if x.get('kind')==kind][:500]
    if (fallback and fallback!=lang and not asked_for.get('_fallbackTried')
            and not any((x.get('match') or {}).get('status') in ('confirmed','plausible','title','edition') for x in data)):
        return run_search(dict(asked_for, lang=fallback, _fallbackTried=True), private)
    data=releases.present(data,target,metadata_prefs.release_languages(target['kind'] if target else kind,lang),chosen)
    data,cut=chosen.limit(data)
    g.hidden_releases=sum(hidden.values())
    warnings.extend(release_prefs.summary(hidden,cut))
    if lang:warnings.append('Releases without a stated language are included. '+('Audio samples are checked before import.' if kind=='audio' else ''))
    try:stored=local.result()
    except Exception:
        stored=[];warnings.append('BookOrbit is temporarily unavailable.')
    if target:
        checked=chapters.matching_rows([dict(x,sourceAuthor=x.get('author','')) for x in stored if x['kind']==kind],target,selected,volumes)
        stored=[dict(x,match=dict(status='library',issues=[],sourceYears=[])) for x in checked
                if x['match']['status'] in ('confirmed','plausible') or x.get('chapterNumber')]
    results={x['id']:dict(x,requested=lang) for x in data}
    if private:return list(results.values())
    with gate:
        if request.user.get('searching')!=marker:return jsonify(error='A new search has started'),409
        request.user.update(books=books,matchedCatalog=catalog_id if target else None,results=results)
    visible=[{k:v for k,v in x.items() if not k.startswith('_')} for x in stored+data]
    return jsonify(results=visible,books=[],warnings=list(dict.fromkeys(warnings)),searched=len(dict.fromkeys(asked)))
def download_sources(x,alternatives,tmp,update):
    errors=[]
    for n,source in enumerate([x]+alternatives):
        update(None,'Source '+str(n+1)+' is downloading')
        started=time.monotonic()
        try:
            p.download(source['id'],tmp,source['kind'],update,
                       torrent_url=source.get('_torrentUrl'),torrent_shared=source.get('_torrentShared',False),
                       torrent_hash=source.get('_torrentHash'))
            if not any(Path(tmp).iterdir()):
                raise p.UsenetFailed('No supported book files found')
            telemetry.record('fallback' if n else 'pull', title=source.get('title',''), source=source.get('source',''),
                             outcome='ok', duration_ms=(time.monotonic()-started)*1000)
            return
        except p.Cancelled:
            telemetry.record('fallback' if n else 'pull', title=source.get('title',''), source=source.get('source',''),
                             outcome='canceled', duration_ms=(time.monotonic()-started)*1000)
            raise
        except p.UsenetFailed as e:
            telemetry.record('fallback' if n else 'pull', title=source.get('title',''), source=source.get('source',''),
                             outcome='error', duration_ms=(time.monotonic()-started)*1000, detail=type(e).__name__)
            errors.append(str(e))
            for f in Path(tmp).iterdir():
                if f.is_dir():shutil.rmtree(f)
                else:f.unlink()
    raise RuntimeError(' · '.join(dict.fromkeys(errors))+' · '+str(len(errors))+' sources tried')

def import_metadata(book,language):
    data={'language':language} if language else {}
    if not book:return data
    data.update(title=book['title'],authors=[book.get('author') or ''],description=book.get('description'),
                publishedYear=str(book.get('year') or ''),genres=book.get('subjects'),
                catalogId=book.get('id') or '')
    meta=book.get('metadata') or {}
    isbn = covers.isbn_for(book)
    if isbn:
        data['isbn'] = isbn
    if book['kind'] in ('ebook','comic') and meta.get('Publisher'):
        data['publisher']=meta['Publisher']
    if book['kind']=='audio':
        try:data.update(ratings.audio_metadata(book))
        except Exception:pass
    if book.get('chapterSeries'):
        data.update(chapterSeries=book['chapterSeries'], chapterNumber=book.get('chapterNumber'),
                    chapterVolume=book.get('chapterVolume'), chapterLabel=book.get('chapterLabel'))
    return {k:v for k,v in data.items() if v and v!=['']}

def add_cover(book, folder):
    try:
        folder = Path(folder)
        search = lambda: covers.ranked(book.get('chapterSeries') or book, timeout=4)
        if book.get('chapterSeries'):
            image = next((data for _, data in search() or []), None)
        else:
            image = library.best_cover(folder, book.get('kind'), search)
        # A small one is not kept as a file, so that a better one can still replace it.
        if image and min(covers.dimensions(image)) >= covers.GOOD:
            extension = {'image/jpeg':'.jpg', 'image/png':'.png', 'image/webp':'.webp'}[library._mime(image)]
            (folder/('cover'+extension)).write_bytes(image)
    except (OSError, ValueError, TypeError) as error:
        print('import cover', type(error).__name__, flush=True)


def stream_sources(x,alternatives,update):
    """The first release that can be streamed, and the NZBs kept as a way back."""
    errors=[];found=None;nzbs=[]
    for n,source in enumerate([x]+alternatives):
        update(None,'Source '+str(n+1)+' is opening')
        started=time.monotonic()
        try:
            data=p.nzb(source['id'])
            if not found:found=streaming.prepare(data,p.extensions(source['kind']),update)
            nzbs.append(data)
            telemetry.record('fallback' if n else 'pull', title=source.get('title',''), source=source.get('source',''),
                             outcome='ok', duration_ms=(time.monotonic()-started)*1000)
        except p.Cancelled:
            telemetry.record('fallback' if n else 'pull', title=source.get('title',''), source=source.get('source',''),
                             outcome='canceled', duration_ms=(time.monotonic()-started)*1000)
            raise
        except (p.UsenetFailed,streaming.StreamError) as e:
            telemetry.record('fallback' if n else 'pull', title=source.get('title',''), source=source.get('source',''),
                             outcome='error', duration_ms=(time.monotonic()-started)*1000, detail=type(e).__name__)
            errors.append(str(e))
    if not found:raise RuntimeError(' · '.join(dict.fromkeys(errors))+' · '+str(len(errors))+' sources tried')
    return found,nzbs

def warm(directory):
    """Read durations and chapters now, so the player does not wait for them later."""
    for name,suffix in library._find_files(directory)[0]:
        if suffix not in library._AUDIO:continue
        try:library_tools.probe_file(directory/name)
        except Exception as e:print('probe',type(e).__name__,flush=True)

def place(tmp,directory,virtual):
    """Put downloaded files where the streamed ones were, keeping their names and order.
    Refuses before touching the title when a track would be lost."""
    new=sorted((f for f in Path(tmp).iterdir() if f.is_file()),key=lambda f:library.natural_key(f.name))
    old=sorted(virtual['files'],key=lambda f:library.natural_key(f['name']))
    if len(new)<len(old):raise RuntimeError('The release has fewer files than this title')
    names={}
    for f in new:
        same=[r for r in old if r['size']==f.stat().st_size and Path(r['name']).suffix.lower()==f.suffix.lower()]
        if len(same)==1 and same[0]['name'] not in names.values():names[f]=same[0]['name']
    if len(new)==len(old):
        free=[r for r in old if r['name'] not in names.values()]
        for f,r in zip([f for f in new if f not in names],free):names[f]=Path(r['name']).stem+f.suffix.lower()
    if len({names.get(f,f.name).casefold() for f in new})<len(new):raise RuntimeError('The files of the release cannot be told apart')
    for f in new:
        partial=directory/('.aio-new-'+secrets.token_hex(8))
        shutil.copyfile(f,partial)
        partial.replace(directory/names.get(f,f.name))
    (directory/streaming.MANIFEST).unlink()
    for n in range(streaming.BACKUPS):(directory/(streaming.BACKUP%n)).unlink(missing_ok=True)

def repair_run(directory,j):
    try:
        def check():
            if j.get('cancel'):raise p.Cancelled('Canceled')
        def update(percent,detail):
            check()
            j.update(progress=percent,detail=detail)
        update.check=check
        virtual=streaming.manifest(directory)
        if not virtual:raise RuntimeError('This title is not streamed anymore')
        if shutil.disk_usage(library.ROOT).free<sum(f['size'] for f in virtual['files'])*3+8*1024**3:raise RuntimeError('Insufficient space to download a repaired copy')
        suffixes={Path(f['name']).suffix.lower() for f in virtual['files']}
        saved=[directory/(streaming.BACKUP%n) for n in range(streaming.BACKUPS)]
        errors=[]
        for n,path in enumerate(x for x in saved if x.is_file()):
            j.update(status='Repairing',detail='Downloading release '+str(n+1))
            with tempfile.TemporaryDirectory(dir=server.download_dir(),prefix='.aio-job-') as tmp:
                try:
                    p.usenet_data(path.read_bytes(),Path(tmp),suffixes,update)
                    update(95,'Copying to library')
                    with gate:
                        check()
                        place(tmp,directory,virtual)
                except p.Cancelled:raise
                except RuntimeError as e:
                    errors.append(str(e));continue
            j.update(status='Repaired',progress=100,detail='Now saved in My Library')
            return
        raise RuntimeError(' · '.join(dict.fromkeys(errors)) or 'No saved release to download')
    except p.Cancelled:j.update(status='Canceled',progress=0,detail='Repair stopped')
    except RuntimeError as e:j.update(status='Error',progress=0,detail=str(e))
    except Exception as e:
        print('repair',type(e).__name__,flush=True)
        j.update(status='Error',progress=0,detail='Repair failed during: '+j.get('detail','start'))
    finally:
        with gate:
            j['active']=False
            persist()
        telemetry.job(j)

_repaired={}
def repair(directory):
    """A streamed title lost articles: fetch it completely, with SABnzbd's PAR2 repair."""
    with gate:
        title=directory.name
        if len(profiles.owners(directory)) > 1:return
        if any(v.get('title')==title and v.get('active') and v.get('user','')==profiles.key() for v in jobs.values()):return
        if _repaired.get(directory,0)>time.time()-3600:return
        _repaired[directory]=time.time()
        key=secrets.token_hex(16)
        j=jobs[key]=dict(id=key,user=profiles.key(),active=True,repair=True,title=title,kind='audio',progress=None,detail='Parts are missing on Usenet',status='Queued')
        worker.submit(repair_run,directory,j)
        persist_started()
streaming.on_broken=repair

def run_torrent_stream(x,b,j):
    """Add a torrent title as a stream. Pieces are fetched while it is played or read."""
    dest=None
    try:
        def check():
            if j.get('cancel'):raise p.Cancelled('Canceled')
            if not profiles.uses_host():raise RuntimeError('This connection is no longer shared.')
        def update(percent,detail):
            check(); j.update(progress=percent,detail=detail)
        update.check=check
        update.torrent_stats=lambda stats: j.update(transfer=stats)
        check()
        j.update(status='Preparing stream',detail='Opening torrent')
        with telemetry.pull(x.get('source','Torrent'), j['title']):
            digest=x.get('_torrentHash') or ''
            info=qbt.request('info',hash=digest) if re.fullmatch('[a-f0-9]{40}',digest) else None
            if info:
                raw=qbt.request('export',hash=digest)
                if qbt.info_hash(raw)!=digest:raise RuntimeError('Torrent metadata hash mismatch.')
            else:
                raw=p.torrent_payload(x['id'],x.get('_torrentUrl'),x.get('_torrentShared',False))
                digest=qbt.add_file(raw,stream=True)
            deadline=time.monotonic()+30
            while True:
                check(); info=qbt.request('info',hash=digest)
                if info:
                    rows=qbt.request('files',hash=digest)
                    if rows:break
                if time.monotonic()>=deadline:raise RuntimeError('qBittorrent metadata did not arrive.')
                time.sleep(1)
            torrentstream.enable(digest,info)
            value=torrentstream.prepare(raw,digest,rows,p.extensions(x['kind'] if x['kind']!='manga' else 'comic'))
            if value['files']: torrentstream.prefer(value, value['files'][0])
        root=download_root(); root.mkdir(exist_ok=True)
        if root.is_symlink():raise RuntimeError('Invalid library location.')
        dest=root/j['title']; stage=root/('.import-'+secrets.token_hex(8))
        try:
            stage.mkdir()
            (stage/streaming.MANIFEST).write_text(json.dumps(value,ensure_ascii=False))
            meta=dict(import_metadata(b,x.get('chapterLang') or x['requested']) or {})
            meta['sourceKey']=stream_source_key(x)
            (stage/'metadata.json').write_text(json.dumps(meta,ensure_ascii=False))
            if b:add_cover(b,stage)
            if j.get('user'):profiles.set_owners(stage,[j['user']])
            with gate:
                check()
                if dest.exists():raise RuntimeError('Already exists')
                stage.rename(dest)
                j.update(committed=True,ino=dest.stat().st_ino,itemId=library._item_id(dest))
                persist_started()
        finally:shutil.rmtree(stage,ignore_errors=True)
        j.update(status='Ready to stream',progress=100,detail='Open in My Library · Nothing was copied')
        pool.submit(contextvars.copy_context().run,library_tools.enrich,dest,x.get('chapterLang') or x['requested'])
        threading.Thread(target=contextvars.copy_context().run,args=(warm,dest),daemon=True).start()
    except p.Cancelled:j.update(status='Canceled',progress=0,detail='Stopped')
    except Exception as e:
        print('torrent stream',type(e).__name__,flush=True)
        j.update(status='Error',progress=0,detail=str(e) if isinstance(e,RuntimeError) else 'Torrent streaming failed')
    finally:
        with gate:
            j['active']=False
            persist()
        telemetry.job(j)

def run(x,b,j,alternatives=()):
    try:
        def check():
            if j.get('cancel'):raise p.Cancelled('Canceled')
        check()
        # A release that could not be streamed says so for as long as the server fetches it.
        j.update(status='Downloading on the server' if j.get('fallback') else 'Downloading',detail='Connecting to source')
        def update(percent,detail):
            check()
            j.update(progress=percent,detail=detail)
        update.check=check
        with tempfile.TemporaryDirectory(dir=server.download_dir(),prefix='.aio-job-') as tmp:
            download_sources(x,alternatives,tmp,update)
            update(92,'Checking files')
            files=list(Path(tmp).iterdir())
            if not files:raise RuntimeError('No matching files found')
            languages.verify(files,x['kind'],x['requested'],update)
            if b or x['requested']:
                update(94,'Matching title and metadata')
                meta=import_metadata(b,x.get('chapterLang') or x['requested'])
                Path(tmp,'metadata.json').write_text(json.dumps(meta,ensure_ascii=False))
            if b:
                if len(files)==1 and files[0].is_file():
                    files[0].rename(Path(tmp,j['title']+files[0].suffix.lower()))
                add_cover(b,tmp)
            update(95,'Copying to library')
            root=download_root()
            root.mkdir(exist_ok=True)
            if root.is_symlink():raise RuntimeError('Invalid library location.')
            dest=root/j['title']
            if dest.exists():raise RuntimeError('Already exists')
            stage=root/('.import-'+secrets.token_hex(8))
            try:
                shutil.copytree(tmp,stage)
                if j.get('user'):profiles.set_owners(stage,[j['user']])
                with gate:
                    check()
                    if dest.exists():raise RuntimeError('Already exists')
                    if b and b.get('chapterSeries'):
                        key=series.identity_for(b['chapterSeries'])
                        if key:
                            meta['chapterSeriesKey']=key
                            (stage/'metadata.json').write_text(json.dumps(meta,ensure_ascii=False))
                    stage.rename(dest)
                    j.update(committed=True,ino=dest.stat().st_ino,itemId=library._item_id(dest))
                    persist_started()
            finally:shutil.rmtree(stage,ignore_errors=True)
        library_tools.enrich(dest,x.get('chapterLang') or x['requested'])
        connected=server.audiobookshelf() if profiles.is_host() else None
        if not connected:
            j.update(status='Saved',progress=100,detail='Available in My Library')
            return
        absurl,headers,library_id=connected
        update(98,'Updating Audiobookshelf')
        lib='/api/libraries/'+library_id
        r=requests.post(absurl+lib+'/scan',headers=headers,timeout=30)
        if r.ok:
            for _ in range(15):
                time.sleep(2)
                res=requests.get(absurl+lib+'/items?limit=0',headers=headers,timeout=15)
                if res.ok and any(i.get('path')==str(dest) and not i.get('isMissing') for i in res.json()['results']):
                    j.update(status='Import complete',progress=100,detail='Available in Audiobookshelf')
                    return
        j.update(status='Saved',detail='Awaiting scan confirmation',progress=98)
    except p.Cancelled:j.update(status='Canceled',progress=0,detail='Download stopped')
    except RuntimeError as e:j.update(status='Error',progress=0,detail=str(e))
    except Exception as e:
        print('import',type(e).__name__,flush=True)
        if j.get('committed'):j.update(status='Saved',progress=98,detail='Library scan not confirmed. Refresh Audiobookshelf.')
        else:j.update(status='Error',progress=0,detail='Import failed during: '+j.get('detail','download'))
    finally:
        with gate:
            j['active']=False
            persist()
        telemetry.job(j)

def download_instead(x,b,j,alternatives,reason):
    """A release that cannot be streamed is downloaded and unpacked by the server."""
    if shutil.disk_usage(library.ROOT).free<max(0,x['size'])*3+8*1024**3:
        with gate:
            j.update(active=False,status='Error',progress=0,detail='Cannot be streamed, and there is not enough free space to download it.')
            persist()
        telemetry.job(j)
        return
    j.update(stream=False,fallback=reason[:300],status='Downloading on the server',progress=None,detail='Cannot be streamed · Waiting for download')
    worker.submit(run,x,b,j,alternatives)

def stream_run(x,b,j,alternatives=()):
    """Add a title to the library without downloading its files."""
    fallback=None
    try:
        def check():
            if j.get('cancel'):raise p.Cancelled('Canceled')
        check()
        j.update(status='Preparing stream',detail='Fetching NZB')
        def update(percent,detail):
            check()
            j.update(progress=percent,detail=detail)
        update.check=check
        try:
            found,nzbs=stream_sources(x,list(alternatives),update)
            # Audio, comics and books are read in ranges so playback starts before the file is complete.
            ranged = {'.cbz', '.epub', '.pdf', '.mobi', '.azw3', '.fb2', '.txt'}
            if x['kind']!='audio' and any(f['size']>streaming.BOOK_LIMIT and Path(f['name']).suffix.lower() not in ranged for f in found['files']):
                raise streaming.StreamError('Too large to open while streaming')
        except p.Cancelled:raise
        except Exception as e:
            check()
            if not isinstance(e,RuntimeError):print('stream',type(e).__name__,flush=True)
            fallback=str(e) if isinstance(e,RuntimeError) else 'The release could not be read'
            return
        if b and len(found['files'])==1:
            found['files'][0]['name']=j['title']+Path(found['files'][0]['name']).suffix.lower()
        update(95,'Adding to library')
        root=download_root()
        root.mkdir(exist_ok=True)
        if root.is_symlink():raise RuntimeError('Invalid library location.')
        dest=root/j['title']
        if dest.exists():raise RuntimeError('Already exists')
        stage=root/('.import-'+secrets.token_hex(8))
        try:
            stage.mkdir()
            (stage/streaming.MANIFEST).write_text(json.dumps(found))
            for n,data in enumerate(nzbs[:streaming.BACKUPS]):(stage/(streaming.BACKUP%n)).write_bytes(data)
            meta={}
            if b or x['requested']:
                meta=dict(import_metadata(b,x.get('chapterLang') or x['requested']) or {})
            meta['sourceKey']=stream_source_key(x)
            (stage/'metadata.json').write_text(json.dumps(meta,ensure_ascii=False))
            if b:add_cover(b,stage)
            if j.get('user'):profiles.set_owners(stage,[j['user']])
            with gate:
                check()
                if dest.exists():raise RuntimeError('Already exists')
                if b and b.get('chapterSeries'):
                    key=series.identity_for(b['chapterSeries'])
                    if key:
                        meta['chapterSeriesKey']=key
                        (stage/'metadata.json').write_text(json.dumps(meta,ensure_ascii=False))
                stage.rename(dest)
                j.update(committed=True,ino=dest.stat().st_ino,itemId=library._item_id(dest))
                persist_started()
        finally:shutil.rmtree(stage,ignore_errors=True)
        j.update(status='Ready to stream',progress=100,detail='Open in My Library · Nothing was downloaded')
        pool.submit(contextvars.copy_context().run,library_tools.enrich,dest,x.get('chapterLang') or x['requested'])
        threading.Thread(target=contextvars.copy_context().run,args=(warm,dest),daemon=True).start()
    except p.Cancelled:j.update(status='Canceled',progress=0,detail='Stopped')
    except RuntimeError as e:j.update(status='Error',progress=0,detail=str(e))
    except Exception as e:
        print('stream',type(e).__name__,flush=True)
        j.update(status='Error',progress=0,detail='Streaming setup failed during: '+j.get('detail','start'))
    finally:
        if fallback is None:
            with gate:
                j['active']=False
                persist()
            telemetry.job(j)
        else:download_instead(x,b,j,alternatives,fallback)

def abs_listing():
    """(address, headers, ids by path) of Audiobookshelf, None without one, or an error text.
    Ask before deleting and without holding the lock: a slow answer would stop everyone."""
    connected=server.audiobookshelf() if profiles.is_host() else None
    if not connected:return None
    absurl,h,library_id=connected
    try:
        res=requests.get(absurl+'/api/libraries/'+library_id+'/items?limit=0',headers=h,timeout=12)
        res.raise_for_status()
        return absurl,h,{x['path']:x['id'] for x in reversed(res.json()['results'])}
    except Exception:return 'Audiobookshelf is not reachable, so nothing was deleted.'

def remove_folder(directory,listing,ino=None):
    """Take a title out of this library. The files and the Audiobookshelf entry go with
    its last owner. Call without the lock, with the answer of abs_listing. Returns an error text."""
    with gate:
        if any(j.get('active') and j.get('title')==directory.name and j.get('user','')==profiles.key() for j in jobs.values()):
            return 'This title is still being imported.'
        try:
            if ino and directory.stat().st_ino!=ino:return 'Folder changed. Deletion refused.'
            if profiles.release(directory):return
            if isinstance(listing,str):return listing
            item=listing and listing[2].get(str(directory))
            # .delete- can still be undone. Only .deleted- is cleaned up after a restart.
            trash=directory.with_name(('.delete-' if item else '.deleted-')+secrets.token_hex(12))
            directory.rename(trash)
        except OSError:return 'The server may not change this folder.'
    if item:
        try:requests.delete(listing[0]+'/api/items/'+item,headers=listing[1],timeout=15).raise_for_status()
        except Exception:
            try:
                with gate:trash.rename(directory)
            except OSError:return 'Audiobookshelf refused. The files are kept in '+trash.name+'.'
            return 'Audiobookshelf refused, so nothing was deleted.'
        try:trash=trash.rename(trash.with_name('.deleted-'+secrets.token_hex(12)))
        except OSError:pass
    shutil.rmtree(trash,ignore_errors=True)

@app.post('/library/<item_id>/delete')
def delete_title(item_id):
    directory=library._locate(item_id)[0]
    problem=remove_folder(directory,abs_listing())
    if problem:return jsonify(error=problem),409
    return jsonify(ok=True)

@app.post('/job')
def job_action():
    k=string_field(request.json,'id');action=request.json.get('action')
    with gate:
        j=jobs.get(k)
        if not j or j.get('user','')!=profiles.key():return jsonify(error='Entry no longer available'),404
        if j.get('active'):
            if action!='cancel' or j.get('committed'):return jsonify(error='Finishing import'),409
            j.update(cancel=True,status='Canceling')
            return jsonify(ok=True)
        if action=='delete' and j.get('committed'):
            dest=library._locate(j['itemId'])[0] if j.get('itemId') else library.ROOT/j['title']
            if (dest.parent not in (library.ROOT, library.storage_root()) or dest.is_symlink()
                    or not dest.is_dir() or dest.stat().st_ino!=j['ino'] or not profiles.visible(dest)):
                return jsonify(error='Folder changed. Deletion refused.'),409
        elif action!='dismiss':abort(400)
        else:
            del jobs[k]
            persist()
            return jsonify(ok=True)
    problem=remove_folder(dest,abs_listing(),j['ino'])
    if problem:return jsonify(error=problem),409
    with gate:
        jobs.pop(k,None)
        persist()
    return jsonify(ok=True)

HOST_ONLY_SOURCE='Only the host can manage extensions.'
@app.post('/sources')
@app.post('/aidoku')  # Older apps.
def manga_sources():
    d=request.json
    string_field(d,'action')
    if not d.get('action'):abort(400,description='Choose a source action.')
    added=None
    try:
        kind=None
        if d['action']=='link':
            try:kind,found=chapters.link(d.get('url'),str(d.get('username') or '')[:200],str(d.get('password') or '')[:500])
            except connections.Unauthorized:
                message='Wrong username or password.' if d.get('password') else 'This catalog needs a sign-in.'
                return jsonify(login=True,message=message)
            if kind=='list':d=dict(d,action='index',index=found)
            if kind=='package':
                if not profiles.is_host():return jsonify(error=HOST_ONLY_SOURCE),403
                if d.get('confirm')!=found['sha']:
                    return jsonify(confirm=dict(name=found['name'],id=found['key'],host=urlsplit(found['url']).hostname,token=found['sha']))
                kind,found='entry',chapters.package_entry(found)
        if d['action']=='index':
            sources=chapters.index(d.get('index'))
            try:
                with connections.lock:
                    cfg=connections.own()
                    cfg['aidoku_index']=d['index'].strip()
                    connections.save(cfg)
            except OSError as error:print('aidoku index not saved',error,flush=True)
            return jsonify(sources=sources,index=d['index'].strip())
        if kind=='entry':
            with connections.lock:
                cfg=connections.own()
                cfg['aidoku']=[e for e in cfg.get('aidoku',[]) if (e['adapter'],e.get('series'))!=(found['adapter'],found.get('series'))]
                cfg['aidoku'].append(dict(found,id=secrets.token_hex(8)))
                connections.save(cfg)
            added=found['name']
        elif d['action'] in ('login','logout','reset','update'):
            # Extensions run on the server and share one sign-in.
            if not profiles.is_host():return jsonify(error=HOST_ONLY_SOURCE),403
            entry=next(e for e in connections.read().get('aidoku',[]) if e['id']==d.get('id'))
            key=entry['adapter']
            if d['action']=='update':
                if key in chapters.SUPPORTED or key=='opds':abort(400)
                chapters.reinstall(entry)
            else:
                try:chapters.runtime.source_account(key,d['action'],d.get('username'),d.get('password'))
                except Exception:
                    return jsonify(error='Sign-in failed. Check your account and server connection.' if d['action']=='login' else 'Source action failed.'),400
            chapters.invalidate(key)
        elif d['action']=='connect':
            if d.get('adapter') not in chapters.SUPPORTED and not profiles.is_host():return jsonify(error=HOST_ONLY_SOURCE),403
            entry=chapters.configure(d)
            with connections.lock:
                cfg=connections.own()
                entries=cfg.setdefault('aidoku',[])
                cfg['aidoku']=[e for e in entries if (e['adapter'],e.get('series'))!=(entry['adapter'],entry.get('series'))]
                cfg['aidoku'].append(dict(entry,id=secrets.token_hex(8)))
                connections.save(cfg)
        elif d['action']=='remove':
            with connections.lock:
                cfg=connections.own()
                for entry in cfg.get('aidoku',[]):
                    if entry['id']==d['id'] and entry['adapter']=='en.madokami':
                        if profiles.is_host():chapters.runtime.source_account(entry['adapter'],'logout')
                        chapters.invalidate(entry['adapter'])
                cfg['aidoku']=[e for e in cfg.get('aidoku',[]) if e['id']!=d['id']]
                connections.save(cfg)
        elif d['action']!='list':abort(400)
        warnings=[]
        try:cfg=connections.read()
        except (OSError,ValueError,TypeError,AttributeError,KeyError) as error:
            if d['action']!='list':raise
            print('source list',type(error).__name__,flush=True)
            cfg={};warnings.append('The stored sources could not be read. Check the settings volume.')
        entries=[e for e in cfg.get('aidoku',[]) if isinstance(e,dict)]
        try:own_index=connections.own().get('aidoku_index')
        except (OSError,ValueError,TypeError,AttributeError):own_index=''
        index=own_index or next((e['index'] for e in reversed(entries) if not e.get('shared') and e.get('index') and not urlsplit(str(e['index'])).path.lower().endswith('.aix')),'')
        # Catalog addresses and sign-ins stay on the server.
        entries=[{k:v for k,v in e.items() if k in ('id','adapter','name','languages','shared')}
                 if e.get('shared') else {k:v for k,v in e.items() if k not in ('feed','auth','titles')}
                 for e in entries]
        return jsonify(entries=entries,index=index,host=profiles.is_host(),**({'added':added} if added else {}),
                       **({'warnings':warnings} if warnings else {}))
    except HTTPException:
        raise
    except Exception as error:
        print('source',d.get('action'),type(error).__name__,error,flush=True)
        return jsonify(error=source_problem(error)),400


def source_problem(error):
    """Say what actually went wrong, so a failed connection can be fixed."""
    if isinstance(error,FileNotFoundError):return 'The source engine is missing in this image. Pull the latest image.'
    if isinstance(error,socket.gaierror):return 'The server cannot resolve that host name.'
    if isinstance(error,(json.JSONDecodeError,zipfile.BadZipFile,KeyError)):return 'That link did not return a valid source list, series or package.'
    if isinstance(error,PermissionError):return 'The server cannot write to /settings/aidoku. Check the volume permissions.'
    if isinstance(error,requests.RequestException):return 'Source or runtime request failed: '+chapters.runtime.error_hint(error)
    message=str(error).replace('Indexer','Address') if isinstance(error,(ValueError,RuntimeError)) else ''
    if message:return message[:200]
    return 'Could not connect ('+type(error).__name__+'). See the server log.'


@app.post('/chapterlist')
def all_chapters():
    book=request.user.get('catalog',{}).get(string_field(request.json,'id'))
    if not book or book['kind']!='manga':abort(400)
    detail=catalog.detail(book)
    return jsonify(numbers=chapters.known_numbers(detail))


@app.post('/chapters')
def chapter_list():
    d=request.json
    u=request.user
    book=u.get('catalog',{}).get(string_field(d,'id'))
    offset=d.get('offset',0)
    lang=d.get('lang','en')
    if not book or book['kind'] not in ('manga','comic') or lang not in ('',*languages.SUPPORTED) or type(offset)!=int or not 0<=offset<10000:abort(400)
    selected=requested_chapters()
    if book['kind']=='comic':book=catalog.detail(book)
    entries=connections.read().get('aidoku',[])
    if d.get('sourceId'):
        entries=[e for e in entries if e['id']==d['sourceId']]
    rows=[];warnings=[];more=False
    for entry in entries:
        offered={code.lower().split('-')[0] for code in entry.get('languages') or []}
        if lang and offered and not offered & {lang,'multi'}:
            warnings.append(entry['name']+' · offers no '+languages.SUPPORTED[lang][2].split('(')[0].title()+' · choose All')
            continue
        try:items,has_more=chapters.feed(entry,book,lang,offset,selected)
        except Exception as error:
            warnings.append(entry['name']+' · '+chapters.runtime.error_hint(error))
            continue
        more|=has_more
        for number,label,group,count,ref in items:
            title='Chapter '+str(number)
            if ref[0]=='wasm' and ref[1][2]:title='Vol. '+ref[1][2]+' · '+title
            if not chapters.number(number):title=label or 'Special '+str(number)
            if d.get('menu') and chapters.number(number):
                rows.append(dict(chapterNumber=str(number),label=label,group=group,source=entry['name']))
                continue
            row=p._result(title,0,entry['name'],('chapter',(ref,entry['id'])) if entry.get('id') else ('chapter',ref),'comic')
            language=(lang or 'en') if ref[0]=='dex' else ref[1][1] if ref[0]=='wasm' else ''
            with gate:
                tickets=u.setdefault('chapters',{})
                if len(tickets)>=5000:tickets.pop(next(iter(tickets)))
                tickets[row['id']]=dict(row,requested='',chapterBook=book['id'],chapterLang=language,searchLang=lang,
                                        chapterLabel=label, chapterNumber=chapters.number(number),
                                        chapterVolume=ref[1][2] if ref[0]=='wasm' else None)
            rows.append(dict(row,label=label,group=group,pages=count,lang=language,chapterNumber=str(number)))
    return jsonify(rows=rows,more=more,warnings=warnings,configured=bool(entries))


def review_fields(book,source):
    """Compare only evidence available before contacting the download client."""
    rows=[]
    def add(field,wanted,actual,verdict=None):
        if not verdict:
            if not wanted or not actual:verdict='unknown'
            else:verdict='match' if matching.tokens(wanted)==matching.tokens(actual) else 'mismatch'
        rows.append(dict(field=field,requested=wanted,release=actual,verdict=verdict))

    match=source.get('match') or {}
    chapter=source.get('chapterBook')
    if chapter:
        add('Series',book['title'],None)
        add('Chapter',source['title'],source.get('chapterLabel'),'unknown')
    else:
        status=match.get('status')
        add('Title',book.get('title'),source['title'],'match' if status in ('confirmed','plausible','title','edition') else 'unknown')
        author=source.get('sourceAuthor')
        if not author and status in ('confirmed','plausible'):
            add('Author',book.get('author'),'Found in release title','match')
        else:add('Author',book.get('author'),author)
        published=str((book.get('metadata') or {}).get('Published') or '')
        year=re.search(r'\b(?:18|19|20)\d{2}\b',published)
        wanted=year[0] if year else str(book.get('year') or '')
        years=[str(y) for y in match.get('sourceYears',[])]
        add('Year',wanted,', '.join(years),'match' if wanted and wanted in years else None)
        if source.get('chapterNumber'):add('Chapter',source['chapterNumber'],'In release title','match')
    add('Language',source.get('requested') or source.get('searchLang'),None if source.get('assumed') else source.get('lang') or source.get('chapterLang'))
    meta=book.get('metadata') or {}
    for key in ('ISBN','Publisher','Duration','Pages','Format'):
        value=source.get('edition',{}).get(key)
        if value or meta.get(key):add(key,meta.get(key),value)
    return rows


VERSIONS=Path('/settings/versions.json')
def download_root():
    return library.storage_root(Path(str(library.ROOT)))


def free_version(title,take=False):
    """The folder for a further version. Numbers are never used twice: progress and collections belong to a folder."""
    title=re.sub(r' \(Version \d+\)$','',title)
    with gate:
        busy={j['title'] for j in jobs.values() if j.get('active') and j.get('user','')==profiles.key()}
        def free(name):return not (download_root()/name).exists() and name not in busy
        path = VERSIONS if profiles.is_owner() else profiles.connections_file(profiles.key()).with_suffix('.versions')
        used=server._load(path)
        if title not in used and free(title):return title
        number=next(n for n in itertools.count(used.get(title,1)+1) if free(f'{title} (Version {n})'))
        if take:
            used[title]=number
            path.parent.mkdir(exist_ok=True)
            server._store(path,used)
        return f'{title} (Version {number})'

def stream_source_key(release):
    """Stable identity of a chosen release, so the same pick reopens and a new pick can stream."""
    raw='|'.join(str(release.get(key) or '') for key in ('source','title','size','_torrentHash'))
    return hashlib.sha256(raw.encode()).hexdigest()[:32]


def owned_item(kind,b):
    """This profile's copy of the title, in whatever folder it lies."""
    def names(text):return ' '.join(matching.tokens(text or ''))
    wanted=names(b['title']),names(b.get('author'))
    kind='manga' if b.get('kind')=='manga' else kind
    return next((i for i in library._library_items(kind) if (names(i['title']),names(i['author']))==wanted),None)

def owns(kind,b):
    return owned_item(kind,b) is not None

def save_title(x,b):
    """The library folder name for a release."""
    title=re.sub(r'[/\\\x00-\x1f]',' ',' - '.join(filter(None,[b['author'],b['title']])) if b else x['title']).strip(' .').encode()[:210].decode(errors='ignore')
    if x['kind']=='ebook':title+=' [E-Book]'
    if x['kind']=='comic':title+=' [Manga]' if b and b['kind']=='manga' else ' [Comic]'
    if title and len(title.encode())>223:title=title.encode()[:223].decode(errors='ignore')
    return title

def start_job(x,b,j,alternatives,stream):
    """Usenet releases and torrent titles can be streamed; packed archives are fetched first."""
    j.update(source=x['source'], engine='Usenet' if x['source'].startswith('Usenet') else 'Torrent' if x.get('_torrentUrl') else 'Server')
    if stream and x['source'].startswith('Usenet'):
        j['stream']=True
        stream_worker.submit(stream_run,x,b,j,alternatives)
    elif stream and x.get('_torrentUrl') and x['kind'] in ('audio','ebook','comic','manga'):
        j.update(stream=True,torrent=True)
        torrent_worker(j['user']).submit(run_torrent_stream,x,b,j)
    else:(torrent_worker(j['user']) if x.get('_torrentUrl') else worker).submit(run,x,b,j,alternatives)

def alternative_releases(x,rows,statuses=('confirmed','plausible','title')):
    """Up to two other posts of the same book, to try when the first one fails."""
    found=[];seen={tuple(matching.tokens(x['title']))}
    years=set(x['match'].get('sourceYears',[]))
    for candidate in rows:
        m=candidate.get('match') or {}
        key=tuple(matching.tokens(candidate['title']))
        other=set(m.get('sourceYears',[]))
        if (candidate['source'].startswith('Usenet') and candidate['kind']==x['kind']
            and candidate.get('lang')==x.get('lang') and candidate.get('requested')==x.get('requested')
            and m.get('status') in statuses and key not in seen
            and (not years or not other or bool(years & other))):
            found.append(candidate);seen.add(key)
            if len(found)==2:break
    return found

@app.post('/play')
def play():
    """One tap: stream the best release of a catalog title, or name the copy in the library."""
    return play_catalog(request.json)

def play_catalog(data, usenet_only=False):
    u=request.user
    catalog_id=string_field(data,'catalogId')
    kind=string_field(data,'kind')
    lang=string_field(data,'lang') or ''
    fallback=string_field(data,'fallbackLang') or ''
    if lang not in ('',*languages.SUPPORTED) or fallback not in ('',*languages.SUPPORTED):abort(400)
    target=u.get('catalog',{}).get(catalog_id) if catalog_id else None
    if not target or source_kind(target)!=kind:return jsonify(error='Reopen the title'),400
    b=catalog.detail(target)
    def running():
        with gate:return next((v['id'] for v in jobs.values() if v.get('active') and v.get('user','')==profiles.key()
                               and v.get('playing')==[catalog_id,lang]),None)
    def choose(message):return jsonify(ok=True,pick=True,message=message)
    # A manga is a whole series: which volume is wanted is the reader's choice.
    if b['kind']=='manga':return choose('Choose a volume or chapter from the list.')
    owned=owned_item(kind,b)
    if owned and data.get('repick') is not True:return jsonify(ok=True,itemId=owned['id'])
    if running():return jsonify(ok=True,jobId=running())
    rows=run_search(dict(catalogId=catalog_id,kind=kind,lang=lang,fallbackLang=fallback),private=True)
    if not isinstance(rows,list):return rows
    def safe(x):
        title=x.get('title') or ''
        return ((x.get('match') or {}).get('status') in ('confirmed','plausible','title') and x['kind']==kind
                and not matching.JUNK.search(title)
                and (not matching.SET.search(title) or bool(matching.SET.search(b.get('title') or ''))))
    # Usenet first, unless the profile ordered its source types itself. The ranked order stays within each.
    protocols=release_prefs.page.current()[kind]['protocols']
    def preferred(x):
        if protocols==release_prefs.DEFAULTS[kind]['protocols']:return not x['source'].startswith('Usenet')
        found=release_prefs.protocol(x)
        return protocols.index(found) if found in protocols else len(protocols)
    sure=sorted((x for x in rows if safe(x) and (not usenet_only or (x.get('source','').startswith('Usenet') and not x.get('_torrentUrl')))),key=preferred)
    if not sure:
        if rows:return choose('No release is a clear match. Choose one from the list.')
        return choose('No release passes your filters.' if g.get('hidden_releases') else 'No release found.')
    x=sure[0]
    title=save_title(x,b)
    if not title:return jsonify(error='This release has no title.'),409
    dest=download_root()/title
    with gate:
        if running():return jsonify(ok=True,jobId=running())
        if dest.exists():
            if profiles.visible(dest):return jsonify(ok=True,itemId=library._item_id(dest))
            return jsonify(error='Already in your library. Add it as another version to keep both.',exists=True),409
        busy=next((v for v in jobs.values() if v['title']==title and v.get('active') and v.get('user','')==profiles.key()),None)
        if busy:return jsonify(ok=True,jobId=busy['id'])
        if not x['source'].startswith('Usenet') and not x.get('_torrentUrl') and shutil.disk_usage(library.ROOT).free<max(0,x['size'])*3+8*1024**3:
            return jsonify(error='There is not enough free space.'),409
        key=secrets.token_hex(16)
        j=dict(id=key,user=profiles.key(),active=True,title=title,kind=x['kind'],stream=False,playing=[catalog_id,lang],progress=None,detail='Waiting to start',status='Queued')
        jobs[key]=j
        start_job(x,b,j,alternative_releases(x,sure),True)
        persist_started()
    return jsonify(ok=True,jobId=key)


@app.post('/download/review')
@app.post('/download')
def download():
    u=request.user
    result_id=string_field(request.json,'id')
    catalog_id=string_field(request.json,'catalogId')
    lang=string_field(request.json,'lang')
    b=request.json.get('book')
    with gate:
        results=u.get('results',{})
        x=results.get(result_id) or u.get('chapters',{}).get(result_id)
        books=u.get('books',[])
        matched_catalog=u.get('matchedCatalog')
    if not x:return jsonify(error='Please search again'),400
    if x.get('chapterBook') and x['chapterBook']!=catalog_id:abort(409)
    if x.get('match') and catalog_id!=matched_catalog:
        return jsonify(error='Search for the title again'),409
    if catalog_id:
        b=u.get('catalog',{}).get(catalog_id)
        if not b or source_kind(b)!=x['kind']:return jsonify(error='Reopen the title'),400
        b=catalog.detail(b)
        base = b
        if x.get('chapterBook'):
            suffix=' ['+x['chapterLang'].upper()+']' if x['chapterLang'] else ''
            b=dict(b,title=b['title']+' · '+x['title']+suffix)
        elif x.get('chapterNumber'):b=dict(b,title=b['title']+' · Chapter '+x['chapterNumber'])
        elif b['kind']=='manga':b=manga_edition(b,x['title'])
        if base['kind']=='manga' and (x.get('chapterBook') or x.get('chapterNumber')):
            series_book = {k:base[k] for k in ('id','title','author','kind','year','cover','aliases','metadata') if k in base}
            b = dict(b, chapterSeries=series_book, chapterNumber=x.get('chapterNumber'),
                     chapterVolume=x.get('chapterVolume'), chapterLabel=x.get('chapterLabel'))
    elif b and (b not in books or b['kind']!=x['kind']):return jsonify(error='Please search again'),400
    stated=x['lang'] if 'lang' in x else languages.identify(x)
    if x['requested'] and (x['requested']!=stated or request.json.get('lang',x['requested'])!=x['requested']):return jsonify(error='Language selection changed. Search again.'),409
    title=save_title(x,b)
    another=request.json.get('another') is True
    source_key=stream_source_key(x)
    if not another and title:
        dest_now=download_root()/title
        if dest_now.exists() and profiles.visible(dest_now):
            stored=str(library._metadata(dest_now).get('sourceKey') or '')
            if stored and stored!=source_key:another=True
        elif b:
            owned=owned_item(b.get('kind') or x['kind'], b)
            if owned and owned.get('id'):
                stored=str(library._metadata(library._locate(owned['id'])[0]).get('sourceKey') or '')
                if stored and stored!=source_key:another=True
    # The number of a further version is chosen at the end: another download may take it in between.
    binding=(x['id'],catalog_id,lang,title,another)
    if another and title:title=free_version(title)
    if request.path=='/download/review':
        fields=review_fields(u.get('catalog',{}).get(x.get('chapterBook')) or b or {},x)
        with gate:
            reviews=u.setdefault('reviews',{})
            if len(reviews)>=12:reviews.pop(next(iter(reviews)))
            review_id=secrets.token_urlsafe(24)
            reviews[review_id]=(time.monotonic()+300,binding)
        return jsonify(reviewId=review_id,fields=fields,saveAs=title,files=x.get('previewFiles',[]),
                       fileCount=x.get('fileCount'),source=x['source'])
    review_id=request.json.get('reviewId')
    with gate:
        ticket=u.get('reviews',{}).pop(review_id,None) if isinstance(review_id,str) else None
        if not ticket or ticket[0]<time.monotonic() or ticket[1]!=binding:
            return jsonify(error='Review this release again before downloading.'),409
    # Torrent sources add their own way of streaming.
    stream=request.json.get('stream') is True
    streamed=stream and (x['source'].startswith('Usenet') or bool(x.get('_torrentUrl')))
    dest=download_root()/title if title else None
    if not title:return jsonify(error='This release has no title.'),409
    # The same chosen source reopens. A different source already became another version above.
    if stream and not another:
        if dest.exists() and profiles.visible(dest):
            return jsonify(ok=True,itemId=library._item_id(dest))
        owned=owned_item(b.get('kind') or x['kind'], b) if b else None
        if owned and owned.get('id'):return jsonify(ok=True,itemId=owned['id'])
    if not another and b and owns(x['kind'],b):
        return jsonify(error='Already in your library. Add it as another version to keep both.',exists=True),409
    if dest.exists() and not another:return jsonify(error='Already in your library. Add it as another version to keep both.',exists=True),409
    if not streamed and shutil.disk_usage(library.ROOT).free<max(0,x['size'])*3+8*1024**3:return jsonify(error='There is not enough free space.'),409
    with gate:
        if another:title=free_version(title,True)
        if any(v['title']==title and v.get('active') and v.get('user','')==profiles.key() for v in jobs.values()):return jsonify(error='Already started. Try again when it is done.'),409
        key=secrets.token_hex(16)
        j=dict(id=key,user=profiles.key(),active=True,title=title,kind=x['kind'],stream=False,progress=None,detail='Waiting for download',status='Queued')
        jobs[key]=j
        alternatives=[]
        if request.json.get('allowFallback') is True and x['source'].startswith('Usenet') and x.get('match') and (not b or b['kind']!='manga'):
            alternatives=alternative_releases(x,results.values())
        start_job(x,b,j,alternatives,stream)
        persist_started()
    return jsonify(ok=True,jobId=j['id'])
@app.post('/jobs')
def status():
    mine=profiles.key()
    with gate:return jsonify(jobs=[{k:v for k,v in j.items() if k!='user'} for j in reversed(jobs.values()) if j.get('user','')==mine])

@app.post('/seed')
def seed_api():
    d=request.json;action=d.get('action')
    try:
        if action=='add':
            if not profiles.uses_host():return jsonify(error='The host does not share its connections with this profile.'),403
            ident=string_field(d,'id')
            result=request.user.get('results',{}).get(ident)
            if not result or not result.get('source','').startswith('Torrent ·'):
                return jsonify(error='Search for a torrent result again.'),400
            raw=p.torrent_payload(ident,result.get('_torrentUrl'),result.get('_torrentShared',False))
            qbt.add_file(raw,'mam-'+qbt.info_hash(raw)[:12]+'.torrent')
            return jsonify(ok=True)
        if not profiles.is_host():return jsonify(error='Only server admins can manage seeding.'),403
        if action=='list':
            return jsonify(torrents=qbt.request('list'))
        if action=='add-magnet':
            link=string_field(d,'url')
            if not link.startswith('magnet:?xt=urn:btih:') or len(link)>4096:return jsonify(error='Enter a valid magnet link.'),400
            qbt.request('add-url',url=link);return jsonify(ok=True)
        if action in ('pause','resume','delete'):
            torrent_hash=string_field(d,'hash')
            qbt.request(action,hash=torrent_hash)
            return jsonify(ok=True)
        return jsonify(error='Unknown seeding action.'),400
    except Exception as e:
        return jsonify(error=str(e)[:180]),502

@app.post('/seed/upload')
def seed_upload():
    if not profiles.is_host():return jsonify(error='Only server admins can add torrent files.'),403
    request.max_content_length=32<<20
    file=request.files.get('torrent')
    if not file or not file.filename or not file.filename.lower().endswith('.torrent'):
        return jsonify(error='Choose a .torrent file.'),400
    raw=file.read((32<<20)+1)
    if len(raw)>32<<20:return jsonify(error='Torrent file is too large (32 MiB maximum).'),413
    try:
        import qbt
        digest=qbt.info_hash(raw)
        name=file.filename.replace('\\','/').rsplit('/',1)[-1]
        qbt.add_file(raw,name)
        return jsonify(ok=True,hash=digest)
    except Exception as e:return jsonify(error=str(e)[:180]),502

def forget_profile(name):
    with gate:
        for key,j in list(jobs.items()):
            if j.get('user')!=name:continue
            if j.get('active'):j['cancel']=True
            else:del jobs[key]
        persist()
    profiles.forget(name, library.ROOT)
    shutil.rmtree(library.storage_root(owner=name), ignore_errors=True)
    config=profiles.connections_file(name)
    for extension in ('.versions','.chapter-covers'):
        config.with_suffix(extension).unlink(missing_ok=True)
    avatar_file(name).unlink(missing_ok=True)
    shutil.rmtree(config.with_suffix('.library'),ignore_errors=True)
    sync.forget_signin(name)
    if picks_db.exists():
        import sqlite3
        from contextlib import closing
        with closing(sqlite3.connect(picks_db)) as db, db:
            if db.execute("SELECT 1 FROM sqlite_master WHERE name='picks'").fetchone():
                db.execute('DELETE FROM picks WHERE user=?', (name,))
    for module,store_lock,path in ((sync,sync.lock,sync.store),(stats,stats.lock,stats.store),
                                   (trackers,trackers.lock,trackers.store),(folders,folders.lock,folders.store),
                                   (saved,saved.lock,saved.store),(bookmarks,bookmarks.lock,bookmarks.store),
                                   (preferences,preferences.lock,preferences.store)):
        with store_lock:
            data=server._load(path)
            if data.pop(name,None) is not None:server._store(path,data)
    telemetry.forget(name)
server.removal_hooks.append(forget_profile)
server.install(app,sessions,external_password)
portal.install(app,sessions,browser_sessions)
connections.install(app)
folders.install(app)
import library
library.install(app,sessions)
jellyfin.install(app, sessions, auth_limits, auth_work, rate_limited, gate,
                 lambda book: owned_item('audio', book),
                 lambda data: play_catalog(data, usenet_only=True))
series.install(app,remove_folder,abs_listing)
sync.install(app)
import stats
stats.install(app)
import trackers
trackers.install(app)
import saved
saved.install(app,remember_catalog)
import bookmarks
bookmarks.install(app)
import together
together.install(app)
import preferences
preferences.install(app)
metadata_prefs.install(app)
release_prefs.install(app)
userconfig.install(app)
import opdsserver
opdsserver.install(app,auth_limits)
import admin
admin.install(app, jobs)
# Listed before any new work starts, so only old folders are removed.
_leftovers=leftovers()
if _leftovers:threading.Thread(target=lambda:[shutil.rmtree(x,ignore_errors=True) for x in _leftovers],daemon=True).start()
if os.getenv('DAILY_CATALOG_REFRESH','').lower() in ('true','1'):
    threading.Thread(target=catalog.daily_refresh,daemon=True).start()
