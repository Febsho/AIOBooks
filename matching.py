"""Conservative release matching. Metadata agreement is evidence, not proof."""
import re,unicodedata

VOLUME=re.compile(r'(?<![^\W_])(?:vol(?:ume)?|book|teil|band|bd|tome|tomo|v)[ ._#-]*0*(\d+)(?![^\W_])',re.I)
JUNK=re.compile(r'(?<![^\W_])(?:samples?|leseprobe|hoerprobe|hörprobe|trailer|password(?:ed)?|keygen)(?![^\W_])',re.I)
SET=re.compile(r'(?<![^\W_])(?:box(?:ed)?[ ._-]*set|complete[ ._-]+(?:collection|series))(?![^\W_])',re.I)
APOSTROPHES=re.compile("['’‘`´]")
def tokens(value):
    s=unicodedata.normalize('NFKC',str(value or '')).casefold()
    s=APOSTROPHES.sub('',s)
    s=s.replace('ä','ae').replace('ö','oe').replace('ü','ue').replace('ß','ss')
    # Release names rarely keep accents.
    s=''.join(c for c in unicodedata.normalize('NFD',s) if not '\u0300'<=c<='\u036f')
    s=VOLUME.sub(lambda m:' volume'+str(int(m[1]))+' ',unicodedata.normalize('NFC',s))
    return re.findall(r'[^\W_]+',s,flags=re.UNICODE)

def words(value):
    """Tokens for comparing a release with a title: "Über", "Ueber" and "Uber" are one word, "&", "and" and "und" none."""
    return [fold(t) for t in tokens(value) if t not in ('and','und')]

def fold(word):
    return word.replace('ae','a').replace('oe','o').replace('ue','u')

ARTICLES={'the','a','an','der','die','das','ein','eine','le','la','les','el'}
# What catalogs add behind a title and release names usually leave out.
EDITION=re.compile(r'\s*(?:[\(\[][^\)\]]*[\)\]]|(?:[:,–—]|\s-)\s*(?:a\s+novel|roman|thriller|unabridged|ungek[üu]rzt(?:e\s+\w+)?|(?:book|band|teil|volume|vol\.)\s*\d+.*))',re.I)

def core(title):
    return EDITION.sub(' ',str(title or '')).strip(' :-–—,') or str(title or '')

def work_title(title):
    """Keep volume numbers when identifying a work, even if a search can omit them."""
    return title if VOLUME.search(title or '') else core(title)

def main_title(title):
    head=re.split(r':|\s+[–—-]\s+',core(title),maxsplit=1)[0].strip()
    return head if any(t not in ARTICLES for t in tokens(head)) else core(title)

def plain(value):
    """A search term as indexers expect it: no punctuation, apostrophes joined."""
    return ' '.join(re.findall(r'[^\W_]+',APOSTROPHES.sub('',unicodedata.normalize('NFC',str(value or ''))),flags=re.UNICODE))

def surname(author):
    first=re.split(r'[,;&]| and | und ',str(author or ''))[0]
    parts=[p for p in plain(first).split() if len(p)>2 and p.casefold() not in ('jr','sr','phd')]
    return parts[-1] if parts else ''

def author_names(author):
    """Keep 'Herbert, Frank' together while allowing lists of full names."""
    for group in re.split(r'[;&]|\s+(?:and|und)\s+',author or '',flags=re.I):
        names=[name.strip() for name in group.split(',') if name.strip()]
        if len(names)==2 and len(names[0].split())==1:
            yield names[1]+' '+names[0]
        else:yield from names

def transliterate(term):
    for a,b in zip('äöüÄÖÜßẞ',('ae','oe','ue','Ae','Oe','Ue','ss','SS')):term=term.replace(a,b)
    return term

