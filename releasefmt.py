"""Per-account release list: an AIOStreams-style formatter, regex filters and stream expressions."""
import ast
import json
import os
import re
import threading
from pathlib import Path

import regex
import profiles
from flask import jsonify, request

PATH = Path('/settings/release-rules.json')
_lock = threading.Lock()
TEMPLATES = ('name', 'description')
KINDS = ('excluded', 'required', 'preferred')
LISTS = tuple(k + 'Regex' for k in KINDS) + tuple(k + 'Expressions' for k in KINDS)
MAX_OUTPUT = 2000


class RuleError(ValueError):
    pass


# ---- storage ----

def clean(raw):
    """Validate settings sent by the browser."""
    if not isinstance(raw, dict):
        raise RuleError('Invalid settings')
    rules = {}
    for key in TEMPLATES:
        value = raw.get(key, '')
        if not isinstance(value, str) or len(value) > 2000:
            raise RuleError(f'{key.title()} template is too long')
        rules[key] = value.replace('\r', '')
    for key in LISTS:
        value = raw.get(key, [])
        if not isinstance(value, list) or len(value) > 30 or not all(isinstance(x, str) and len(x) <= 300 for x in value):
            raise RuleError('At most 30 lines of 300 characters per list')
        rules[key] = [x.strip() for x in value if x.strip()]
    return rules


def _all():
    try:
        value = json.loads(PATH.read_text(encoding='utf-8'))
        return value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        return {}


def load(user):
    rules = _all().get(user) or {}
    return {**{k: '' for k in TEMPLATES}, **{k: [] for k in LISTS}, **rules}


def save(user, rules):
    with _lock:
        everyone = _all()
        everyone[user] = rules
        partial = PATH.with_suffix('.tmp')
        with open(partial, 'w', opener=lambda p, f: os.open(p, f, 0o600)) as out:
            json.dump(everyone, out)
        partial.replace(PATH)


# ---- what a release looks like to rules and templates ----

_FORMAT = re.compile(r'\b(m4b|mp3|m4a|flac|opus|epub|pdf|mobi|azw3|cbz|cbr)\b', re.I)
_QUALITY = re.compile(r'\b(320\s?kbps|256\s?kbps|192\s?kbps|128\s?kbps|64\s?kbps|lossless|hi.?res|retail|abridged|unabridged|1080p|4k)\b', re.I)


# Words in a release name that describe the file, not the book.
_NOISE = re.compile(r'\b(?:m4b|mp3|m4a|aac|flac|opus|ogg|epub|pdf|mobi|azw3|cbz|cbr|\d{2,3}\s?k(?:bps|bit)?|vbr|cbr|'
                    r'unabridged|abridged|ungek(?:ü|ue)rzte?|gek(?:ü|ue)rzte?|ungek|audiobooks?|h(?:ö|oe)rb(?:u|ü|ue)ch(?:er)?|hoerspiel|hörspiel|'
                    r'e-?books?|web-?rip|nfo|par2|yenc)\b', re.I)
# Tags that are also ordinary words: "The English Patient", "Digital Fortress".
_WORDS = r'(?:german|deutsch(?:e[rs]?)?|ger|english|eng|french|spanish|italian|retail|repost|repack|proper|complete|digital|lossless|hi-?res)'
_AMBIGUOUS = re.compile(r'\b' + _WORDS + r'\b', re.I)
_GAP = '\x01'
# Such a word is a tag when only other tags, a year or punctuation follow it.
_TRAILING = re.compile(r'\b' + _WORDS + r'\b(?=(?:[\s.,+|()\[\]{}\x01–-]|(?:19|20)\d\d(?!\d))*$|[\s.,+|()\[\]{}–-]*(?:(?:19|20)\d\d[\s)\]]*)?\x01)', re.I)


def _denoise(text):
    '''Remove the words that describe the file, but keep the same words inside a title.'''
    text = _BITRATE.sub(_GAP, _NOISE.sub(_GAP, text))
    text = re.sub(r'\[[^\]]*\]|\([^)]*\)|\{[^}]*\}', lambda m: _AMBIGUOUS.sub(_GAP, m[0]), text)
    # Scene releases shout their tags.
    text = _AMBIGUOUS.sub(lambda m: _GAP if m[0].isupper() else m[0], text)
    found = 1
    while found:
        text, found = _TRAILING.subn(_GAP, text)
    return text.replace(_GAP, ' ')
