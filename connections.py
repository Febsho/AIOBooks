import os,json,ipaddress,socket,ssl,secrets,re,threading,time,urllib3,requests
from pathlib import Path
from contextlib import contextmanager
from urllib.parse import urlsplit,urljoin,urlencode
import xml.etree.ElementTree as ET
from datetime import datetime
from email.utils import parsedate_to_datetime
from flask import request,jsonify
import server
import profiles

cfg=Path('/settings/connections.json')
lock=threading.Lock()
presets={'SceneNZBs':'treasure-maps.com','NZBgeek':'api.nzbgeek.info','altHUB':'api.althub.co.za','NinjaCentral':'ninjacentral.co.za','DrunkenSlug':'drunkenslug.com','NZBFinder':'nzbfinder.ws','NzbPlanet':'api.nzbplanet.net','DOGnzb':'api.dognzb.cr','abNZB':'abnzb.com','Tabula Rasa':'www.tabula-rasa.pw/api/v1'}
presets={k:'https://'+v+'/api' for k,v in presets.items()}
DEFAULT_UA='AIOBooks/1.1'
def user_agent():
    """Indexer User-Agent. Host setting wins for shared connections."""
    try:
        mine=own().get('userAgent') if profiles.is_host() else None
        value=mine or host_config().get('userAgent') or DEFAULT_UA
    except Exception:
        value=DEFAULT_UA
    value=' '.join(str(value).split())[:200]
    return value or DEFAULT_UA
def request_headers(headers=None):
    merged={'User-Agent':user_agent()}
    merged.update(headers or {})
    return merged
servers={'Easynews':'news.easynews.com','Newshosting':'news.newshosting.com','Eweka':'news.eweka.nl','UsenetServer':'news.usenetserver.com','Frugal Usenet':'news.frugalusenet.com','NewsDemon':'news.newsdemon.com'}
def _load(path):
    try:data=json.loads(path.read_text())
    except FileNotFoundError:return {'sources':[]}
    if not isinstance(data,dict):raise ValueError('Connections must contain an object')
    # Older files lack keys, and a broken entry must not hide the rest.
    data.setdefault('sources',[])
    for name in ('sources','aidoku','nntp'):
        if name in data:data[name]=[x for x in data[name] if isinstance(x,dict)] if isinstance(data[name],list) else []
    return data
def path():return cfg if profiles.is_host() else profiles.connections_file(profiles.current.get())
def host_config():return _load(cfg)
def own():
    """What this profile added itself. Changes are made here only."""
    return _load(path())
def _ordered(entries):return sorted(entries,key=lambda x:x.get('priority',0))
def read():
    """Everything this profile may use: its own connections, then the host's when shared."""
    mine=own()
    if profiles.is_host() or not profiles.uses_host():return mine
    host=host_config()
    merged=dict(host,**{k:v for k,v in mine.items() if v})
    merged['labels']=host.get('labels',{})
    if not mine.get('torbox'):
        merged.pop('torbox',None)
    for name in ('sources','aidoku'):
        merged[name]=mine.get(name,[])+[dict(x,shared=True) for x in host.get(name,[])]
    nntp=_ordered(mine.get('nntp',[]))
    nntp+=[dict(x,shared=True) for x in _ordered(host.get('nntp',[]))]
    merged['nntp']=[dict(x,priority=i) for i,x in enumerate(nntp)]
    return merged
def token():
    key=own().get('torbox') or (os.getenv('TORBOX_API_KEY') if profiles.is_host() else None)
    if not key:raise RuntimeError('Add a TorBox key under Connections.')
    return key
_IPV6_TRANSITIONS=tuple(ipaddress.ip_network(net) for net in ('64:ff9b::/96','64:ff9b:1::/48','2001::/32','2002::/16'))

def public(host,port):
    ips={ipaddress.ip_address(i[4][0]) for i in socket.getaddrinfo(host,port,type=socket.SOCK_STREAM)}
    if not ips or any(not ip.is_global or ip.is_multicast or getattr(ip,'ipv4_mapped',None)
                      or any(ip in net for net in _IPV6_TRANSITIONS) for ip in ips):
        raise ValueError('This address must resolve to a public IP.')
    return str(min(ips, key=lambda ip:(ip.version,int(ip))))
