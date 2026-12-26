import re,subprocess,tempfile,zipfile
import xml.etree.ElementTree as ET
from functools import lru_cache

from langdetect import detect_langs, DetectorFactory, LangDetectException
from langdetect.detector_factory import init_factory

# The library publishes its global factory before it loads the language profiles.
# Initialize it before catalog and rating threads can both enter it.
DetectorFactory.seed = 0
init_factory()

# ISO 639-1, common ISO 639-2 aliases, and names found in release titles.
SUPPORTED={
 'de':('deu','ger','german','deutsch(?:e|er|es)?'),
 'en':('eng','english','englisch'),
 'fr':('fra','fre','french','français','französisch','franzoesisch'),
 'es':('spa','spanish','español','spanisch'),
 'it':('ita','italian','italiano','italienisch'),
 'pt':('por','portuguese','português','portugiesisch'),
 'nl':('nld','dut','dutch','nederlands','niederländisch'),
 'pl':('pol','polish','polski','polnisch'),
 'ru':('rus','russian','russisch','русский'),
 'uk':('ukr','ukrainian','ukrainisch','українська'),
 'ja':('jpn','japanese','japanisch','日本語'),
 'ko':('kor','korean','koreanisch','한국어'),
 'zh':('zho','chi','chinese','chinesisch','中文'),
 'ar':('ara','arabic','arabisch','العربية'),
 'hi':('hin','hindi'),
 'sv':('swe','swedish','schwedisch','svenska'),
 'da':('dan','danish','dänisch','dansk'),
 'no':('nor','norwegian','norwegisch','norsk'),
 'fi':('fin','finnish','finnisch','suomi'),
 'tr':('tur','turkish','türkisch','türkçe'),
}
_NAMES={lang:re.compile(r'(?<![^\W_])(?:'+'|'.join(names)+r')(?![^\W_])',re.I) for lang,names in SUPPORTED.items()}

def identify(item,own=()):
    """The single language a release states. `own` holds words of the book's title, which state nothing."""
    title=item['title']
    if item['source'].startswith('LibriVox'):title,own=item['source'],()
    declared=(item.get('declared') or '').strip()
    combined=title+' '+declared
    if re.search(r'\b(multi(?:lingual)?|bilingual|dual)\b',combined,re.I):return ''
    marks=set()
    for lang,pattern in _NAMES.items():
        if pattern.search(declared) or re.fullmatch(lang+r'(?:[-_][a-z0-9]+)*',declared,re.I):marks.add(lang)
        if any(m[0].casefold() not in own for m in pattern.finditer(title)):marks.add(lang)
        # Two-letter codes are only accepted when explicitly separated as a release tag.
        if lang not in own and (re.search(r'(?:^|[.\[(_-])'+lang+r'(?:$|[.\])_-])',title,re.I) or re.search(r'\b'+lang.upper()+r'\b',title)):
            marks.add(lang)
    return marks.pop() if len(marks)==1 else ''

# Standalone audio demuxers. Playlist inputs may open other URLs or files.
AUDIO_DEMUXERS = 'aac,aiff,asf,au,flac,matroska,webm,mov,mp4,m4a,3gp,3g2,mj2,mp3,ogg,wav,w64'


def audio_sample(file,fraction):
    duration=float(subprocess.check_output(['ffprobe','-v','error','-protocol_whitelist','file','-format_whitelist',AUDIO_DEMUXERS,'-show_entries','format=duration','-of','csv=p=0',str(file)],timeout=15))
    with tempfile.TemporaryDirectory() as td:
        wav=td+'/sample.wav'
        subprocess.run(['ffmpeg','-nostdin','-v','error','-ss',str(max(0,(duration-29)*fraction)),'-protocol_whitelist','file','-format_whitelist',AUDIO_DEMUXERS,'-i',str(file),'-map','0:a:0','-t','29','-ac','1','-ar','16000',wav],timeout=30,check=True)
        result=subprocess.run(['whisper-cli','-t','2','-m','/settings/tiny.bin','-dl','-f',wav],capture_output=True,timeout=60,text=True)
        m=re.search(r'auto-detected language:\s*(\w+)\s*\(p\s*=\s*([0-9.]+)',result.stderr+result.stdout)
        if m:return m[1],float(m[2])
    return '',0

def verify(files,kind,lang,update):
    if not lang:return
    update(93,'Checking language')
    if kind in ('ebook','comic'):
        for f in files:
            if f.suffix.lower()!='.epub':continue
            with zipfile.ZipFile(f) as z:
                for name in z.namelist():
                    if name.lower().endswith('.opf') and z.getinfo(name).file_size<2**20:
                        flags={i.text.lower().split('-')[0] for i in ET.fromstring(z.read(name)).findall('.//{*}language') if i.text}
                        allowed={lang,*SUPPORTED.get(lang,())[:2]}
                        if flags and not flags.issubset(allowed):raise RuntimeError('Ebook language mismatch · Import stopped')
        return
    good=0
    tracks=sorted((f for f in files if f.is_file()),key=lambda f:f.name)
    tracks=[f for f in tracks if f.stat().st_size>500000] or tracks
    if not tracks:raise RuntimeError('No audio files available for language verification')
    for i,frac in enumerate((.26,.69,.49)):
        update(93+i/2,f'Language check · Sample {i+1}')
        try:detected,confidence=audio_sample(tracks[int(len(tracks)*frac)],frac)
        except (OSError,ValueError,subprocess.SubprocessError):continue
        if confidence<.8:continue
        if detected!=lang:raise RuntimeError('Wrong language detected ('+detected.upper()+') · Import stopped')
        good+=1
        if good==2:return
    raise RuntimeError('Language uncertain · Import stopped')


def catalog_language(book):
    """Infer an edition's language from explicit labels, text, and store market."""
    metadata = book.get('metadata') or {}
    declared = str(book.get('language') or metadata.get('Language') or '')
    title = book.get('title') or ''
    edition = re.search(r'[\[(]([^\])]*(?:edition|ausgabe|édition)[^\])]*|ungekürzt|unabridged)[\])]', title, re.I)
    label = edition[1] if edition else ''
    if declared or label:
        source = identify(dict(title=label, source='', declared=declared))
        if source:
            return source if source in ('de', 'en', 'fr') else ''
    if re.search(r'\bungekürzt\b', title, re.I):
        return 'de'
    market = str(book.get('market') or '').lower()
    fallback = {'de': 'de', 'at': 'de', 'fr': 'fr', 'gb': 'en', 'us': 'en',
                'es': '', 'jp': ''}.get(market, '')
    return _catalog_text((book.get('description') or '')[:1000], title[:250], fallback)


@lru_cache(maxsize=4096)
def _catalog_text(description, title, fallback):
    for text, minimum in ((description, 40), (title, 16)):
        if len(text) < minimum or len(text.split()) < 3:
            continue
        try:
            result = detect_langs(text)[0]
        except LangDetectException:
            continue
        if result.prob >= .90:
            return result.lang if result.lang in ('de', 'en', 'fr') else ''
    return fallback