_BITRATE = re.compile(r'(?<!\d)(32|48|56|62|64|80|96|112|128|160|192|224|256|320)\s?k(?:bps|bit)?(?![a-z])', re.I)
_YEAR = re.compile(r'(?<!\d)(19\d\d|20\d\d)(?!\d)')
_NARRATOR = re.compile(r'\b(?:gelesen von|gesprochen von|read by|narrated by)\s+([^-–()\[\]{}|,]{3,40}?)(?=\s*(?:[-–()\[\]{}|,]|$|\b(?:19|20)\d\d\b))', re.I)
_LANGUAGES = {'de': ('🇩🇪', 'Deutsch'), 'en': ('🇬🇧', 'English'), 'fr': ('🇫🇷', 'Français'), 'es': ('🇪🇸', 'Español'),
              'it': ('🇮🇹', 'Italiano'), 'nl': ('🇳🇱', 'Nederlands'), 'ja': ('🇯🇵', '日本語'), 'pl': ('🇵🇱', 'Polski'),
              'pt': ('🇵🇹', 'Português')}


def parse(title):
    """A readable name and the details hidden in a release name."""
    text = re.sub(r'\byEnc\b.*$|[\[(]\s*\d+\s*/\s*\d+\s*[\])]|\.(?:nzb|rar|par2|zip|r\d\d)\b|\.part\d+\b|["\x00-\x1f]', ' ', str(title)[:300], flags=re.I)
    if text.count(' ') < 2:
        # Scene style: dots for spaces and the group at the end.
        text = re.sub(r'-[A-Za-z0-9]{2,12}\s*$', ' ', text.strip()) if re.search(r'[._]', text) else text
        text = re.sub(r'[._]+', ' ', text)
    else:
        text = text.replace('_', ' ')
    narrator = _NARRATOR.search(text)
    bitrate = _BITRATE.search(text)
    reader = ''
    if narrator:
        # The reader's name ends where the file details begin.
        reader = _AMBIGUOUS.split(_NOISE.split(_BITRATE.split(narrator[1])[0])[0])[0].strip(' .')
    years = _YEAR.findall(text)
    edition = 'Ungekürzt' if re.search(r'\b(unabridged|ungek\w*)', text, re.I) else (
        'Gekürzt' if re.search(r'\b(abridged|gek(?:ü|ue)rzt\w*)', text, re.I) else '')
    name = text if not reader else re.sub(r'\b(?:gelesen von|gesprochen von|read by|narrated by)\s+' + re.escape(reader), ' ', text, flags=re.I)
    name = _denoise(name)
    name = re.sub(r'[\[({]\s*(?:19|20)\d\d\s*[\])}]', ' ', name)
    bracketed = re.findall(r'[\[({]\s*((?:19|20)\d\d)\s*[\])}]', text)
    year = bracketed[-1] if bracketed else ''
    if not year and len(years) == 1:
        # A number standing alone after a dash is the title, as in "Orwell - 1984".
        name, found = re.subn(r'(?<=[^-–|\s])\s+' + years[0] + r'(?=\s*(?:$|[-–|\[({]))', ' ', name)
        year = years[0] if found else ''
    name = re.sub(r'[\[({][\W_]*[\])}]', ' ', name)
    name = re.sub(r'\s*[-–|]+(?:\s*[-–|]+)+\s*', ' – ', name)
    name = re.sub(r'\s+[-–|]\s+', ' – ', re.sub(r'\s+', ' ', name)).strip(' -–|.,_+')
    return dict(clean=name or str(title)[:120], bitrate=f'{bitrate[1]} kbps' if bitrate else '',
                year=year, edition=edition,
                narrator=reader)