def queries(title,kind,author='',localized=(),aliases=(),preferred=False):
    """Search terms in two waves: precise ones first, broader ones only when those find nothing."""
    name=surname(author)
    full=plain(core(title))
    main=plain(main_title(title))
    if kind=='comic':
        full=plain(VOLUME.sub(' ',core(title))) or full
        main=plain(VOLUME.sub(' ',main_title(title))) or main
    local=[plain(core(t)) for t in localized]
    second=[full,plain(title)]
    if preferred and local:
        # The reader asked for another language: its title goes first, the catalog's title waits.
        head=plain(main_title(localized[0])) or local[0]
        first=[head,*([name+' '+head] if name else []),*local[:2]]
        second=[main,*second]
    else:
        first=[main,*local[:2]]
        if name and main:first.append(name+' '+main)
    parts=main.split()
    if len(parts)>1 and parts[0].casefold() in ARTICLES:second.append(' '.join(parts[1:]))
    # Some posts drop the possessive word or spell it apart.
    if APOSTROPHES.search(title):second.append(plain(re.sub(r"\S*['’]s\b",' ',core(title))))
    second+=[plain(core(a)) for a in aliases]+local[2:4]
    if kind=='comic':
        pieces=re.split(r':|\s+[–—-]\s+',VOLUME.sub(' ',core(title)),maxsplit=1)
        if len(pieces)>1 and len(plain(pieces[1]).split())>=2:second.append(plain(pieces[1]))
    def variants(terms):
        out=[]
        for term in terms:
            if not term:continue
            out.append(transliterate(term))
        return list(dict.fromkeys(out))
    first=variants(first)
    bare=[transliterate(''.join(c for c in unicodedata.normalize('NFD',t) if not unicodedata.combining(c))) for t in [main,*local[:1]] if re.search('[äöüÄÖÜ]',t)]
    second=[t for t in dict.fromkeys(bare+variants(second)) if t.casefold() not in {f.casefold() for f in first}]
    return first[:3],second[:4]

NOISE={fold(w) for w in tokens('audiobook audiobooks hörbuch hoerbuch hörbücher audiobookcollection unabridged abridged ungekürzt gekürzt ungek unabr autorenlesung lesung retail proper repack complete collection digital comics comic magazine ebook e book hybrid marvel dc bitbook roman novel neuuebersetzung neue uebersetzung paperback tpb hc cd cds mp3 m4b m4a aac ogg flac opus epub pdf mobi azw azw3 cbz cbr kbps kbit k vbr cbr deutsch german ger deu de english englisch eng en french français spanish italiano multi ml web rip webrip download edition ausgabe auflage verlag read by narrated narrator gelesen von vom der sprecher deutschsprachig yenc nzb repost nmr')}
YEAR=re.compile(r'^(?:18|19|20)\d{2}$')
SEPARATORS=re.compile(r'\s+[-–—|]\s+|[._]-[._]|[\[\](){}"]|\s*[:;/]\s+')

def tidy(release):
    """Strip what posting tools add around a name."""
    release=re.sub(r'\((?:[^)]*(?:empire|phd|digital|scan|retail|ebook|cbr|cbz)|[a-z])\)', ' ', release, flags=re.I)
    release=re.sub(r'\byEnc\b.*$|[\[(]\d+\s*/\s*\d+[\])]|\.(?:nzb|rar|par2|zip)\b',' ',release,flags=re.I)
    # "Some.Title.German.EPUB-GROUP": the last part names the poster.
    if ' ' not in release.strip():release=re.sub(r'(?<=[._])([^._-]+)-[A-Za-z0-9]{2,12}$',r'\1',release.strip())
    return release

def extras(parts,author_set):
    return [w for w in parts if w not in author_set and w not in NOISE and not YEAR.fullmatch(w)
            and not re.fullmatch(r'\d+(?:kbps|kbit|bit|khz|k)',w)]

def stands_alone(release,title,author_set):
    """Whether one part of "Author - Series 01 - Title" is exactly the title, and none continues it."""
    exact=False
    bare=[t for t in title if t not in ARTICLES]
    for segment in SEPARATORS.split(release):
        part=extras(words(segment),author_set-set(title))
        if not part:continue
        trimmed=[t for t in part if t not in ARTICLES]
        if part==title or trimmed==bare:exact=True
        elif any(trimmed[i:i+len(bare)]==bare for i in range(len(trimmed)-len(bare)+1)) and any(not t.isdigit() for t in trimmed if t not in bare):
            return False
    return exact

