"""Private, on-demand Sumidoku process for official community WASM packages."""
import atexit
import io
import zipfile
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import threading
from urllib.parse import urlsplit, urlunsplit
import time

import requests
import connections

ROOT=Path('/settings/aidoku')
BINARY='/usr/local/bin/sumidoku-server'
API='http://127.0.0.1:39772/api/v1'
_guard=threading.RLock()
_child=None
_token=None
_password=None
_local=requests.Session()
_local.trust_env=False


@atexit.register
def stop():
    if _child and _child.poll() is None:
        _child.terminate()


def start():
    global _child,_password,_token
    with _guard:
        if _child is not None and _child.poll() is None and _token:return
        if _child is None or _child.poll() is not None:
            ROOT.mkdir(mode=0o700,parents=True,exist_ok=True)
            _password=secrets.token_urlsafe(32)
            _token=None
            env=dict(HOME=str(ROOT),PATH=os.defpath,SUMIDOKU_CONFIG_DIR=str(ROOT),
                     SUMIDOKU_DOWNLOADS_DIR=str(ROOT/'downloads'),SUMIDOKU_ADDR='127.0.0.1:39772',
                     SUMIDOKU_AUTH_PASSWORD=_password)
            for name in ('SUMIDOKU_NET_PROXY','SUMIDOKU_NET_TRAWL_CA','SUMIDOKU_NET_BROWSER_TRAWL'):
                if name in os.environ:env[name]=os.environ[name]
            env['RUST_LOG']='warn'
            _child=subprocess.Popen([BINARY],env=env,cwd=ROOT)
        for _ in range(60):
            if _child.poll() is not None:break
            try:
                r=_local.post(API+'/auth/login',json=dict(username='admin',password=_password),timeout=4)
                r.raise_for_status()
                _token=r.json()['token']
                return
            except requests.ConnectionError:time.sleep(.12)
        raise RuntimeError('Source engine failed to start')


def call(path,body=None,image=False):
    global _token
    for _ in range(2):
        with _guard:
            start()
            token=_token
        with _local.request('POST' if body is not None else 'GET',API+path,json=body,
                              headers={'Authorization':'Bearer '+token},allow_redirects=False,
                              timeout=(3,30),stream=image) as r:
            if r.status_code==401:
                with _guard:
                    if _token==token:_token=None
                continue
            r.raise_for_status()
            if image:return r.raw.read((24<<20)+1,decode_content=True)
            return r.json()
    raise RuntimeError('Source engine authentication failed')


def source_id(key):
    return next((s['id'] for s in call('/sources') if s['key']==key and s['kind']=='aidoku'),None)


def install(source, index_url):
    key=source['id']
    package=source['downloadURL']
    if not re.fullmatch(r'[A-Za-z0-9._-]+',key) or not isinstance(package,str):
        raise ValueError('Invalid package')
    parts=urlsplit(package)
    if parts.scheme or parts.netloc or parts.query or parts.fragment or not re.fullmatch(r'[A-Za-z0-9._/-]{1,240}',package) or any(p in ('','.','..') for p in package.split('/')):
        raise ValueError('Source packages must use a safe relative path on the source list host.')
    origin=urlsplit(index_url)
    if origin.scheme!='https' or not origin.hostname or origin.username or origin.password or origin.fragment:
        raise ValueError('Source lists must use a valid HTTPS URL.')
    root=urlunsplit((origin.scheme,origin.netloc,origin.path.rsplit('/',1)[0]+'/','',''))
    install_data(key,connections.fetch(root+package,16<<20,depth=1))


def manifest(data):
    """The description inside a source package."""
    if not data.startswith(b'PK') or len(data)>16<<20:raise ValueError('Invalid source archive')
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        inside=archive.getinfo('Payload/source.json')
        if inside.file_size>262144:raise ValueError('Invalid source archive')
        info=json.loads(archive.read(inside))['info']
    if not re.fullmatch(r'[A-Za-z0-9._-]{1,120}',str(info.get('id'))):raise ValueError('Invalid source archive')
    return info


def install_data(key,data):
    with _guard:
        if manifest(data)['id']!=key:raise ValueError('Source ID mismatch')
        path=ROOT/'sources'/(key+'.aix')
        path.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
        temp=path.with_suffix('.tmp')
        temp.write_bytes(data)
        previous=path.read_bytes() if path.exists() else None
        temp.replace(path)
        try:
            report=call('/sources/scan',{})
            if any(row['dir']==path.name for row in report.get('skipped',[])) or not source_id(key):
                raise RuntimeError('Package not accepted by runtime')
        except Exception:
            if previous is None:path.unlink(missing_ok=True)
            else:
                temp.write_bytes(previous)
                temp.replace(path)
            raise


def resolve(key,queries,wanted,normalize):
    sid=source_id(key)
    if not sid:raise RuntimeError('Reconnect this source')
    for query in queries:
        result=call(f'/sources/{sid}/search',dict(query=query,page=1))
        hits={m['key']:m for m in result['entries'] if normalize(m.get('title')) in wanted}
        if len(hits)!=1:continue
        manga=next(iter(hits.values()))
        mid=call('/manga',dict(sourceId=sid,manga=manga))['id']
        return call(f'/manga/{int(mid)}/chapters?refresh=1')
    return []


def pages(cid):
    path=f'/chapter/{int(cid)}'
    return [path+'/page/'+str(int(p['index'])) for p in call(path+'/pages')]


def source_account(key, action, username='', password=''):
    sid=source_id(key)
    if not sid:raise RuntimeError('Reconnect this source')
    if action=='reset' and key=='en.comix':
        return call(f'/sources/{sid}/cache/clear',{})
    if key!='en.madokami':raise ValueError()
    if action=='logout':
        return call(f'/sources/{sid}/login/logout',dict(key='login',clearCookies=True))
    if action!='login' or not username or not password:raise ValueError()
    result=call(f'/sources/{sid}/login/basic',dict(key='login',username=username,password=password))
    if not result.get('ok'):raise ValueError()
    return result


def error_hint(error):
    if isinstance(error,requests.Timeout):return 'Request timed out. Try again.'
    if isinstance(error,requests.HTTPError):
        response=error.response
        try:message=response.json()['error']['message'].lower()
        except (ValueError,TypeError,KeyError,AttributeError):message=''
        if 'login required' in message:return 'Sign in under Connections → Manga and comic sources.'
        if 'captcha' in message or 'challenge' in message:return 'The provider requires interactive verification in its app.'
        if 'js error' in message:return 'JavaScript failed in the server WebView. Update the extension or try the native app.'
        if 'request error' in message:return 'Provider request failed. Check outbound HTTPS and proxy settings.'
        if response is not None:return 'Source returned HTTP '+str(response.status_code)+'.'
    if isinstance(error,requests.ConnectionError):return 'Could not connect to the provider or runtime.'
    if str(error)=='Reconnect this source':return 'Reconnect this source in Connections.'
    return 'Could not load chapters. Check the source version and retry.'