def facts(row):
    title = str(row.get('title', ''))[:300]
    service, _, indexer = str(row.get('source', '')).partition(' · ')
    fmt, quality = _FORMAT.search(title), _QUALITY.search(title)
    match = row.get('match') or {}
    parsed = parse(title)
    # A language that was only assumed from the search is not shown as fact.
    flag, language_name = _LANGUAGES.get('' if row.get('assumed') else row.get('lang') or '', ('', ''))
    return dict(clean=parsed['clean'], bitrate=parsed['bitrate'], edition=parsed['edition'], narrator=parsed['narrator'],
                flag=flag, languageName=language_name,
                title=title, size=int(row.get('size') or 0), language=row.get('lang') or '',
                format=fmt[1].upper() if fmt else '', quality=quality[1].upper() if quality else '',
                source=service, indexer=indexer, match=match.get('status', ''), author=row.get('sourceAuthor') or '',
                year=', '.join(str(x) for x in match.get('sourceYears', [])) or parsed['year'], assumed=bool(row.get('assumed')),
                kind=row.get('kind') or '')


def _named(line):
    """'/* Name */ rule' -> (name, rule)."""
    found = re.match(r'\s*/\*(.*?)\*/\s*(.*)$', line, re.S)
    return (found[1].strip(), found[2]) if found else ('', line)


# ---- regex ----

def _pattern(text):
    try:
        return regex.compile(text, regex.I)
    except regex.error as e:
        raise RuleError(f'Invalid regex "{text}": {e}') from None


def _matches(pattern, text):
    try:
        return bool(pattern.search(text, timeout=.05))
    except TimeoutError:
        raise RuleError(f'Regex takes too long: {pattern.pattern}') from None


# ---- stream expressions ----

_UNITS = {'B': 1, 'KB': 1000, 'MB': 1000 ** 2, 'GB': 1000 ** 3, 'KIB': 1024, 'MIB': 1024 ** 2, 'GIB': 1024 ** 3}


def _bytes(value):
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return value
    found = re.fullmatch(r'\s*([\d.]+)\s*([KMG]I?B|B)\s*', str(value), re.I)
    if not found:
        raise RuleError(f'Invalid size: {value}')
    return float(found[1]) * _UNITS[found[2].upper()]


def _streams(value):
    if not isinstance(value, list):
        raise RuleError('This function needs a list of streams')
    return value


def _by(field):
    def select(streams, *wanted):
        wanted = {str(x).casefold() for x in wanted}
        return [s for s in _streams(streams) if s['facts'][field].casefold() in wanted]
    return select


def _containing(field):
    def select(streams, *words):
        words = [str(x).casefold() for x in words]
        return [s for s in _streams(streams) if any(w in s['facts'][field].casefold() for w in words)]
    return select


def _size(streams, low=0, high=None):
    low, high = _bytes(low), float('inf') if high is None else _bytes(high)
    return [s for s in _streams(streams) if low <= s['facts']['size'] <= high]


def _regex(streams, *patterns):
    compiled = [_pattern(str(p)) for p in patterns]
    return [s for s in _streams(streams) if any(_matches(p, s['facts']['title']) for p in compiled)]


def _negate(remove, streams):
    gone = {id(s) for s in _streams(remove)}
    return [s for s in _streams(streams) if id(s) not in gone]


def _merge(*groups):
    seen, out = set(), []
    for group in groups:
        for s in _streams(group):
            if id(s) not in seen:
                seen.add(id(s))
                out.append(s)
    return out


def _slice(streams, start, stop=None):
    return _streams(streams)[int(start):None if stop is None else int(stop)]


def _sort(streams, field='size', order='desc'):
    if field not in ('size', 'title', 'year', 'language', 'format', 'indexer'):
        raise RuleError(f'Cannot sort by {field}')
    return sorted(_streams(streams), key=lambda s: s['facts'][field], reverse=order == 'desc')


FUNCTIONS = dict(
    language=_by('language'), format=_by('format'), quality=_by('quality'), service=_by('source'),
    match=_by('match'), indexer=_containing('indexer'), title=_containing('title'), keyword=_containing('title'),
    author=_containing('author'), size=_size, regex=_regex, negate=_negate, merge=_merge, slice=_slice,
    sort=_sort, count=lambda streams: len(_streams(streams)))

_COMPARE = {ast.Eq: lambda a, b: a == b, ast.NotEq: lambda a, b: a != b, ast.Lt: lambda a, b: a < b,
            ast.LtE: lambda a, b: a <= b, ast.Gt: lambda a, b: a > b, ast.GtE: lambda a, b: a >= b,
            ast.In: lambda a, b: a in b, ast.NotIn: lambda a, b: a not in b}
