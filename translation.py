"""Translated book and comic pages, made on this server.

The models come from Argos Open Tech (OPUS, CC-BY) and are fetched the first time a language is
used. The text of a page never leaves the server."""
import html
import io
import json
import re
import shutil
import subprocess
import tempfile
import threading
import time
import zipfile
from collections import OrderedDict
from pathlib import Path

import requests

store = Path('/settings/translation')
INDEX = 'https://raw.githubusercontent.com/argosopentech/argospm-index/main/index.json'
LANGUAGES = {'de': 'German', 'en': 'English', 'fr': 'French', 'es': 'Spanish', 'it': 'Italian', 'pt': 'Portuguese',
             'nl': 'Dutch', 'pl': 'Polish', 'tr': 'Turkish', 'ja': 'Japanese'}
IDLE = 900
_lock = threading.RLock()
_loaded: dict[tuple[str, str], list] = {}
_fetching: dict[tuple[str, str], dict] = {}
_texts: OrderedDict[tuple[str, str, str], str] = OrderedDict()


class Unavailable(Exception):
    pass


class Preparing(Exception):
    """The model of a language is still being downloaded."""


def available():
    try:
        import ctranslate2  # noqa: F401
        import sentencepiece  # noqa: F401
        return True
    except ImportError:
        return False


# ---- Models ----

def _folder(pair):
    return store / '-'.join(pair)


def _download(pair):
    state = _fetching[pair]
    try:
        rows = requests.get(INDEX, timeout=20).json()
        link = next(link for row in rows if (row.get('from_code'), row.get('to_code')) == pair
                    for link in row.get('links') or [] if link.startswith('https://'))
        store.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=store) as temporary:
            archive = Path(temporary) / 'model.zip'
            with requests.get(link, stream=True, timeout=(15, 60)) as response, archive.open('wb') as out:
                response.raise_for_status()
                total, done = int(response.headers.get('Content-Length') or 0), 0
                for block in response.iter_content(1 << 18):
                    done += len(block)
                    if done > 600 << 20:
                        raise ValueError('Model is too large')
                    out.write(block)
                    state['done'] = done / total if total else 0
            target = Path(temporary) / 'model'
            with zipfile.ZipFile(archive) as files:
                for info in files.infolist():
                    # Only what the translator needs, without the archive's own folder name.
                    parts = Path(info.filename).parts
                    if info.is_dir() or '..' in parts or len(parts) < 2 or parts[1] not in ('model', 'sentencepiece.model', 'metadata.json'):
                        continue
                    path = target.joinpath(*parts[1:])
                    path.parent.mkdir(parents=True, exist_ok=True)
                    with files.open(info) as source, path.open('wb') as out:
                        shutil.copyfileobj(source, out)
            if not (target / 'model' / 'model.bin').is_file() or not (target / 'sentencepiece.model').is_file():
                raise ValueError('Model is incomplete')
            shutil.rmtree(_folder(pair), ignore_errors=True)
            target.rename(_folder(pair))
        state['ready'] = True
    except Exception as error:
        print('translation', '-'.join(pair), type(error).__name__, error, flush=True)
        state['error'] = time.monotonic()


def _model(pair):
    import ctranslate2
    import sentencepiece
    with _lock:
        for key, row in list(_loaded.items()):
            if row[2] < time.monotonic() - IDLE:
                del _loaded[key]
        if pair not in _loaded:
            folder = _folder(pair)
            if not (folder / 'model' / 'model.bin').is_file():
                state = _fetching.get(pair)
                if state is None or state.get('error', time.monotonic()) < time.monotonic() - 60:
                    state = _fetching[pair] = dict(done=0)
                    threading.Thread(target=_download, args=(pair,), daemon=True).start()
                if 'error' in state:
                    raise Unavailable('This language cannot be downloaded right now. Try again later.')
                raise Preparing(state['done'])
            _loaded[pair] = [ctranslate2.Translator(str(folder / 'model'), device='cpu', compute_type='int8', intra_threads=2),
                             sentencepiece.SentencePieceProcessor(model_file=str(folder / 'sentencepiece.model')), 0]
        _loaded[pair][2] = time.monotonic()
        return _loaded[pair][:2]


_SENTENCE = re.compile(r'(?<=[.!?…。！？])["»”’\')\]]*\s+(?=["«„“‘\'(\[]*[A-ZÄÖÜÀ-ÝŁŚŻ¿¡0-9])|(?<=[。！？])')


def _run(texts, pair):
    translator, pieces = _model(pair)
    wanted = [t for t in dict.fromkeys(texts) if (pair[0], pair[1], t) not in _texts]
    if wanted:
        # A small batch at a time keeps the memory of a home server free.
        results = translator.translate_batch([pieces.encode(t, out_type=str)[:400] for t in wanted], beam_size=3,
                                             max_batch_size=16, replace_unknowns=True, max_decoding_length=500)
        for text, result in zip(wanted, results):
            _texts[(*pair, text)] = ''.join(result.hypotheses[0]).replace('▁', ' ').strip()
        while len(_texts) > 20000:
            _texts.popitem(last=False)
    return [_texts.get((*pair, t), t) for t in texts]


