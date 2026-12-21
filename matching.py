"""Conservative release matching. Metadata agreement is evidence, not proof."""
import re,unicodedata

VOLUME=re.compile(r'\b(?:vol(?:ume)?|band|bd|tome|tomo|v)[ ._-]*0*(\d+)\b',re.I)
def tokens(value):
    s=unicodedata.normalize('NFKC',str(value or '')).casefold()
    s=s.replace('ä','ae').replace('ö','oe').replace('ü','ue').replace('ß','ss')
    s=VOLUME.sub(lambda m:' volume'+str(int(m[1]))+' ',s)
    return re.findall(r'[^\W_]+',s,flags=re.UNICODE)

def queries(title,kind):
    clean=' '.join(re.findall(r'[^\W_]+',title,flags=re.UNICODE))
    if kind!='comic':return [title,clean]
    no_volume=VOLUME.sub(' ',title)
    main=' '.join(re.findall(r'[^\W_]+',no_volume,flags=re.UNICODE))
    parts=re.split(r':|\s+[–—-]\s+',no_volume,maxsplit=1)
    subtitle=' '.join(re.findall(r'[^\W_]+',parts[1],flags=re.UNICODE)) if len(parts)>1 else ''
    return list(dict.fromkeys(t for t in (main,clean,subtitle if len(subtitle.split())>=2 else '') if t))

NOISE=set('audiobook audiobooks hörbuch hoerbuch audiobookcollection unabridged abridged ungekürzt gekürzt ungek% retail proper repack complete collection digital comics comic magazine ebook hybrid marvel dc bitbook roman neuuebersetzung neue uebersetzung paperback tpb hc cd cds mp3 m4b m4a flac opus epub pdf mobi azw3 cbz cbr kbps kbit deutsch german english englisch french français spanish italiano multi web download audiobook english german edition ausgabe verlag read by narrated narrator gelesen von deutschsprachig'.split())
YEAR=re.compile(r'^(?:18|19|20)\d{2}$')

def match(x,b):
    release=x.get('title') or ''
    release=re.sub(r'\((?:[^)]*(?:empire|phd|digital|scan|retail|ebook|cbr|cbz)|[a-z])\)', ' ', release, flags=re.I)
    raw=tokens(release)
    if b.get('kind')=='manga':raw=[t for t in raw if t!='manga']
    titles=[b.get('title',''),*(b.get('aliases') or [])]
    titles.extend(t for values in (b.get('localizedTitles') or {}).values() for t in values)
    titles+= [re.split(r'[:–—]',t,1)[0] for t in titles if t]
    author=tokens(b.get('author'))
    author_set={w for w in author if len(w)>2}
    names=[part for part in (tokens(a) for a in re.split(r'[,;]',b.get('author') or '')) if part]
    def full_name_match(parts,name):
        return name[-1] in parts and (len(name)==1 or any(w in parts for w in (name[0],name[0][0])))
    years={w for w in tokens(x.get('title')) if YEAR.fullmatch(w)}
    if YEAR.fullmatch(str(x.get('sourceYear') or '')):years.add(str(x['sourceYear']))
    expected=set(re.findall(r'\b(?:18|19|20)\d{2}\b',str((b.get('metadata') or {}).get('Veröffentlicht') or '')))
    if not expected and b.get('year'):expected={str(b['year'])[:4]}
    target_volumes={t for title in titles for t in tokens(title) if t.startswith('volume') and t[6:].isdigit()}
    source_volumes={t for t in raw if t.startswith('volume') and t[6:].isdigit()}
    volume_note=False
    if target_volumes and source_volumes and not source_volumes.issubset(target_volumes):return None
    if source_volumes and not target_volumes:
        # A series volume can be inserted between the series and its subtitle.
        # It remains unverified until the catalog supplies a volume number.
        if b.get('kind')=='manga' or len(tokens(b.get('title')))>=4:
            raw=[t for t in raw if t not in source_volumes]
            volume_note=True
        else:return None
    best=None
    for title in titles:
        ts=tokens(title)
        if not ts:continue
        variants=[ts]
        if any(t.startswith('volume') and t[6:].isdigit() for t in ts) and len(ts)>=4:
            variants.append([t for t in ts if not (t.startswith('volume') and t[6:].isdigit())])
        for ts in variants:
            for i in range(len(raw)-len(ts)+1):
                if raw[i:i+len(ts)]!=ts:continue
                remaining=raw[:i]+raw[i+len(ts):]
                rest=list(remaining)
                bilingual=False
                for alias in titles:
                    at=tokens(alias)
                    if not at or at==ts:continue
                    for j in range(len(rest)-len(at)+1):
                        if rest[j:j+len(at)]==at:
                            rest=rest[:j]+rest[j+len(at):];bilingual=True;break
                extra=[w for w in rest if w not in author_set and w not in NOISE and not YEAR.fullmatch(w)
                       and not re.fullmatch(r'\d+(?:kbps|kbit|bit|khz)',w)]
                if bilingual:extra=[w for w in extra if w not in ('01','1')]
                if any(w.isdigit() or (w.startswith('volume') and w[6:].isdigit()) for w in extra):continue
                structured=tokens(x.get('sourceAuthor'))
                if structured and names and not any(full_name_match(structured,n) for n in names):continue
                author_hit=any(full_name_match(remaining+structured,n) for n in names)
                score=70+15*author_hit+min(5,len(ts))+5*bool(years & expected)-min(35,5*len(extra))
                result=(score,author_hit,extra)
                if best is None or score>best[0]:best=result
    if not best:return None
    score,author_hit,extra=best
    mismatch=bool(years and expected and not years.intersection(expected))
    if mismatch:score-=15
    if len(extra)>3 or score<48:return None
    issues=[]
    if not author_hit:issues.append('Autor nicht in der Quelle bestätigt')
    if mismatch:issues.append('Jahr weicht von der Katalogausgabe ab')
    if extra:issues.append('Zusatz im Quellentitel')
    if not years:issues.append('Quellenjahr unbekannt')
    if volume_note:issues.append('Bandnummer nur in der Quelle angegeben')
    status=('confirmed' if author_hit and not mismatch and not extra and bool(years & expected)
            else 'plausible' if author_hit and not mismatch and not extra
            else 'title' if not mismatch and not extra else 'possible')
    if (volume_note or mismatch) and not extra:
        status='edition'
    return dict(score=score,status=status,issues=issues,sourceYears=sorted(years))

def nearby(x,b):
    # Only offer candidates sharing distinctive title words. Never auto-confirm these.
    stop={'the','a','an','to','of','and','der','die','das','und','von','den','des','vol','volume','band'}
    def meaningful(s):
        return {t for t in tokens(s) if len(t)>2 and t not in stop and not YEAR.fullmatch(t)
                and not (t.startswith('volume') and t[6:].isdigit())}
    wanted=meaningful(b.get('title'))
    found=meaningful(x.get('title'))
    common=wanted & found
    if len(common)<2 or len(common)/max(len(wanted),1)<.6:return None
    return dict(score=30+len(common),status='possible',issues=['Titelähnlichkeit · Ausgabe und Autor prüfen'],sourceYears=sorted(
        t for t in tokens(x.get('title')) if YEAR.fullmatch(t)))

def select(rows,b):
    seen=set();out=[]
    for x in rows:
        key=(x.get('source'),x.get('title'),x.get('size'),x.get('kind'))
        if key in seen:continue
        seen.add(key)
        result=match(x,b) or nearby(x,b)
        if result:out.append(dict(x,match=result))
    return sorted(out,key=lambda x:-x['match']['score'])[:100]