_MATH = {ast.Add: lambda a, b: a + b, ast.Sub: lambda a, b: a - b,
         ast.Mult: lambda a, b: a * b, ast.Div: lambda a, b: a / b}


def _ternary(text):
    """Turn `a ? b : c` into Python's `(b) if (a) else (c)`."""
    depth, quote, question, nested = 0, '', -1, 0
    for i, c in enumerate(text):
        if quote:
            if c == quote and text[i - 1] != '\\':
                quote = ''
        elif c in '"\'':
            quote = c
        elif c in '([':
            depth += 1
        elif c in ')]':
            depth -= 1
        elif depth == 0 and c == '?':
            if question < 0:
                question = i
            else:
                nested += 1
        elif depth == 0 and c == ':' and question >= 0:
            if nested:
                nested -= 1
            else:
                return f'({_ternary(text[question + 1:i])}) if ({text[:question]}) else ({_ternary(text[i + 1:])})'
    return text


def compile_expression(text):
    try:
        return ast.parse(_ternary(text).strip(), mode='eval').body
    except (SyntaxError, ValueError, RecursionError):
        raise RuleError(f'Invalid expression: {text}') from None


def evaluate(tree, names):
    """Run an expression. Only the listed node types and functions exist."""
    def run(node):
        if isinstance(node, ast.Constant) and isinstance(node.value, (str, int, float, bool)):
            return node.value
        if isinstance(node, ast.Name) and node.id in names:
            return names[node.id]
        if isinstance(node, (ast.List, ast.Tuple)):
            return [run(x) for x in node.elts]
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and not node.keywords:
            function = FUNCTIONS.get(node.func.id)
            if not function:
                raise RuleError(f'Unknown function: {node.func.id}')
            return function(*[run(x) for x in node.args])
        if isinstance(node, ast.BoolOp):
            for value in node.values:
                result = run(value)
                if bool(result) == isinstance(node.op, ast.Or):
                    return result
            return result
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.Not):
            return not run(node.operand)
        if isinstance(node, ast.IfExp):
            return run(node.body) if run(node.test) else run(node.orelse)
        if isinstance(node, ast.Compare):
            left = run(node.left)
            for op, part in zip(node.ops, node.comparators):
                right = run(part)
                if type(op) not in _COMPARE or not _COMPARE[type(op)](left, right):
                    return False
                left = right
            return True
        if isinstance(node, ast.BinOp) and type(node.op) in _MATH:
            a, b = run(node.left), run(node.right)
            if not all(isinstance(x, (int, float)) for x in (a, b)):
                raise RuleError('Calculations need numbers')
            return _MATH[type(node.op)](a, b)
        raise RuleError('This expression uses something that is not supported')

    try:
        return run(tree)
    except RuleError:
        raise
    except (TypeError, ValueError, ZeroDivisionError, RecursionError):
        raise RuleError('An expression has wrong arguments') from None


# ---- filtering ----

def _rule_sets(rules, kind, streams, names):
    """(name, ids of matching streams) for every expression, then every regex, of one kind."""
    out = []
    for line in rules[kind + 'Expressions']:
        name, text = _named(line)
        result = evaluate(compile_expression(text), names)
        out.append((name, {id(s) for s in _streams(result)}))
    for line in rules[kind + 'Regex']:
        name, text = _named(line)
        pattern = _pattern(text)
        out.append((name, {id(s) for s in streams if _matches(pattern, s['facts']['title'])}))
    return out


def select(rules, rows, book=None):
    """Filter and order releases. Returns (rows, number hidden)."""
    streams = [dict(row=row, facts=facts(row), preferred='') for row in rows]
    book = book or {}

    def names():
        return dict(streams=streams, title=str(book.get('title', '')), author=str(book.get('author', '')),
                    year=str(book.get('year', '')), queryType=str(book.get('kind', '')), true=True, false=False)

    for _, ids in _rule_sets(rules, 'excluded', streams, names()):
        streams = [s for s in streams if id(s) not in ids]
    required = _rule_sets(rules, 'required', streams, names())
    if required:
        wanted = set().union(*(ids for _, ids in required))
        streams = [s for s in streams if id(s) in wanted]
    preferred = _rule_sets(rules, 'preferred', streams, names())

    def rank(stream):
        for position, (name, ids) in enumerate(preferred):
            if id(stream) in ids:
                stream['preferred'] = name
                return position
        return len(preferred)

    streams.sort(key=rank)
    return streams, len(rows) - len(streams)