def trusted(url):
    u=urlsplit(url)
    origins={x.strip().rstrip('/') for name in ('INDEXER_ORIGINS','SOURCE_ORIGINS') for x in os.getenv(name,'').split(',')}
    return u.scheme in ('http','https') and f'{u.scheme}://{u.netloc}' in origins

class Unauthorized(RuntimeError):pass

@contextmanager
def stream(url,headers=None,depth=0,*,shared=False,public_only=False,method='GET',body=None,raw_status=False):
    """A response read in pieces, under the same address rules as fetch. Sign-in headers stay on the first host."""
    u=urlsplit(url)
    if depth>4 or not u.hostname or u.username or u.password or '\\' in url:raise ValueError('This address cannot be used.')
    agent=request_headers(headers)
    path=(u.path or '/')+('?'+u.query if u.query else '')
    if not public_only and trusted(url) and (profiles.is_host() or shared):
        kind=urllib3.HTTPSConnectionPool if u.scheme=='https' else urllib3.HTTPConnectionPool
        pool=kind(u.hostname,u.port,timeout=urllib3.Timeout(connect=5,read=45))
    else:
        if u.scheme!='https':raise ValueError('Links must start with https://.')
        ip=public(u.hostname,u.port or 443)
        pool=urllib3.HTTPSConnectionPool(ip,u.port or 443,server_hostname=u.hostname,assert_hostname=u.hostname,cert_reqs='CERT_REQUIRED',timeout=urllib3.Timeout(connect=5,read=45))
        agent['Host']=u.netloc
    with pool:
        r=pool.urlopen(method,path,headers=agent,body=body,redirect=False,retries=False,preload_content=False)
        try:
            if raw_status:
                yield r
                return
            if r.status in (301,302,303,307,308):
                if method != 'GET':raise ValueError('Redirects are unavailable for this request.')
                target=urljoin(url,r.headers['Location'])
                same=urlsplit(target)[:2]==u[:2]
                with stream(target,headers if same else None,depth+1,shared=shared and same,
                            public_only=public_only or not same) as final:yield final
                return
            if r.status==401:raise Unauthorized('The server asks for a username and password.')
            if r.status!=200:raise RuntimeError('Address returned HTTP '+str(r.status))
            yield r
        finally:r.release_conn()

def fetch(url,limit,depth=0,headers=None,*,shared=False):
    if trusted(url) and not depth and (profiles.is_host() or shared):
        with requests.get(url,headers=request_headers(headers),stream=True,allow_redirects=False,timeout=(5,45)) as r:
            if r.is_redirect and not headers:
                return fetch(urljoin(url,r.headers['Location']),limit,depth+1)
            if r.status_code!=200:raise RuntimeError(f'Indexer returned HTTP {r.status_code}')
            raw=r.raw.read(limit+1,decode_content=True)
            if len(raw)>limit:raise RuntimeError('Indexer response too large')
            return raw
    u=urlsplit(url)
    if depth>4 or u.scheme!='https' or not u.hostname or u.username or u.password or u.fragment or '\\' in url:raise ValueError()
    host=u.hostname;port=u.port or 443
    ip=public(host,port)
    with urllib3.HTTPSConnectionPool(ip,port,server_hostname=host,assert_hostname=host,cert_reqs='CERT_REQUIRED',timeout=urllib3.Timeout(connect=5,read=20)) as pool:
        r=pool.urlopen('GET',(u.path or '/')+('?'+u.query if u.query else ''),headers={**request_headers(headers),'Host':u.netloc},redirect=False,retries=False,preload_content=False)
        if r.status in (301,302,303,307,308):return fetch(urljoin(url,r.headers['Location']),limit,depth+1)
        if r.status!=200:raise RuntimeError('Indexer returned HTTP '+str(r.status)+{401:' · Check API key',403:' · Access denied',429:' · Rate limit reached',404:' · File not found'}.get(r.status,''))
        raw=r.read(limit+1)
        if len(raw)>limit:raise RuntimeError('Indexer response too large')
        return raw
