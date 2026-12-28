"""TorBox library and Newznab through a trusted, local NZBHydra2 instance."""
import connections as conn
import server
import profiles
import releases
import os
import shutil
from pathlib import Path
import re
import secrets
from threading import Lock
import time
from functools import lru_cache
from urllib.parse import urljoin, urlsplit

import requests

_BASE = 'https://api.torbox.app/v1/api/'
_TYPES = {'torrent': ('torrents', 'torrent_id'), 'usenet': ('usenet', 'usenet_id'),
          'webdl': ('webdl', 'web_id')}
_refs = {}
_lock = Lock()


def _tb(endpoint, upload=None, **params):
    key = conn.token()
    with requests.request('POST' if upload else 'GET', _BASE + endpoint,
                          headers={'Authorization': 'Bearer ' + key}, params=params,
                          files=upload, timeout=(10, 90)) as response:
        response.raise_for_status()
        result = response.json()
    if not result.get('success'):
        raise RuntimeError('TorBox rejected the request.')
    return result['data']


def _result(title, size, source, ref,kind='audio'):
    token = secrets.token_urlsafe(24)
    with _lock:
        while _refs and (len(_refs) >= 20000 or next(iter(_refs.values()))[0] < time.monotonic()):
            del _refs[next(iter(_refs))]
        _refs[token] = time.monotonic() + 3600, ref
    return dict(kind=kind,title=title, size=int(size or 0), source=source, id=token)


def references_live(rows):
    """A busy server can evict download references before the search cache expires."""
    with _lock:
        now = time.monotonic()
        return all(_refs.get(row['id'], (0,))[0] > now for row in rows if 'id' in row)


def _cloud(q):
    for item in _tb('downloads/search', query=q, cached='true', files='true', limit=100):
        kind = item['download_type']
        if kind in _TYPES:
            yield from matches(item,'TorBox Cloud',kind,item['id'])

EBOOK={'.epub','.pdf','.mobi','.azw3','.cbz','.cbr'}
COMIC={'.cbz','.cbr'}
def matches(item,source,typ,ref):
    files=item.get('files') or []
    for kind,ext in [('audio',AUDIO),('comic',COMIC),('ebook',EBOOK-COMIC)]:
        if any(Path(x['name']).suffix.lower() in ext for x in files):
            if kind=='ebook' and any(Path(x['name']).suffix.lower() in COMIC|AUDIO for x in files):continue
            media=[Path(f['name']).name for f in files if Path(f['name']).suffix.lower() in ext]
            yield dict(_result(item['name'],item['size'],source,(typ,ref),kind),
                       previewFiles=media[:30],fileCount=len(media))

def cached(q,kind):
    cats={'audio':[1003000],'ebook':[9001000],'comic':[9002000],'':[1003000,9001000,9002000]}
    r=requests.post('https://api.knaben.org/v1',json={'query':q,'categories':cats[kind],'size':100},timeout=14)
    r.raise_for_status()
    hashes={x['hash'].lower() for x in r.json()['hits'] if re.fullmatch('[a-fA-F0-9]{40}',x.get('hash') or '')}
    if not hashes:return
    for item in _tb('torrents/checkcached',hash=','.join(hashes),format='list',list_files='true'):
        if item['hash'].lower() in hashes:
            yield from matches(item,'TorBox Cache','cache',item['hash'])

def gutenberg(q,lang):
    from html import unescape
    r=requests.get('https://www.gutenberg.org/ebooks/search/',params={'query':q+(' l:'+lang if lang else '')},timeout=12)
    r.raise_for_status()
    for block in r.content.decode().split('class="booklink">')[1:13]:
        id=re.search(r'href="/ebooks/([0-9]+)"',block)
        def field(name):
            m=re.search('class="'+name+'">([^<]+)',block)
            return unescape(m[1]).strip() if m else ''
        if id and field('title'):
            yield _result(field('subtitle')+' - '+field('title'),0,'Gutenberg',('pg',id[1]),'ebook')

def _fetch(url, limit, params=None):
    data = bytearray()
    with requests.get(url, params=params, timeout=(5, 40), stream=True,
                      allow_redirects=False) as response:
        if response.is_redirect:
            target=urljoin(url,response.headers['Location'])
            if url.startswith(os.environ['NEWZNAB_URL']+'/'):
                return conn.fetch(target,limit,depth=1)
        if response.status_code != 200:
            raise RuntimeError('Prowlarr HTTP '+str(response.status_code)+' · Check indexer or download limit')
        for part in response.iter_content(65536):
            data.extend(part)
            if len(data) > limit:
                raise RuntimeError('Indexer response too large.')
    return bytes(data)