def translate(texts, source, target):
    """Paragraphs in, paragraphs out. Other pairs go through English."""
    if source == target:
        return list(texts)
    steps = [(source, target)] if 'en' in (source, target) else [(source, 'en'), ('en', target)]
    split = [[s for s in _SENTENCE.split(' '.join(t.split())) if s and s.strip()] for t in texts]
    flat = [s for parts in split for s in parts]
    if not flat:
        return list(texts)
    # Load every model first, so that a missing one is reported before any work.
    for pair in steps:
        _model(pair)
    for pair in steps:
        flat = _run(flat, pair)
    rows = iter(flat)
    return [' '.join(next(rows) for _ in parts) if parts else original for parts, original in zip(split, texts)]


def language_of(text, hint=''):
    from langdetect import DetectorFactory, LangDetectException, detect_langs
    DetectorFactory.seed = 0
    hint = {'german': 'de', 'ger': 'de', 'deu': 'de', 'english': 'en', 'eng': 'en', 'french': 'fr', 'japanese': 'ja'}.get(
        str(hint).casefold(), str(hint).casefold()[:2])
    try:
        best = detect_langs(text[:4000])[0]
        if best.lang in LANGUAGES and (best.prob > .9 or hint not in LANGUAGES):
            return best.lang
    except LangDetectException:
        pass
    return hint if hint in LANGUAGES else 'en'


# ---- Pages ----

def _colour(value):
    return '#%06x' % (value & 0xffffff)


def _paragraphs(page):
    """Text blocks of a page with the look of their first characters."""
    rows = []
    for block in page.get_text('dict')['blocks']:
        lines = [line for line in block.get('lines') or [] if ''.join(s['text'] for s in line['spans']).strip()]
        if block['type'] != 0 or not lines:
            continue
        text = ''
        for line in lines:
            part = ''.join(s['text'] for s in line['spans']).strip()
            text = text[:-1] + part if text.endswith(('-', '\u00ad')) and part[:1].islower() else (text + ' ' + part).strip()
        spans = [s for line in lines for s in line['spans'] if s['text'].strip()]
        first = max(spans, key=lambda s: len(s['text']))
        rows.append(dict(rect=block['bbox'], text=text, size=first['size'], color=first['color'],
                         bold=bool(first['flags'] & 16), italic=bool(first['flags'] & 2),
                         left=min(line['bbox'][0] for line in lines), right=max(line['bbox'][2] for line in lines),
                         first=lines[0]['bbox'][0], lines=len(lines)))
    return rows


def book_page(fitz, document, number, source, target):
    """The same page with translated text in the same places, sizes and colours, as an open PDF."""
    if document.is_pdf:
        result = fitz.open()
        result.insert_pdf(document, from_page=number, to_page=number)
    else:
        result = fitz.open('pdf', document.convert_to_pdf(from_page=number, to_page=number))
    page = result[0]
    rows = [row for row in _paragraphs(page) if re.search(r'[^\W\d_]', row['text'])]
    if not rows:
        result.close()
        return None
    for row, text in zip(rows, translate([row['text'] for row in rows], source, target)):
        row['translated'] = text
    images = [fitz.Rect(i['bbox']) for i in page.get_image_info()]
    for row in rows:
        page.add_redact_annot(fitz.Rect(row['rect']) + (-1, -1, 1, 1), fill=False)
    page.apply_redactions(images=fitz.PDF_REDACT_IMAGE_NONE, graphics=fitz.PDF_REDACT_LINE_ART_NONE)
    # Neighbouring paragraphs flow as one, so a longer translation moves the next one down
    # instead of getting its own smaller letters.
    groups = []
    for row in rows:
        rect = fitz.Rect(row['rect'])
        last = groups[-1] if groups else None
        if last and rect.y0 >= last['rect'].y1 - 2 and min(rect.x1, last['rect'].x1) - max(rect.x0, last['rect'].x0) > 20 \
                and not any(i.y0 >= last['rect'].y1 - 2 and i.y1 <= rect.y0 + 2 for i in images):
            last['gaps'].append(max(0, rect.y0 - last['rect'].y1))
            last['rows'].append(row)
            last['rect'] |= rect
        else:
            groups.append(dict(rect=rect, rows=[row], gaps=[0]))
    page_rect = page.rect
    for index, group in enumerate(groups):
        rect = group['rect']
        below = [g['rect'].y0 for g in groups[index + 1:] if g['rect'].y0 >= rect.y1 - 2] + \
                [i.y0 for i in images if i.y0 >= rect.y1 - 2]
        floor = min(below, default=page_rect.y1 - min(24, max(8, page_rect.height * .03)))
        left, right = min(r['left'] for r in group['rows']), max(r['right'] for r in group['rows'])
        width = max(right, page_rect.x1 - max(8, left - page_rect.x0)) if len(rows) > 1 or right > page_rect.width * .6 else right
        area = fitz.Rect(left, rect.y0, max(width, right), max(floor - 2, rect.y1))
        parts = []
        for row, gap in zip(group['rows'], group['gaps']):
            middle = abs((row['left'] - area.x0) - (area.x1 - row['right'])) < 6 and row['left'] - area.x0 > 8
            indent = row['first'] - row['left'] if row['lines'] > 1 and row['first'] - row['left'] > 4 else 0
            style = (f"font-size:{row['size']:.1f}px;color:{_colour(row['color'])};margin:{gap:.1f}px 0 0 0;line-height:1.22;"
                     f"text-align:{'center' if middle else 'left'};text-indent:{indent:.0f}px;"
                     + ('font-weight:bold;' if row['bold'] else '') + ('font-style:italic;' if row['italic'] else ''))
            parts.append(f'<p style="{style}">{html.escape(row["translated"])}</p>')
        page.insert_htmlbox(area, ''.join(parts), css='*{font-family:serif}', scale_low=0)
    return result