# ---- formatter ----

def _split(text, separator):
    """Split outside quotes, braces and brackets."""
    parts, depth, quote, last, i = [], 0, '', 0, 0
    while i < len(text):
        c = text[i]
        if c == '\\':
            i += 2
            continue
        if quote:
            if c == quote:
                quote = ''
        elif c in '"\'' and (depth or separator != '::' or text[:i].rstrip().endswith(('(', ',', '['))):
            quote = c
        elif c in '{[(':
            depth += 1
        elif c in '}])':
            depth -= 1
        elif not depth and text.startswith(separator, i):
            parts.append(text[last:i])
            i += len(separator)
            last = i
            continue
        i += 1
    parts.append(text[last:])
    return parts


def _closing(text, start):
    """Index of the brace that closes the one at `start`."""
    depth, quote, i = 0, '', start
    while i < len(text):
        c = text[i]
        if c == '\\':
            i += 2
            continue
        if quote:
            # A branch string may hold nested variables with their own quotes.
            if c == '{':
                end = _closing(text, i)
                if end > 0:
                    i = end + 1
                    continue
            if c == quote:
                quote = ''
        elif c in '"\'':
            quote = c
        elif c == '{':
            depth += 1
        elif c == '}':
            depth -= 1
            if not depth:
                return i
        i += 1
    return -1


def _literal(text):
    text = text.strip()
    if len(text) >= 2 and text[0] in '"\'' and text[-1] == text[0]:
        text = text[1:-1]
    return text.replace('\\"', '"').replace("\\'", "'")


def _human(value):
    size = float(value)
    for unit in ('B', 'KB', 'MB', 'GB'):
        if size < 1000 or unit == 'GB':
            return f'{size:.0f} {unit}' if unit in ('B', 'KB') else f'{size:.1f} {unit}'
        size /= 1000


def _condition(value, text):
    text = text.strip()
    present = value not in ('', None, [], 0, False)
    if text == 'exists':
        return present
    if text == 'istrue':
        return value is True
    if text == 'isfalse':
        return value is False
    shown = ', '.join(value) if isinstance(value, list) else str(value)
    found = re.fullmatch(r'in\((.*)\)', text, re.S)
    if found:
        return shown.casefold() in {_literal(x).casefold() for x in _split(found[1], ',')}
    for sign in ('>=', '<=', '>', '<'):
        if text.startswith(sign):
            try:
                a, b = float(value), _bytes(text[len(sign):]) if re.search(r'[a-z]', text, re.I) else float(text[len(sign):])
            except (TypeError, ValueError):
                return False
            return {'>=': a >= b, '<=': a <= b, '>': a > b, '<': a < b}[sign]
    wanted = _literal(text[1:]).casefold()
    if text[:1] == '=':
        return shown.casefold() == wanted
    if text[:1] == '~':
        return wanted in shown.casefold()
    if text[:1] == '$':
        return shown.casefold().startswith(wanted)
    if text[:1] == '^':
        return shown.casefold().endswith(wanted)
    raise RuleError(f'Unknown condition: {text}')


def _modify(value, text):
    found = re.fullmatch(r'\s*(\w+)\s*(?:\((.*)\))?\s*', text, re.S)
    if not found:
        raise RuleError(f'Unknown modifier: {text}')
    name, args = found[1].lower(), [_literal(x) for x in _split(found[2], ',')] if found[2] is not None else []
    if name == 'default':
        return value if value not in ('', None, []) else (args[0] if args else '')
    if value in ('', None, []):
        return value
    if name == 'join':
        return (args[0] if args else ', ').join(value) if isinstance(value, list) else value
    if name == 'length':
        return len(value if isinstance(value, (list, str)) else str(value))
    if name == 'first':
        return value[0] if isinstance(value, list) else value
    if name in ('bytes', 'bytes2'):
        return _human(value) if isinstance(value, (int, float)) else value
    text_value = ', '.join(value) if isinstance(value, list) else str(value)
    if name == 'upper':
        return text_value.upper()
    if name == 'lower':
        return text_value.lower()
    if name == 'title':
        return text_value.title()
    if name == 'trim':
        return text_value.strip(args[0] if args else None)
    if name == 'truncate' and args and args[0].isdigit():
        limit = int(args[0])
        return text_value if len(text_value) <= limit else text_value[:limit].rstrip() + '…'
    if name == 'replace' and len(args) == 2 and args[0]:
        return text_value.replace(args[0], args[1])[:MAX_OUTPUT]
    raise RuleError(f'Unknown modifier: {text}')