def prowlarr(src,path,params=None):
    url=src['url']+'/api/v1/'+path
    if params:url+='?'+urlencode(params,doseq=True)
    opts={'shared':True} if src.get('shared') else {}
    data=json.loads(fetch(url,8<<20,headers={'X-Api-Key':src['key']},**opts))
    if not isinstance(data,list):raise RuntimeError('Invalid Prowlarr response')
    return data

_enabled={}
def enabled(src,protocol='usenet'):
    cached=_enabled.get((src['url'],src['key'],protocol))
    if cached and cached[0]>time.monotonic():return cached[1]
    ids=[i['id'] for i in prowlarr(src,'indexer') if i.get('enable') and i.get('protocol')==protocol]
    _enabled[src['url'],src['key'],protocol]=(time.monotonic()+300,ids)
    return ids

def download_link(src,link):
    url=urljoin(src['url']+'/',link)
    u=urlsplit(url);same=u[:2]==urlsplit(src['url'])[:2]
    if u.scheme not in ('http','https') or not u.hostname or u.username is not None or u.password is not None or u.fragment or '\\' in url:raise ValueError()
    if not same and (u.scheme!='https' or not public(u.hostname,u.port or 443)):raise ValueError()
    if same and u.scheme=='http' and not trusted(url):raise ValueError()
    return url

def query(src,q,cat):
    url=src['url']+'?'+urlencode(dict(t='search',apikey=src['key'],cat=cat,q=q,limit=100))
    raw=fetch(url,8<<20,**({'shared':True} if src.get('shared') else {}))
    if b'<!ENTITY' in raw:raise ValueError()
    root=ET.fromstring(raw)
    if root.tag.endswith('error'):raise RuntimeError('Newznab error '+str(root.get('code',''))+' · Check API key and account limits')
    if not root.tag.endswith('rss'):raise ValueError()
    return root.findall('.//item')
def posted(value):
    """A post date as a timestamp, or None."""
    if not value:return None
    try:
        text=str(value).strip()
        when=datetime.fromisoformat(text.replace('Z','+00:00')) if re.match(r'\d{4}-',text) else parsedate_to_datetime(text)
        return int(when.timestamp())
    except (ValueError,TypeError,OverflowError,IndexError):return None

def release_facts(published,seeders=None):
    facts={}
    when=posted(published)
    if when:facts['published']=when
    if str(seeders).isdigit():facts['seeders']=int(seeders)
    return facts

def direct(src,q,kind,broad=False,protocol='usenet'):
    import providers as p
    cats=p.CATEGORIES[broad][kind]
    cat=','.join(map(str,cats))
    if src.get('type')=='prowlarr':
        ids=enabled(src,protocol)
        if not ids:return
        params=dict(query=q,categories=cats,type='search',limit=100,indexerIds=ids)
        for x in prowlarr(src,'search',params):
            if not x.get('downloadUrl') or x.get('protocol',protocol)!=protocol or (protocol=='usenet' and not p.usable(x['title'],kind)):continue
            url=download_link(src,x['downloadUrl'])
            if protocol=='torrent':
                yield dict(p._result(x['title'],x.get('size') or 0,'Torrent · '+src['name']+' / '+x.get('indexer',''),('torrent',url),kind),
                            **release_facts(x.get('publishDate'),x.get('seeders')),
                            _torrentUrl=url,_torrentShared=bool(src.get('shared')),
                            _torrentHash=(x.get('infoHash') or '').lower())
            else:
                yield dict(p._result(x['title'],x.get('size') or 0,'Usenet · '+src['name']+' / '+x.get('indexer',''),('shared-nzb' if src.get('shared') else 'direct',url),kind),
                           **release_facts(x.get('publishDate')))
        return
    for i in query(src,q,cat):
        enc=i.find('enclosure')
        link=(enc.get('url') if enc is not None else None) or i.findtext('link')
        if not link or not p.usable(i.findtext('title') or '',kind):continue
        size=enc.get('length','0') if enc is not None else '0'
        declared=' '.join(a.get('value','') for a in i.findall('{*}attr') if a.get('name','').lower() in ('language','languages'))
        attrs={a.get('name','').lower():a.get('value','') for a in i.findall('{*}attr')}
        edition={k:attrs[k.lower()][:180] for k in ('ISBN','Publisher','Pages','Format') if attrs.get(k.lower())}
        yield dict(release_facts(attrs.get('usenetdate') or i.findtext('pubDate'),attrs.get('seeders')),edition=edition,declared=declared,sourceAuthor=attrs.get('author',''),sourceYear=attrs.get('year',''),**p._result(i.findtext('title') or 'Untitled',int(size or 0),'Usenet · '+src['name'],('shared-nzb' if src.get('shared') else 'direct',download_link(src,link)),kind))