def bubbles(image, language):
    """Lines of lettering on a drawn page, grouped into bubbles. Coordinates are pixels."""
    code = {'en': 'eng', 'de': 'deu', 'ja': 'jpn', 'es': 'spa', 'fr': 'fra', 'it': 'ita'}.get(language, 'eng')
    try:
        found = subprocess.run(['tesseract', 'stdin', 'stdout', '-l', code, '--psm', '11', 'tsv'], input=image,
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=40, check=False)
    except FileNotFoundError:
        raise Unavailable('Text recognition is unavailable on this server.') from None
    except subprocess.TimeoutExpired:
        raise Unavailable('Text recognition took too long.') from None
    lines = OrderedDict()
    for row in found.stdout.decode('utf-8', 'replace').splitlines()[1:]:
        cells = row.split('\t')
        if len(cells) < 12 or cells[0] != '5' or float(cells[10]) < 45 or not cells[11].strip():
            continue
        x, y, w, h = map(int, cells[6:10])
        entry = lines.setdefault(tuple(cells[1:5]), dict(words=[], box=[x, y, x + w, y + h]))
        entry['words'].append(cells[11].strip())
        box = entry['box']
        entry['box'] = [min(box[0], x), min(box[1], y), max(box[2], x + w), max(box[3], y + h)]
    groups = []
    for line in sorted(lines.values(), key=lambda item: item['box'][1]):
        box, text = line['box'], ' '.join(line['words'])
        for group in groups:
            last = group['lines'][-1]
            height = min(last[3] - last[1], box[3] - box[1])
            overlap = min(last[2], box[2]) - max(last[0], box[0])
            if box[1] - last[3] < height * .9 and box[1] > last[1] and overlap > .3 * min(last[2] - last[0], box[2] - box[0]):
                group['text'] = group['text'][:-1] + text if group['text'].endswith('-') else group['text'] + ' ' + text
                group['lines'].append(box)
                old = group['box']
                group['box'] = [min(old[0], box[0]), min(old[1], box[1]), max(old[2], box[2]), max(old[3], box[3])]
                break
        else:
            groups.append(dict(text=text, lines=[box], box=box))
    result = []
    for group in groups:
        if sum(c.isalpha() for c in group['text']) < 3:
            continue
        # Capitals translate badly, and comics use little else.
        if group['text'] == group['text'].upper():
            group['text'] = re.sub(r'\bi\b', 'I', re.sub(r'(^|[.!?…]\s+)(\w)', lambda m: m[1] + m[2].upper(), group['text'].lower()))
        result.append(group)
    return result


def comic_page(fitz, image, groups, source, target):
    if not groups:
        return None
    picture = fitz.Pixmap(image)
    if picture.alpha or picture.colorspace is None or picture.colorspace.n != 3:
        picture = fitz.Pixmap(fitz.csRGB, picture if not picture.alpha else fitz.Pixmap(picture, 0))
    result = fitz.open()
    page = result.new_page(width=picture.width, height=picture.height)
    page.insert_image(page.rect, pixmap=picture)
    for group, text in zip(groups, translate([g['text'] for g in groups], source, target)):
        x0, y0, x1, y1 = group['box']
        height = sum(line[3] - line[1] for line in group['lines']) / len(group['lines'])
        edge = [picture.pixel(min(picture.width - 1, max(0, x)), min(picture.height - 1, max(0, y)))
                for x, y in ((x0 - 3, y0 - 3), (x1 + 3, y0 - 3), (x0 - 3, y1 + 3), (x1 + 3, y1 + 3), ((x0 + x1) // 2, y0 - 4))]
        ground = sorted(edge, key=sum)[len(edge) // 2]
        for line in group['lines']:
            page.draw_rect(fitz.Rect(line) + (-3, -3, 3, 3), color=None, fill=[c / 255 for c in ground])
        area = fitz.Rect(x0, y0, x1, y1) + (-(x1 - x0) * .06, -height * .6, (x1 - x0) * .06, height * .6)
        ink = '#ffffff' if sum(ground) < 360 else '#111111'
        page.insert_htmlbox(area, f'<div style="text-align:center;font-size:{height * .92:.1f}px;line-height:1.12;color:{ink}">'
                                  f'{html.escape(text)}</div>', css='*{font-family:sans-serif;font-weight:bold}', scale_low=0)
    return result