AUDIO={'.mp3','.m4b','.m4a','.opus','.ogg','.flac','.aac','.wav'}
def indexers():
    if not os.getenv('NEWZNAB_API_KEY') or not os.getenv('NEWZNAB_URL') or not profiles.uses_host():return []
    return _indexers(int(time.monotonic()//20))

@lru_cache(maxsize=4)
def _indexers(bucket):
    r=requests.get(os.environ['NEWZNAB_URL']+'/api/v1/indexer',headers=conn.request_headers({'X-Api-Key':os.environ['NEWZNAB_API_KEY']}),timeout=8)
    r.raise_for_status()
    labels=conn.host_config().get('labels',{})
    result=[]
    for x in r.json():
        if x['protocol']!='usenet' or not x['enable']:continue
        fields={i['name']:i.get('value') for i in x['fields']}
        url=fields['baseUrl'].rstrip('/')+(fields.get('apiPath') or '/api')
        result.append(dict(id=x['id'],name=labels.get(str(x['id'])) or x['name'],url=url,host=urlsplit(url).hostname))
    return result

CATEGORIES={False:{'audio':[3030],'ebook':[7020],'comic':[7030]},
            True:{'audio':[3030,3000],'ebook':[7020,7000],'comic':[7030,7000]}}
def usable(title,kind):
    """Parent categories mix media: drop what is clearly something else."""
    if not releases.compatible(title,kind):return False
    title=title.replace('_',' ')
    if kind=='ebook':return not re.search(r'\b(comics?|graphic[ ._-]*novels?|cbz|cbr|manga)\b',title,re.I)
    if kind=='comic':return not re.search(r'\b(epub|mobi|azw3|audiobook|h(?:ö|oe)rbuch|mp3|m4b)\b',title,re.I)
    return not re.search(r'\b(1080p|2160p|720p|x264|x265|bluray|epub|cbz|cbr)\b',title,re.I)

def prowlarr_ids():
    """Indexers of the built-in Prowlarr that no own connection already covers."""
    api=os.getenv('NEWZNAB_URL','').rstrip('/')
    if not api or any(s.get('url')==api for s in conn.read()['sources']):return {}
    custom={urlsplit(x.get('url') or '').hostname for x in conn.read()['sources']}
    return {x['id']:x['name'] for x in indexers() if x['host'] not in custom}

def _newznab(q,kind='audio',broad=False,indexer=None):
    api=os.getenv('NEWZNAB_URL','').rstrip('/')
    names=prowlarr_ids()
    ids=[i for i in names if indexer in (None,i)]
    if not ids:return
    r=requests.get(api+'/api/v1/search',params=dict(query=q,categories=CATEGORIES[broad][kind],type='search',indexerIds=ids,limit=100),headers=conn.request_headers({'X-Api-Key':os.environ['NEWZNAB_API_KEY']}),timeout=55)
    r.raise_for_status()
    for x in r.json():
        url=x.get('downloadUrl') or ''
        if url.startswith(api+'/') and usable(x['title'],kind):
            yield dict(_result(x['title'],x['size'],'Usenet · '+names.get(x['indexerId'],x['indexer']),('nzb',url),kind),
                       **conn.release_facts(x.get('publishDate')))

def sab(mode,files=None,**params):
    s=server.get()
    r=requests.post(s['sab_url']+'/api',params=dict(mode=mode,output='json',apikey=s['sab_key'],**params),files=files,timeout=40)
    r.raise_for_status()
    return r.json()

class Cancelled(RuntimeError):pass
class UsenetFailed(RuntimeError):pass

def usenet(url,folder,ext,update,direct=False,shared=False):
    update(None,'Fetching NZB')
    try:data=conn.fetch(url,64<<20,shared=shared) if direct else _fetch(url,64<<20)
    except Exception:raise UsenetFailed('NZB download failed · Check indexer or TLS') from None
    usenet_data(data,folder,ext,update)

def usenet_data(data,folder,ext,update):
    if b'<nzb' not in data[:65536]:raise UsenetFailed('Invalid NZB file')
    if conn.use_builtin_downloader():
        import downloader,streaming
        try:return downloader.download(data,folder,ext,update)
        except (downloader.DownloadError,streaming.StreamError) as e:raise UsenetFailed(str(e)) from None
    update(None,'Sending to SABnzbd')
    response=sab('addfile',{'name':('book.nzb',data)},nzbname='book-'+secrets.token_hex(8))
    if not response.get('nzo_ids'):raise UsenetFailed('SABnzbd rejected the NZB')
    jid=response['nzo_ids'][0]
    try:
        receive(jid,folder,ext,update)
    except Cancelled:
        sab('queue',name='delete',value=jid,del_files=1)
        sab('history',name='delete',value=jid,del_files=1)
        raise

def receive(jid,folder,ext,update):
    for _ in range(1440):
        update.check()
        time.sleep(2)
        for queued in sab('queue')['queue']['slots']:
            if queued['nzo_id']==jid:
                update(min(89,int(float(queued.get('percentage') or 0)*.89)),queued.get('sizeleft','')+' remaining · '+queued.get('timeleft',''))
            if queued['nzo_id']==jid and queued['status']=='Paused':
                sab('queue',name='delete',value=jid,del_files=1)
                raise RuntimeError('Download paused or archive protected. Choose another source.')
        for job in sab('history',nzo_ids=jid)['history']['slots']:
            if job['nzo_id']!=jid:continue
            if job['status'] not in ('Completed','Failed','Deleted'):
                update(90,'Checking and extracting archive');continue
            update.check()
            if job['status']!='Completed':
                actions=' '.join(str(v) for stage in job.get('stage_log',[]) for v in stage.get('actions',[]))
                missing=re.search(r'(\d+) articles? (?:was|were) missing',actions,re.I)
                reason=(missing[1]+' Missing articles on Usenet servers' if missing else 'SABnzbd could not finish this NZB')
                raise UsenetFailed(reason)
            root=Path(job['storage']).resolve()
            complete=(server.download_dir()/'complete').resolve()
            if not root.is_relative_to(complete) or root==complete:raise RuntimeError('Invalid storage path')
            for i,f in enumerate(sorted(root.rglob('*') if root.is_dir() else [root])):
                if f.is_file() and f.resolve().is_relative_to(root) and f.suffix.lower() in ext:
                    update.check()
                    shutil.copyfile(f,folder/(f'{i:05d} '+f.name))
            if any(folder.iterdir()):
                if root.is_dir():shutil.rmtree(root)
                else:root.unlink()
                return
            raise UsenetFailed('NZB complete, but no supported book files found')
    raise RuntimeError('Usenet timeout')

def _stage(kind, ident, folder, ext, update):
    if kind=='chapter':
        import chapters
        ref = ident
        if not isinstance(ident[0],str):
            ref, source = ident
            if not any(e.get('id')==source for e in conn.read().get('aidoku',[])):
                raise RuntimeError('This source is no longer available.')
        return chapters.download(ref,folder,update)
    if kind=='torrent':
        return torrent_download(ident,folder,ext,update)
    if kind=='pg':
        import zipfile
        r=requests.get('https://www.gutenberg.org/cache/epub/'+ident+'/pg'+ident+'-images.epub',timeout=40)
        r.raise_for_status()
        dest=folder/'book.epub'
        dest.write_bytes(r.content)
        if not zipfile.is_zipfile(dest):raise RuntimeError('EPUB unavailable')
        update(90,'EPUB downloaded')
        return
    if kind=='cache':
        update(None,'Checking TorBox availability')
        job=_tb('torrents/createtorrent',{'magnet':(None,'magnet:?xt=urn:btih:'+ident),'add_only_if_cached':(None,'true'),'seed':(None,'3')})
        kind,ident='torrent',job['torrent_id']
    if kind=='lv':return archive(ident,folder,update)
    if kind in ('nzb','direct','shared-nzb'):
        if kind!='direct' and not profiles.uses_host():raise UsenetFailed('This connection is no longer shared.')
        return usenet(ident,folder,ext,update,kind!='nzb',kind=='shared-nzb')
    endpoint, key = _TYPES[kind]
    deadline = time.monotonic() + 3600
    while True:
        update.check()
        job = _tb(endpoint + '/myitem', id=ident, files='true')
        if job.get('cached') or job.get('download_finished'):
            break
        if job.get('download_state') in ('error', 'failed', 'dead') or time.monotonic() >= deadline:
            raise RuntimeError('TorBox download failed or timed out.')
        time.sleep(10)
    if not job.get('files'):
        raise RuntimeError('TorBox returned no files.')
    total=sum(int(f['size']) for f in job['files'] if Path(f['name']).suffix.lower() in ext)
    done=0
    for file in job['files']:
        parts = file['name'].replace('\\', '/').split('/')
        if file.get('infected') or any(p in ('', '.', '..') for p in parts):
            raise RuntimeError('Unsafe file entry.')
        if Path(parts[-1]).suffix.lower() not in ext:continue
        dest = folder / (str(file['id']).zfill(5)+' '+parts[-1])
        dest.parent.mkdir(parents=True, exist_ok=True)
        url = _tb(endpoint + '/requestdl', token=conn.token(),
                  **{key: ident}, file_id=file['id'])
        if urlsplit(url).scheme != 'https':
            raise RuntimeError('Invalid download link.')
        with conn.stream(url, public_only=True) as response:
            with dest.open('xb') as out:
                for block in response.stream(1024 * 1024, decode_content=True):
                    out.write(block)
                    done+=len(block);update(int(90*done/max(total,1)),str(done//1048576)+" MiB downloaded")
                if file.get('size') and out.tell() != int(file['size']):
                    raise RuntimeError('File size mismatch.')

def torrent_download(id,folder,ext,update,torrent_url=None,torrent_shared=False,torrent_hash=None):
    import qbt
    # qBittorrent belongs to the host, like its Prowlarr.
    if not profiles.uses_host():raise RuntimeError('This connection is no longer shared.')
    digest=torrent_hash if re.fullmatch('[a-f0-9]{40}',torrent_hash or '') else ''
    existing=qbt.request('info',hash=digest) if digest else None
    if not existing:
        update(None,'Fetching authenticated torrent from Prowlarr')
        raw=torrent_payload(id,torrent_url,torrent_shared)
        digest=qbt.add_file(raw,'mam-'+qbt.info_hash(raw)[:12]+'.torrent')
        update(4,'Torrent added to qBittorrent · waiting for the book files')
    else:
        update(4,'Using the torrent already in qBittorrent')
    deadline=time.monotonic()+7*24*3600
    found_deadline=time.monotonic()+30
    while True:
        update.check()
        info=qbt.request('info',hash=digest)
        if not info:
            if time.monotonic()<found_deadline:
                time.sleep(1)
                continue
            raise RuntimeError('qBittorrent did not show the newly added torrent.')
        state=info.get('state')
        if state in ('error','missingFiles'):raise RuntimeError('qBittorrent cannot save this torrent. Check the /seed folder and free space.')
        report = getattr(update, 'torrent_stats', None)
        if report:
            report({key: int(info.get(key) or 0) for key in ('dlspeed','upspeed','downloaded','size','num_seeds')})
        progress=float(info.get('progress') or 0)
        if progress>=1 and (info.get('completion_on') or 0)>0:break
        if time.monotonic()>=deadline:raise RuntimeError('qBittorrent download timed out.')
        left=max(0,int(info.get('size',0)*(1-progress)))
        word='paused' if state=='stoppedDL' else 'waiting for seeders' if state=='stalledDL' else 'downloading'
        update(min(89,4+int(progress*85)),f'qBittorrent {word} · {progress:.0%} · {left//1048576} MiB left')
        time.sleep(2)
    update(90,'Copying completed files while qBittorrent keeps seeding')
    content=Path(info.get('content_path') or '')
    seedroot=Path('/seed').resolve()
    if not content.is_absolute() or not content.resolve().is_relative_to(seedroot):
        raise RuntimeError('qBittorrent returned an unsafe content path.')
    copied=0
    for row in qbt.request('files',hash=digest):
        name=row.get('name') or ''
        relative=Path(name)
        candidates=[content] if content.is_file() else [content/relative,content.parent/relative]
        source=next((path.resolve() for path in candidates if path.is_file() and not path.is_symlink()
                     and path.resolve().is_relative_to(seedroot)),None)
        if not source or source.suffix.lower() not in ext:continue
        target=folder/(f'{copied:05d} '+source.name)
        shutil.copyfile(source,target);copied+=1
    if not copied:raise UsenetFailed('Torrent finished, but it contains no supported book files.')
    update(91,'Book files copied · seeding continues in qBittorrent')

def torrent_payload(id,url=None,shared=False):
    if not profiles.uses_host():raise RuntimeError('This connection is no longer shared.')
    if url:
        raw=conn.fetch(url,32<<20,shared=shared)
        if not raw.startswith(b'd'):raise RuntimeError('Prowlarr did not return a torrent file.')
        return raw
    with _lock:
        expiry,ref=_refs.get(id,(0,None))
    if expiry<=time.monotonic() or not ref or ref[0]!='torrent':
        raise RuntimeError('Torrent result expired. Search again.')
    raw=conn.fetch(ref[1],32<<20,shared=True)
    if not raw.startswith(b'd'):raise RuntimeError('Prowlarr did not return a torrent file.')
    return raw


def nzb(id):
    """The NZB behind a Usenet search result, for streaming."""
    with _lock:
        expiry, ref = _refs.get(id, (0, None))
    if expiry <= time.monotonic():
        raise RuntimeError('Result expired. Search again.')
    if ref[0] not in ('nzb','direct','shared-nzb') or ref[0]!='direct' and not profiles.uses_host():
        raise UsenetFailed('Only Usenet releases can be streamed')
    try:data=conn.fetch(ref[1],64<<20,shared=ref[0]=='shared-nzb') if ref[0]!='nzb' else _fetch(ref[1],64<<20)
    except Exception:raise UsenetFailed('NZB download failed · Check indexer or TLS') from None
    if b'<nzb' not in data[:65536]:raise UsenetFailed('Invalid NZB file')
    return data

def extensions(kind):
    return AUDIO if kind=='audio' else COMIC|{'.pdf'} if kind=='comic' else EBOOK-COMIC

def download(id, folder,kind,update,torrent_url=None,torrent_shared=False,torrent_hash=None):
    if torrent_url:
        folder=Path(folder)
        folder.mkdir(parents=True,exist_ok=True)
        if folder.is_symlink() or any(folder.iterdir()):raise RuntimeError('Destination folder must be empty.')
        return torrent_download(id,folder,extensions(kind),update,torrent_url,torrent_shared,torrent_hash)
    with _lock:
        expiry, ref = _refs.get(id, (0, None))
    if expiry <= time.monotonic():
        raise RuntimeError('Result expired. Search again.')
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    if folder.is_symlink() or any(folder.iterdir()):
        raise RuntimeError('Destination folder must be empty.')
    try:
        _stage(*ref, folder,extensions(kind),update)
    except RuntimeError:
        raise
    except Exception:
        raise RuntimeError('Download failed. Check provider and free space.') from None

def torrent_link(id):
    """Return a short-lived tracker download URL from this profile's latest search."""
    with _lock:
        expiry, ref = _refs.get(id, (0, None))
    if expiry <= time.monotonic() or not ref or ref[0] != 'torrent':
        raise RuntimeError('Torrent result expired. Search again.')
    return ref[1]

def librivox(q,lang):
    term=re.sub(r'[^\w -]',' ',q).strip()
    if not term:return
    query='collection:librivoxaudio AND (title:("'+term+'") OR creator:("'+term+'"))'
    query+=dict(de=' AND language:(ger OR deu)',en=' AND language:eng').get(lang,'')
    r=requests.get('https://archive.org/advancedsearch.php',params={'q':query,'fl[]':['identifier','creator','title','language'],'rows':16,'output':'json'},timeout=12)
    for x in r.json()['response']['docs']:
        if re.fullmatch('[a-zA-Z0-9._-]+',x['identifier']):
            yield _result(str(x.get('creator',''))+' - '+x['title'],0,'LibriVox · '+str(x.get('language','')),('lv',x['identifier']))

def archive(ident,folder,update):
    from urllib.parse import quote
    r=requests.get('https://archive.org/metadata/'+ident,timeout=30)
    files=[f for f in r.json()['files'] if f['name'].lower().endswith('.mp3') and f.get('source')=='original']
    if sum(int(f['size']) for f in files)>6*1024**3:raise RuntimeError('Recording too large')
    def transfer(pair):
        i,f=pair
        with requests.get('https://archive.org/download/'+ident+'/'+quote(f['name']),stream=True,timeout=90) as r:
            r.raise_for_status()
            with (folder/('%04d.mp3'%i)).open('wb') as out:
                for block in r.iter_content(262144):
                    update.check();out.write(block)
                if out.tell()!=int(f['size']):raise RuntimeError('Incomplete recording')
    with profiles.Pool(3) as pool:
        for i,_ in enumerate(pool.map(transfer,enumerate(files)),1):
            update(int(90*i/len(files)),f'{i} of {len(files)} files')
