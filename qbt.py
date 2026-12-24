"""Private qBittorrent Web API client for AIOBooks seeding."""
import os
import requests

def _session():
    base=os.getenv('QBITTORRENT_URL','http://aiobooks-qbt:8080').rstrip('/')
    user=os.getenv('QBITTORRENT_USER','admin');password=os.getenv('QBITTORRENT_PASSWORD','')
    if not password:raise RuntimeError('qBittorrent is not configured.')
    s=requests.Session()
    r=s.post(base+'/api/v2/auth/login',data={'username':user,'password':password},timeout=10)
    if not r.ok or r.text.strip()!='Ok.':raise RuntimeError('qBittorrent sign-in failed.')
    return s,base

def request(action,**data):
    s,base=_session()
    if action=='list':
        r=s.get(base+'/api/v2/torrents/info',timeout=15);r.raise_for_status()
        return [dict(hash=x['hash'],name=x['name'],state=x['state'],progress=x['progress'],size=x['size'],dlspeed=x['dlspeed'],upspeed=x['upspeed'],category=x.get('category',''),completion_on=x.get('completion_on',0),seeding_time=x.get('seeding_time',0)) for x in r.json()]
    if action=='add-url':
        r=s.post(base+'/api/v2/torrents/add',data={'urls':data['url'],'category':'aiobooks','savepath':'/seed'},timeout=20)
    elif action in ('pause','resume','delete'):
        endpoint={'pause':'pause','resume':'resume','delete':'delete'}[action]
        payload={'hashes':data['hash']}
        if action=='delete':payload['deleteFiles']='false'
        r=s.post(base+'/api/v2/torrents/'+endpoint,data=payload,timeout=20)
    else:raise ValueError('Unsupported qBittorrent action.')
    if not r.ok:raise RuntimeError('qBittorrent returned HTTP '+str(r.status_code))
    if r.text.strip() not in ('','Ok.'):
        raise RuntimeError('qBittorrent did not accept the torrent.')
    return {'ok':True}