_REMOVE = '\0'
_FOREIGN = ('stream', 'addon', 'service', 'config', 'metadata', 'debug')
_ALIASES = {
    'stream.filename': 'title', 'stream.foldername': 'title', 'stream.title': 'clean', 'stream.size': 'size',
    'stream.quality': 'quality', 'stream.year': 'year', 'stream.indexer': 'indexer', 'stream.encode': 'format',
    'stream.languages': 'languageName', 'stream.languageemojis': 'flag', 'stream.releasegroup': 'author',
    'addon.name': 'source', 'service.name': 'source', 'service.shortname': 'source', 'metadata.title': 'clean',
}


def _expression(body, data, depth):
    """One {...}. Returns (text, had a value)."""
    body = body.strip()
    if body == 'tools.newLine':
        return '\n', True
    if body == 'tools.removeLine':
        return _REMOVE, True
    branches = None
    if body.endswith(']'):
        level = 0
        for i in range(len(body) - 1, -1, -1):
            level += {']': 1, '[': -1}.get(body[i], 0)
            if not level:
                branches = _split(body[i + 1:-1], '||')
                body = body[:i]
                break
    parts = _split(body, '::')
    values, condition_results, joins = [], [], []
    value, tests, index = None, [], 0

    def lookup(name):
        section, _, key = name.strip().partition('.')
        section, key = section.lower(), key.lower()
        if section in _FOREIGN:
            # AIOStreams names: use ours where one fits, otherwise there is simply no value.
            if not re.fullmatch(r'\w+', key):
                return None
            alias = _ALIASES.get(f'{section}.{key}')
            return data['release'].get(alias, '') if alias else ''
        group = data.get(section)
        if group is None:
            return None
        return next((v for k, v in group.items() if k.lower() == key), None)

    first = lookup(parts[0])
    if first is None:
        raise RuleError(f'Unknown variable: {parts[0].strip()}')
    value = first
    result, operator = None, None

    def combine(left, right):
        if left is None:
            return right
        return left and right if operator == 'and' else left or right if operator == 'or' else left != right

    for part in parts[1:]:
        word = part.strip()
        if word in ('and', 'or', 'xor'):
            operator = word
        elif operator and lookup(word) is not None and '.' in word:
            value = lookup(word)
        elif re.match(r'(exists|istrue|isfalse|in\(|>=|<=|[><=~$^])', word):
            result = combine(result, _condition(value, word))
        else:
            value = _modify(value, word)
    if branches is not None:
        if result is None:
            result = value is True
        choice = 0 if result else 2 if len(branches) > 2 and value in (None, '') else 1
        chosen = branches[choice] if choice < len(branches) else ''
        return _render(_literal(chosen), data, depth + 1)[0], True
    if result is not None:
        return ('true' if result else 'false'), True
    shown = ', '.join(value) if isinstance(value, list) else str(value)
    return shown, value not in ('', None, [])


def _render(template, data, depth=0):
    if depth > 5:
        raise RuleError('Conditions are nested too deeply')
    out, filled, i, length = [], True, 0, 0
    while i < len(template):
        c = template[i]
        if c == '{':
            optional = template.startswith('{?', i)
            end = template.find('?}', i + 2) if optional else _closing(template, i)
            if end < 0:
                raise RuleError('A { is not closed')
            if optional:
                text, complete = _render(template[i + 2:end], data, depth + 1)
                if not complete:
                    text = ''
                i = end + 2
            else:
                text, present = _expression(template[i + 1:end], data, depth)
                filled = filled and present
                i = end + 1
        else:
            text = c
            i += 1
        out.append(text)
        length += len(text)
        if length > MAX_OUTPUT:
            break
    return ''.join(out)[:MAX_OUTPUT], filled


