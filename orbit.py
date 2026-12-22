from pathlib import Path
import requests
import languages

def search(q,kind,lang):
    if not Path('/settings/orbit.key').exists():return []
    key=Path('/settings/orbit.key').read_text().strip()
    r=requests.post('http://bookorbit-app:3000/api/v1/libraries/1/books',
        headers={'X-API-Key':key},json={'q':q,'pagination':{'page':0,'size':50},'collapseSeries':False,'collapseLinked':False},timeout=5)
    r.raise_for_status()
    out=[]
    for b in r.json()['items']:
        files=[f for f in b.get('files') or [] if isinstance(f,dict) and f.get('format')]
        if not files or not b.get('title') or b.get('status')=='missing':continue
        fmt='audio' if any('.'+f['format'].lower() in {'.mp3','.m4b','.m4a','.opus','.ogg','.flac','.aac','.wav'} for f in files) else 'ebook'
        if fmt=='ebook' and any(f['format'].lower() in ('cbz','cbr') for f in files):fmt='comic'
        language=(b.get('language') or '').lower().split('-')[0]
        code=next((k for k,names in languages.SUPPORTED.items() if language==k or language in names[:2] or language in names[2:]),'')
        if (lang and code!=lang) or (kind and fmt!=kind):continue
        out.append(dict(orbit=int(b['id']),title=b['title'],source='BookOrbit · In your library',kind=fmt,lang=code,
                        author=', '.join((a if isinstance(a,str) else a.get('name') or '') for a in b.get('authors') or [] if isinstance(a,(dict,str))),size=sum(f.get('sizeBytes') or 0 for f in files)))
    return out