def nntp(host,port,user,password):
    with socket.create_connection((public(host,port),port),timeout=10) as raw,ssl.create_default_context().wrap_socket(raw,server_hostname=host) as sock:
        f=sock.makefile('rb')
        if f.readline(1024)[:3] not in [b'200',b'201']:raise ValueError()
        for k,v in [('USER',user),('PASS',password)]:
            if not v or '\r' in v or '\n' in v:raise ValueError()
            sock.sendall(('AUTHINFO '+k+' '+v+'\r\n').encode())
            code=f.readline(1024)[:3]
            if code==b'281':return
            if code!=b'381':break
        raise RuntimeError('Usenet authentication failed')
def builtin():
    """Whether this profile's servers are kept here. SABnzbd belongs to the host."""
    return not profiles.is_host() or server.get()['downloader']=='builtin'
def use_builtin_downloader():
    if server.get()['downloader']=='builtin':return True
    # A profile with servers of its own cannot download through the host's SABnzbd.
    return not profiles.is_host() and (bool(own().get('nntp')) or not profiles.uses_host())
def _host_servers():
    if server.get()['downloader']=='builtin':
        return [dict(x,enable=1) for x in _ordered(host_config().get('nntp',[]))]
    import providers as p
    return sorted(p.sab('get_config',section='servers')['config']['servers'],key=lambda x:x['priority'])
def sabservers():
    if profiles.is_host():return _host_servers()
    mine=[dict(x,enable=1) for x in _ordered(own().get('nntp',[]))]
    if not profiles.uses_host():return mine
    try:shared=[dict(x,shared=True) for x in _host_servers()]
    except Exception:shared=[]
    return mine+shared
def sabpost(**kw):
    s=server.get()
    r=requests.post(s['sab_url']+'/api',data=dict(output='json',apikey=s['sab_key'],**kw),timeout=25)
    r.raise_for_status()
    result=r.json()
    if result.get('status') is False:raise RuntimeError('SABnzbd rejected the change.')
    return result
def remember_server(name,host,port,user,key,count,order):
    """SABnzbd hides stored passwords, so streaming keeps its own copy. Call with the lock held."""
    c=own()
    stored={x['name']:x for x in c.get('nntp',[])}
    password=key or stored.get(name,{}).get('password')
    if password:stored[name]=dict(name=name,host=host,port=port,username=user,password=password,connections=count)
    for n,x in stored.items():x['priority']=order.index(n) if n in order else len(order)
    c['nntp']=list(stored.values())
    save(c)
def server_action(d,editing,action,key):
    entries=[x for x in sabservers() if not x.get('shared')]
    old=next((x for x in entries if x['name']==editing),None)
    if editing and not old:raise ValueError()
    host=d.get('host','').strip().lower();port=int(d.get('port',563));user=d.get('username','').strip()
    if not re.fullmatch('[a-z0-9.-]+',host) or not 1<=port<=65535:raise ValueError()
    if not key and (not old or old['host']!=host or int(old['port'])!=port):
        raise RuntimeError('Enter your password for the new address.')
    priority=int(d.get('priority',len(entries)))
    count=int(d.get('connections',4))
    if not 1<=count<=100 or not 0<=priority<=len(entries):raise ValueError()
    if not user or any(c in user for c in '\r\n'):raise RuntimeError('Username required')
    if key:nntp(host,port,user,key)
    elif builtin():nntp(host,port,user,old['password'])
    else:
        tested=sabpost(mode='config',name='test_server',server=editing,host=host,port=port,ssl=1,ssl_verify=2,username=user,password='********')['value']
        if not tested['result']:raise RuntimeError('SABnzbd authentication failed.')
    if action=='test':return
    if any(x['host']==host and x['name']!=editing for x in entries):raise RuntimeError('Server already configured')
    name=editing or host
    order=[x['name'] for x in entries if x['name']!=editing]
    order.insert(priority,name)
    if builtin():
        with lock:
            # Renaming the host keeps one entry per server.
            c=own();c['nntp']=[x for x in c.get('nntp',[]) if x['name']!=name];save(c)
            remember_server(name,host,port,user,key or old['password'],count,order)
        return
    with lock:
        options=dict(host=host,port=port,username=user,ssl=1,ssl_verify=2,connections=count,priority=order.index(name),enable=1,optional=1,required=0,timeout=20)
        if key:options['password']=key
        sabpost(mode='set_config',section='servers',keyword=name,**options)
        for x in entries:
            if x['name']!=name and order.index(x['name'])!=x['priority']:
                sabpost(mode='set_config',section='servers',keyword=x['name'],priority=order.index(x['name']))
        if [x['name'] for x in _host_servers()]!=order:raise RuntimeError('Could not save priorities')
        remember_server(name,host,port,user,key,count,order)

