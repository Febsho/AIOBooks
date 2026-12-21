"""Small, bounded preview cache. Only server-selected Open Library IDs are accepted."""
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import requests

ROOT=Path('/settings/covers')
_pool=ThreadPoolExecutor(4)
_lock=threading.Lock()
_tasks={}
_store=threading.Lock()
_last_clean=0


def cover_id(book):
    hit=re.fullmatch(r'https://covers\.openlibrary\.org/b/id/([1-9]\d{0,9})-[ML]\.jpg',book.get('cover',''))
    return hit[1] if hit else None


def read_image(url):
    with requests.get(url,timeout=(3,6),stream=True,headers={'User-Agent':'AIOBooks/1.0'}) as r:
        if r.status_code!=200:return
        data=bytearray()
        for part in r.iter_content(65536):
            data.extend(part)
            if len(data)>3<<20:return
        if data.startswith(b'\xff\xd8\xff') and len(data)>1500:return bytes(data)


def store(key,data):
    global _last_clean
    with _store:
        ROOT.mkdir(exist_ok=True)
        path=ROOT/(key+'.jpg')
        tmp=path.with_suffix('.tmp')
        tmp.write_bytes(data)
        tmp.replace(path)
        if time.monotonic()-_last_clean<300:return
        _last_clean=time.monotonic()
        size=0
        for f in sorted(ROOT.glob('*.jpg'),key=lambda f:f.stat().st_mtime,reverse=True):
            size+=f.stat().st_size
            if size>512<<20:f.unlink(missing_ok=True)


def fetch(book,key):
    urls=[f'https://covers.openlibrary.org/b/id/{key}-{s}.jpg?default=false' for s in ('M','L')]
    edition=book.get('coverEdition') or ''
    if re.fullmatch(r'OL\d+M',edition):
        urls.append(f'https://covers.openlibrary.org/b/olid/{edition}-M.jpg?default=false')
    for url in urls:
        try:data=read_image(url)
        except requests.RequestException:continue
        if data:
            try:store(key,data)
            except OSError:pass
            return data


def preview(book):
    key=cover_id(book)
    if not key:return None
    try:return (ROOT/(key+'.jpg')).read_bytes()
    except OSError:pass
    with _lock:
        item=_tasks.get(key)
        now=time.monotonic()
        if not item or (item[1].done() and now-item[0]>300):
            for k,(_,future) in list(_tasks.items()):
                if len(_tasks)<128:break
                if future.done():del _tasks[k]
            if len(_tasks)>=128:return None
            item=_tasks[key]=(now,_pool.submit(fetch,book,key))
    future=item[1]
    if not future.done():return False
    return future.result()
