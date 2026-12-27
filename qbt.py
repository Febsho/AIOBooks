"""Private qBittorrent Web API client for AIOBooks seeding."""
import hashlib
import os
import threading
import requests

_add_lock=threading.Lock()
_session_lock=threading.Lock()
_cached_session=None

def _session():
    base=os.getenv('QBITTORRENT_URL','http://aiobooks-qbt:8080').rstrip('/')
    user=os.getenv('QBITTORRENT_USER','admin');password=os.getenv('QBITTORRENT_PASSWORD','')
    if not password:raise RuntimeError('qBittorrent is not configured.')
    global _cached_session
    with _session_lock:
        key=(base,user,password)
        if _cached_session and _cached_session[0]==key:return _cached_session[1],base
        s=requests.Session()
        r=s.post(base+'/api/v2/auth/login',data={'username':user,'password':password},timeout=10)
        if not r.ok or r.text.strip()!='Ok.':raise RuntimeError('qBittorrent sign-in failed.')
        _cached_session=(key,s)
        return s,base

class _Expired(Exception):pass

def forget_session():
    global _cached_session
    with _session_lock:_cached_session=None

def _checked(response):
    # qBittorrent answers 403 once the sign-in cookie is no longer valid.
    if getattr(response,'status_code',None)==403:raise _Expired()
    return response

def request(action,**data):
    try:return _request(action,**data)
    except _Expired:
        forget_session()
        try:return _request(action,**data)
        except _Expired:raise RuntimeError('qBittorrent refused the request.') from None

def _request(action,**data):
    s,base=_session()
    if action=='list':
        r=_checked(s.get(base+'/api/v2/torrents/info',timeout=15));r.raise_for_status()
        return [dict(hash=x['hash'],name=x['name'],state=x['state'],progress=x['progress'],size=x['size'],dlspeed=x['dlspeed'],upspeed=x['upspeed'],uploaded=x.get('uploaded',0),category=x.get('category',''),completion_on=max(0,x.get('completion_on') or 0),seeding_time=x.get('seeding_time',0)) for x in r.json()]
    if action=='info':
        r=_checked(s.get(base+'/api/v2/torrents/info',params={'hashes':data['hash']},timeout=15));r.raise_for_status()
        return r.json()[0] if r.json() else None
    if action=='files':
        r=_checked(s.get(base+'/api/v2/torrents/files',params={'hash':data['hash']},timeout=15));r.raise_for_status()
        return r.json()
    if action=='pieces':
        r=_checked(s.get(base+'/api/v2/torrents/pieceStates',params={'hash':data['hash']},timeout=5));r.raise_for_status()
        return r.json()
    if action=='export':
        r=_checked(s.get(base+'/api/v2/torrents/export',params={'hash':data['hash']},timeout=15));r.raise_for_status()
        return r.content
    if action in ('sequential','firstlast'):
        endpoint={'sequential':'toggleSequentialDownload','firstlast':'toggleFirstLastPiecePrio'}[action]
        r=_checked(s.post(base+'/api/v2/torrents/'+endpoint,data={'hashes':data['hash']},timeout=15))
    elif action=='reannounce':
        r=_checked(s.post(base+'/api/v2/torrents/reannounce',data={'hashes':data['hash']},timeout=15))
    elif action=='fileprio':
        r=_checked(s.post(base+'/api/v2/torrents/filePrio',data={'hash':data['hash'],'id':data['id'],'priority':str(data['priority'])},timeout=15))
    elif action=='add-url':
        r=_checked(s.post(base+'/api/v2/torrents/add',data={'urls':data['url'],'category':'aiobooks','savepath':'/seed'},timeout=20))
    elif action in ('pause','resume','delete'):
        endpoint={'pause':'stop','resume':'start','delete':'delete'}[action]
        payload={'hashes':data['hash']}
        if action=='delete':payload['deleteFiles']='false'
        r=_checked(s.post(base+'/api/v2/torrents/'+endpoint,data=payload,timeout=20))
    else:raise ValueError('Unsupported qBittorrent action.')
    if not r.ok:raise RuntimeError('qBittorrent returned HTTP '+str(r.status_code))
    if r.text.strip() not in ('','Ok.'):
        raise RuntimeError('qBittorrent did not accept the torrent.')
    return {'ok':True}

def _read_string(raw,pos):
    colon=raw.find(b':',pos)
    if colon<0:raise ValueError('Invalid torrent file.')
    size=int(raw[pos:colon]);start=colon+1;end=start+size
    if size<0 or end>len(raw):raise ValueError('Invalid torrent file.')
    return raw[start:end],end

def _skip(raw,pos,depth=0):
    if depth>64 or pos>=len(raw):raise ValueError('Invalid torrent file.')
    marker=raw[pos:pos+1]
    if marker==b'i':
        end=raw.find(b'e',pos+1)
        if end<0:raise ValueError('Invalid torrent file.')
        return end+1
    if marker in (b'l',b'd'):
        pos+=1
        while pos<len(raw) and raw[pos:pos+1]!=b'e':
            if marker==b'd':_,pos=_read_string(raw,pos)
            pos=_skip(raw,pos,depth+1)
        if pos>=len(raw):raise ValueError('Invalid torrent file.')
        return pos+1
    if marker.isdigit():return _read_string(raw,pos)[1]
    raise ValueError('Invalid torrent file.')

def info_hash(raw):
    if len(raw)>32<<20 or not raw.startswith(b'd'):raise ValueError('Invalid torrent file.')
    pos=1
    while pos<len(raw) and raw[pos:pos+1]!=b'e':
        key,pos=_read_string(raw,pos);start=pos;end=_skip(raw,pos)
        if key==b'info' and raw[start:start+1]==b'd':return hashlib.sha1(raw[start:end]).hexdigest()
        pos=end
    raise ValueError('Torrent file has no info dictionary.')

def add_file(raw,name='release.torrent',stream=False):
    digest=info_hash(raw)
    s,base=_session()
    def post():
        return s.post(base+'/api/v2/torrents/add',data={'category':'aiobooks','savepath':'/seed',**({'sequentialDownload':'true','firstLastPiecePrio':'true'} if stream else {})},
                      files={'torrents':(name,raw,'application/x-bittorrent')},timeout=30)
    with _add_lock:
        r=post()
        if getattr(r,'status_code',None)==403:
            forget_session();s,base=_session();r=post()
    if not r.ok:raise RuntimeError('qBittorrent returned HTTP '+str(r.status_code))
    if r.text.strip()=='Fails.':
        if request('info',hash=digest):return digest
        raise RuntimeError('qBittorrent rejected the torrent file.')
    if r.text.strip() not in ('','Ok.'):raise RuntimeError('qBittorrent did not accept the torrent file.')
    return digest