def apply(p,d,action):
    """Test a connection and, for "save", keep it."""
    c=own();kind=d.get('type')
    key=d.get('key','')
    if kind!='server':key=key.strip()
    editing=d.get('id','')
    if action not in ('test','save') or len(key)>1024:raise ValueError()
    if kind=='torbox':
        if not key and action=='test':key=token()
        if not key:raise RuntimeError('Enter a new TorBox key.')
        r=requests.get('https://api.torbox.app/v1/api/user/me',headers={'Authorization':'Bearer '+key},timeout=10,allow_redirects=False)
        if r.status_code!=200 or not r.json().get('success'):raise RuntimeError('TorBox key rejected')
    elif kind in ('indexer','prowlarr','hydra'):
        url=d['url'].strip().rstrip('/')
        u=urlsplit(url)
        if u.query or u.fragment or u.username is not None or not u.hostname or '\\' in url:raise ValueError()
        if kind=='prowlarr':url=url.removesuffix('/api/v1')
        elif not u.path or (kind=='hydra' and not u.path.endswith('/api')):url+='/api'
        old=next((x for x in c['sources'] if x['id']==editing),None)
        if not key and old and old['url']==url and old.get('type','indexer')==kind:key=old['key']
        if not key and editing.startswith('prowlarr-'):
            if not profiles.is_host():raise RuntimeError('The host manages this connection.')
            idx=int(editing.split('-')[1])
            if idx not in [x['id'] for x in p.indexers()]:raise ValueError()
            base=os.environ['NEWZNAB_URL']+'/api/v1/indexer'
            h={'X-Api-Key':os.environ['NEWZNAB_API_KEY']}
            record=requests.get(base+'/'+str(idx),headers=h,timeout=10).json()
            fields={x['name']:x.get('value') for x in record['fields']}
            if fields['baseUrl'].rstrip('/')+(fields.get('apiPath') or '/api')!=url:
                raise RuntimeError('Enter a new API key for the new address.')
            r=requests.post(base+'/test',headers=h,json=record,timeout=30)
            if not r.ok:raise RuntimeError('Prowlarr connection test failed')
            if action=='save':
                with lock:
                    c=own();c.setdefault('labels',{})[str(idx)]=d['name'][:60];save(c)
            return
        if not key:raise RuntimeError('Enter an API key.')
        src=dict(type=kind,name=d['name'].strip()[:60] or u.hostname,url=url,key=key,id=old['id'] if old else secrets.token_hex(8))
        if kind=='prowlarr':
            if not (enabled(src,'usenet') or enabled(src,'torrent')):raise RuntimeError('No active Usenet or torrent indexers in Prowlarr')
        else:query(src,'Odyssey',3030)
    elif kind=='server':
        server_action(d,editing,action,key)
        return
    else:raise ValueError()
    if action=='save':
        with lock:
            c=own()
            if kind=='torbox':c['torbox']=key
            else:c['sources']=[x for x in c['sources'] if x['url']!=url and x['id']!=editing]+[src]
            save(c)

# How long the overview waits for SABnzbd and Prowlarr. A slow answer is used by the next request.
LIST_WAIT=3