def match(x,b):
    if JUNK.search(x.get('title') or ''):return None
    if SET.search(x.get('title') or '') and not SET.search(b.get('title') or ''):return None
    release=tidy(x.get('title') or '')
    raw=words(release)
    if b.get('kind')=='manga':raw=[t for t in raw if t!='manga']
    titles=[b.get('title',''),*(b.get('aliases') or [])]
    titles.extend(t for values in (b.get('localizedTitles') or {}).values() for t in values)
    titles+= [work_title(t) for t in titles if t]
    source_volumes={t for t in raw if t.startswith('volume') and t[6:].isdigit()}
    # A numbered series note may be absent, or appear before the book title.
    # Never use just the series prefix to confirm a different subtitle.
    titles+= [main_title(t) for t in titles if t and VOLUME.search(t)
              and (not source_volumes or set(words(t))<=set(raw))]
    titles=list(dict.fromkeys(t for t in titles if t))
    author=words(b.get('author'))
    author_set={w for w in author if len(w)>2}
    names=[part for part in map(words,author_names(b.get('author'))) if part]
    def full_name_match(parts,name):
        return name[-1] in parts and (len(name)==1 or any(w in parts for w in (name[0],name[0][0])))
    years={w for w in tokens(x.get('title')) if YEAR.fullmatch(w)}
    if YEAR.fullmatch(str(x.get('sourceYear') or '')):years.add(str(x['sourceYear']))
    expected=set(re.findall(r'\b(?:18|19|20)\d{2}\b',str((b.get('metadata') or {}).get('Published') or '')))
    if not expected and b.get('year'):expected={str(b['year'])[:4]}
    target_volumes={t for title in titles for t in words(title) if t.startswith('volume') and t[6:].isdigit()}
    volume_note=bool(target_volumes and not source_volumes)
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
        ts=words(title)
        if not ts:continue
        variants=[ts]
        if target_volumes.intersection(ts) and len(ts)>1:
            variants.append([t for t in ts if not (t.startswith('volume') and t[6:].isdigit())])
        for ts in variants:
            for i in range(len(raw)-len(ts)+1):
                if raw[i:i+len(ts)]!=ts:continue
                remaining=raw[:i]+raw[i+len(ts):]
                rest=list(remaining)
                bilingual=False
                for alias in titles:
                    at=words(alias)
                    if not at or at==ts:continue
                    for j in range(len(rest)-len(at)+1):
                        if rest[j:j+len(at)]==at:
                            rest=rest[:j]+rest[j+len(at):];bilingual=True;break
                extra=extras(rest,author_set)
                if bilingual:extra=[w for w in extra if w not in ('01','1')]
                structured=words(x.get('sourceAuthor'))
                if structured and names and not any(full_name_match(structured,n) for n in names):continue
                author_hit=any(full_name_match(remaining+structured,n) for n in names)
                last_name=any(n[-1] in remaining+structured for n in names)
                # A series name and number around the title do not make it another book.
                if extra and (author_hit or (last_name and any(w.isdigit() for w in extra))) and stands_alone(release,ts,author_set):
                    extra=[];author_hit=True
                if any(w.isdigit() or (w.startswith('volume') and w[6:].isdigit()) for w in extra):continue
                score=70+15*author_hit+min(5,len(ts))+5*bool(years & expected)-min(35,5*len(extra))
                result=(score,author_hit,extra)
                if best is None or score>best[0]:best=result
    if not best:return None
    score,author_hit,extra=best
    mismatch=bool(years and expected and not years.intersection(expected))
    if mismatch:score-=15
    if len(extra)>3 or score<48:return None
    issues=[]
    if not author_hit:issues.append('Author unverified')
    if mismatch:issues.append('Year differs from the catalog edition')
    if extra:issues.append('Extra text in the release title')
    if not years:issues.append('Source year unknown')
    if volume_note:issues.append('Volume number only appears in the release' if source_volumes else 'Volume number missing from the release')
    status=('confirmed' if author_hit and not mismatch and not extra and bool(years & expected)
            else 'plausible' if author_hit and not mismatch and not extra
            else 'title' if not mismatch and not extra else 'possible')
    if (volume_note or mismatch) and not extra:
        status='edition'
    return dict(score=score,status=status,issues=issues,sourceYears=sorted(years))

def nearby(x,b):
    # Only offer candidates sharing distinctive title words. Never auto-confirm these.
    wanted_volumes=set(VOLUME.findall(b.get('title') or ''))
    if wanted_volumes and not set(VOLUME.findall(x.get('title') or ''))<=wanted_volumes:return None
    stop={'the','a','an','to','of','and','der','die','das','und','of','den','des','vol','volume','band'}
    def meaningful(s):
        return {t for t in words(s) if len(t)>2 and t not in stop and not YEAR.fullmatch(t)
                and not (t.startswith('volume') and t[6:].isdigit())}
    wanted=meaningful(core(b.get('title')))
    found=meaningful(x.get('title'))
    common=wanted & found
    name=fold((tokens(surname(b.get('author'))) or [''])[0])
    enough=len(common)>=2 and len(common)/max(len(wanted),1)>=.6
    # A one-word title is only worth showing next to its author.
    if not enough and not (common and len(wanted)==1 and name in found):return None
    return dict(score=30+len(common),status='possible',issues=['Similar title · Check edition and author'],sourceYears=sorted(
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