def render(template, data):
    try:
        text = _render(template, data)[0]
    except RecursionError:
        raise RuleError('Conditions are nested too deeply') from None
    return '\n'.join(line for line in text.split('\n') if _REMOVE not in line and line.strip())


DEFAULTS = dict(
    name='{release.preferred::exists["★ "||""]}{release.name}',
    description='{release.format}{? · {release.bitrate}?}{? · {release.edition}?}{? · {release.size::>0["{release.size::bytes}"||""]}?}\n'
                '{? {release.flag} {release.languageName}?}{? · {release.year}?}{? · 🎙 {release.narrator}?}\n'
                '{release.indexer::exists["{release.indexer}"||"{release.source}"]}')


def _data(stream, book):
    info = dict(stream['facts'], preferred=stream['preferred'])
    book = {k: str((book or {}).get(k, '') or '') for k in ('title', 'author', 'year', 'kind')}
    # A sure match is named like the catalog; anything else keeps its own, cleaned up name.
    sure = info['match'] in ('confirmed', 'plausible', 'title') and book['kind'] in ('audio', 'ebook')
    info['name'] = ' – '.join(x for x in (book['title'], book['author']) if x) if sure and book['title'] else info['clean']
    return dict(release=info, book=book)


def _shown(rules, data):
    out = {}
    for key in TEMPLATES:
        text = render(rules[key].strip() and rules[key] or DEFAULTS[key], data)
        # Separators left over where a value was missing.
        out[key] = '\n'.join(filter(None, (line.strip(' ·') for line in text.split('\n'))))
    return out


def apply(user, rows, book=None):
    """The account's rules applied to search results. Returns (rows, hidden, warning)."""
    rules = load(user)
    plain = {**load(''), 'name': '', 'description': ''}
    warnings = []
    try:
        streams, hidden = select(rules, rows, book)
    except RuleError as e:
        warnings.append(f'Release list filters were ignored: {e}')
        streams, hidden = select(plain, rows, book)
    try:
        shown = [_shown(rules, _data(s, book)) for s in streams]
    except RuleError as e:
        warnings.append(f'Release list layout was ignored: {e}')
        shown = [_shown(plain, _data(s, book)) for s in streams]
    return [dict(s['row'], display=d) for s, d in zip(streams, shown)], hidden, ' · '.join(warnings)


SAMPLES = [
    dict(title='Brandon Sanderson - Mistborn 01 Unabridged 2019 M4B 64kbps', size=640_000_000, source='Usenet · Indexer A',
         lang='en', kind='audio', match=dict(status='confirmed', sourceYears=[2019])),
    dict(title='Brandon Sanderson - Kinder des Nebels Hoerbuch MP3 128kbps', size=910_000_000, source='Usenet · Indexer B',
         lang='de', kind='audio', match=dict(status='plausible', sourceYears=[])),
    dict(title='Mistborn abridged sample MP3', size=45_000_000, source='TorBox Cache', lang='', kind='audio',
         match=dict(status='possible', sourceYears=[]))]


def install(app):
    @app.post('/rules')
    def release_rules():
        user = profiles.request_key()
        action = request.json.get('action', 'load')
        if action == 'load':
            stored = load(user)
            return jsonify(rules={**stored, **{k: stored[k] or DEFAULTS[k] for k in TEMPLATES}})
        try:
            rules = clean(request.json.get('rules'))
            rows = list(request.user.get('results', {}).values())[:40] or SAMPLES
            # Run everything once, so mistakes show up here and not during a search.
            streams, hidden = select(rules, rows)
            preview = []
            for stream in streams[:5] or [dict(facts=facts(SAMPLES[0]), preferred='')]:
                book = dict(title='Mistborn', author='Brandon Sanderson', year='2006', kind='audio')
                preview.append(dict(_shown(rules, _data(stream, book)), title=stream['facts']['title']))
        except RuleError as e:
            return jsonify(error=str(e)), 400
        if action == 'save':
            save(user, rules)
        elif action != 'preview':
            return jsonify(error='Unknown action'), 400
        return jsonify(rules=rules, preview=preview, hidden=hidden, total=len(rows))