def listing(p):
    """Everything the connections page shows. A part that fails or is slow leaves a warning, not an error."""
    warnings=[]
    def part(work,fallback,warning):
        try:return work()
        except Exception as error:
            print('connections',type(error).__name__,flush=True)
            if warning not in warnings:warnings.append(warning)
            return fallback
    unreadable='The stored connections could not be read. Check the settings volume.'
    host,shared=profiles.is_host(),part(profiles.uses_host,False,unreadable)
    c=part(own,{'sources':[]},unreadable)
    key=profiles.current.get()
    deadline=time.monotonic()+LIST_WAIT
    pending=[profiles.background(('servers',key),sabservers),profiles.background(('indexers',key),p.indexers)]
    def answer(future,fallback,warning):
        return part(lambda:future.result(max(0,deadline-time.monotonic())),fallback,warning)
    def own_servers():
        if host and server.get()['downloader']!='builtin':return []
        return [dict(x,enable=1) for x in _ordered(c.get('nntp',[]))]
    found=answer(pending[0],None,'SABnzbd unavailable')
    if found is None:found=part(own_servers,[],unreadable)
    builtins=answer(pending[1],[],'Default Prowlarr unavailable')
    existing=[]
    for x in c.get('sources',[]):
        if x.get('id') and x.get('url'):
            existing.append(dict(id=x['id'],name=x.get('name') or x['url'],url=x['url'],type=x.get('type','indexer')))
        elif 'A stored indexer is incomplete and was left out.' not in warnings:
            warnings.append('A stored indexer is incomplete and was left out.')
    # The host's connections are listed by name only; their addresses and logins stay private.
    existing+=[dict(id=x.get('id',''),name=x.get('name') or 'Host indexer',type=x.get('type','indexer'),shared=True)
               for x in part(lambda:read()['sources'],[],unreadable) if x.get('shared')]
    active=[dict(name='Host Usenet server '+str(i+1),shared=True) if x.get('shared') else
            dict(host=x.get('host',''),port=x.get('port',563),name=x.get('name') or x.get('host',''),priority=x.get('priority',i),
                 username=x.get('username',''),connections=x.get('connections',4))
            for i,x in enumerate(x for x in found if x.get('enable'))]
    if not host:builtins=[dict(id=b['id'],name=b['name'],shared=True) for b in builtins]
    # Shared connections expose display labels only.
    return dict(warnings=warnings,presets=presets,servers=servers,active=active,sources=existing,custom=bool(c.get('torbox')),
                builtins=builtins,host=host,shared=shared,userAgent=user_agent())

def install(app):
    import providers as p
    @app.post('/connections')
    def connections():
        d=request.json;action=d.get('action','list');kind=d.get('type')
        try:
            if action=='list':return jsonify(listing(p))
            c=own()
            if action in ('remove','reset','remove-server'):
                with lock:
                    c=own()
                    if action=='reset':c.pop('torbox',None)
                    elif action=='remove-server':
                        name=d.get('id')
                        entries=[x for x in sabservers() if not x.get('shared')]
                        if not any(x['name']==name for x in entries):
                            raise RuntimeError('Unknown Usenet server.')
                        if not builtin():
                            sabpost(mode='del_config',section='servers',keyword=name)
                        c['nntp']=[dict(x,priority=i) for i,x in enumerate(
                            x for x in _ordered(c.get('nntp',[])) if x['name']!=name)]
                    else:c['sources']=[x for x in c['sources'] if x['id']!=d['id']]
                    save(c)
                return jsonify(ok=True)
            if action=='quick':
                import quickadd
                found=quickadd.add(d,lambda entry:apply(p,entry,'save'))
                return jsonify(ok=True,**found)
            apply(p,d,action)
            return jsonify(ok=True)
        except RuntimeError as e:return jsonify(error=str(e)),400
        except Exception:return jsonify(error='Connection failed. Check address, TLS and credentials.'),400
def save(c):
    target=path()
    target.parent.mkdir(exist_ok=True)
    tmp=target.with_suffix('.tmp')
    with open(tmp,'w',opener=lambda p,flags:os.open(p,flags,0o600)) as f:json.dump(c,f)
    tmp.replace(target)
