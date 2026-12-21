"""Resolve incomplete German catalog records by exact ISBN using DNB MARC21."""
from functools import lru_cache
import re,unicodedata,xml.etree.ElementTree as ET
import requests

M='{http://www.loc.gov/MARC21/slim}'
def clean(s):
    return unicodedata.normalize('NFC',re.sub(r'[\x00-\x1f\x7f-\x9f]','',s or '')).strip()
def isbn_forms(isbn):
    s=re.sub(r'[^0-9X]','',str(isbn).upper())
    if len(s)==13 and s.isdigit() and s.startswith('978'):
        core=s[3:12];check=(11-sum((10-i)*int(n) for i,n in enumerate(core))%11)%11
        return {s,core+('X' if check==10 else str(check))}
    return {s} if re.fullmatch(r'(?:97[89]\d{10}|\d{9}[0-9X])',s) else set()
@lru_cache(maxsize=512)
def lookup(isbn,title):
    forms=isbn_forms(isbn)
    if not forms:return {}
    try:
        r=requests.get('https://services.dnb.de/sru/dnb',params=dict(version='1.1',operation='searchRetrieve',
            query='isbn='+str(isbn),recordSchema='MARC21-xml',maximumRecords=30),timeout=10)
        r.raise_for_status()
        root=ET.fromstring(r.content)
        records=[]
        for rec in root.iter(M+'record'):
            fields={}
            for f in rec.findall(M+'datafield'):
                fields.setdefault(f.get('tag'),[]).append([(s.get('code'),clean(s.text)) for s in f.findall(M+'subfield')])
            def vals(tag,code):
                return [v for field in fields.get(tag,[]) for c,v in field if c==code and v]
            if not any(re.sub(r'[^0-9X]','',v.upper()) in forms for v in vals('020','a')):continue
            if not any(v.casefold()==clean(title).casefold() for v in vals('245','a')):continue
            authors=vals('100','a')
            if not authors:continue
            names=[]
            for name in authors:
                parts=name.split(',',1)
                names.append((parts[1].strip()+' '+parts[0].strip()) if len(parts)==2 else name)
            aliases=vals('240','a')
            for field in fields.get('700',[]):
                if any(c=='a' and v in authors for c,v in field):
                    aliases.extend(re.sub(r'^Einheitssacht\.?:\s*','',v,flags=re.I) for c,v in field if c=='t')
            records.append(dict(author=', '.join(names),aliases=[v for v in aliases if v],description=' '.join(vals('520','a'))))
        if not records or len({x['author'] for x in records})!=1:return {}
        return dict(author=records[0]['author'],aliases=list(dict.fromkeys(a for r in records for a in r['aliases']))[:10],
                    description=next((r['description'] for r in records if r['description']),''))
    except (requests.RequestException,ET.ParseError,ValueError):return {}
