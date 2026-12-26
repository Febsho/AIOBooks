"""A profile's own folders and automatic series. Titles in a folder are listed like
manga chapters, so every app shows them the way it shows a series."""
import hashlib
import json
import re
import threading
from collections import Counter
from pathlib import Path

from flask import abort, jsonify, request

import profiles

store = Path('/settings/folders.json')
lock = threading.RLock()
_NUMBER = re.compile(
    r'(?:#|\b(?:vol(?:ume)?|band|book|teil|tome|part|chapter|issue|no)\b\.?)\s*0*(\d{1,5}(?:\.\d+)?)\b',
    re.I)
_TRAILING = re.compile(r'^(.*\D)\s+0*(\d{1,4})(?:\s*\(\d{4}\))?$', re.I)
_KINDS = {'audio', 'ebook', 'comic'}


def read():
    try:
        data = json.loads(store.read_text())
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _blank():
    return dict(items={}, order={}, ungrouped=[])


def _normalize(value):
    if not isinstance(value, dict):
        return _blank()
    if isinstance(value.get('items'), dict):
        items = {str(k): str(v) for k, v in value['items'].items() if isinstance(v, str) and v}
        order = value.get('order') if isinstance(value.get('order'), dict) else {}
        ungrouped = [str(x) for x in value.get('ungrouped') or [] if isinstance(x, str)]
        clean = {}
        for key, rows in order.items():
            if isinstance(key, str) and isinstance(rows, list):
                clean[key] = [str(x) for x in rows if isinstance(x, str)][:500]
        return dict(items=items, order=clean, ungrouped=ungrouped)
    items = {str(k): v for k, v in value.items() if isinstance(v, str) and v}
    return dict(items=items, order={}, ungrouped=[])


def profile(user=None):
    try:
        user = user or profiles.request_key()
    except (RuntimeError, AttributeError):
        return _blank()
    return _normalize(read().get(user))


def mine():
    return profile()['items']


def sequence(series_id):
    return list(profile()['order'].get(series_id) or [])


def ident(name):
    return 'series-' + hashlib.sha256(('folder\0' + name.casefold()).encode()).hexdigest()[:32]


def auto_ident(kind, name):
    return 'series-' + hashlib.sha256(('auto\0' + kind + '\0' + name.casefold()).encode()).hexdigest()[:32]


def _plain_number(value):
    number = float(value)
    return str(int(number)) if number == int(number) else str(number)


def number_in(text):
    match = _NUMBER.search(text or '')
    if match:
        return _plain_number(match[1])
    match = re.search(r'(?:#|\b(?:vol(?:ume)?|band|book|teil|chapter|issue|no)\b\.?)\s*0*(\d{1,5})\b|\s0*(\d{1,4})\s*$',
                      text or '', re.I)
    if match:
        return str(int(match[1] or match[2]))
    return None


def series_info(item):
    """Series name and number of a book, comic or audiobook, or None."""
    if item.get('kind') not in _KINDS:
        return None
    facet = str((item.get('facets') or {}).get('series') or '').split(',')[0].strip()
    title = str(item.get('title') or '')
    name, number = '', None
    if facet:
        numbered = _NUMBER.search(facet)
        name = facet[:numbered.start()].strip(' ·–—:-_,') if numbered else facet
        number = _plain_number(numbered[1]) if numbered else number_in(title)
    if not name:
        numbered = _NUMBER.search(title)
        if numbered and numbered.start() > 0:
            name, number = title[:numbered.start()].strip(' ·–—:-_([#'), _plain_number(numbered[1])
        elif item.get('kind') == 'comic':
            issue = _TRAILING.match(title)
            if issue:
                name, number = issue[1].strip(' ·–—:-_'), str(int(issue[2]))
    name = ' '.join(name.split())[:80]
    if len(name) < 2:
        return None
    return name, number


def entry(name, title, author):
    """The series information of a title in the folder `name`."""
    return dict(id=ident(name), title=name, author=author, number=number_in(title),
                volume=None, label=title[:220], custom=True, auto=False)


def auto_entry(kind, name, number, title, author):
    return dict(id=auto_ident(kind, name), title=name, author=author, number=number,
                volume=None, label=title[:220], custom=False, auto=True)


def attach(items):
    """Group books, comics and audiobooks that share a series, unless the reader ungrouped them."""
    own = mine()
    skipped = set(profile()['ungrouped'])
    groups = {}
    for item in items:
        if item['id'] in own or item.get('chapter') or item['id'] in skipped:
            continue
        info = series_info(item)
        if not info:
            continue
        groups.setdefault((item['kind'], info[0].casefold()), []).append((item, info))
    for (kind, _), rows in groups.items():
        if len(rows) < 2:
            continue
        names = Counter(info[0] for _, info in rows)
        authors = Counter(item.get('author') or '' for item, _ in rows)
        name = names.most_common(1)[0][0]
        author = authors.most_common(1)[0][0]
        for item, info in rows:
            item['chapter'] = auto_entry(kind, name, info[1], item['title'], author or item.get('author') or '')
            item['facets']['series'] = name
    return items


def _write(user, data):
    store_data = read()
    store_data[user] = data
    temp = store.with_suffix('.tmp')
    temp.write_text(json.dumps(store_data))
    temp.replace(store)


def _materialize(user, data, name):
    """Turn an automatic series with this title into a named folder."""
    import library
    wanted = name.casefold()
    members = []
    old = None
    for item in library._library_items():
        chapter = item.get('chapter') or {}
        if chapter.get('auto') and str(chapter.get('title') or '').casefold() == wanted:
            members.append(item['id'])
            old = chapter.get('id')
    for item in members:
        data['items'][item] = name
        if item in data['ungrouped']:
            data['ungrouped'].remove(item)
    if old and data['order'].get(old) and not data['order'].get(ident(name)):
        data['order'][ident(name)] = data['order'][old]
    return data


def place(user, items, name):
    with lock:
        data = profile(user)
        if name:
            _materialize(user, data, name)
        for item in items:
            if name:
                data['items'][item] = name
                if item in data['ungrouped']:
                    data['ungrouped'].remove(item)
            elif item in data['items']:
                data['items'].pop(item, None)
            else:
                data['items'].pop(item, None)
                if item not in data['ungrouped']:
                    data['ungrouped'].append(item)
        if len(data['ungrouped']) > 2000:
            data['ungrouped'] = data['ungrouped'][-2000:]
        _write(user, data)


def reorder(user, series_id, items):
    with lock:
        data = profile(user)
        data['order'][series_id] = items
        _write(user, data)


def install(app):
    @app.post('/folders')
    def folders_api():
        data, user = request.json, profiles.request_key()
        action = data.get('action', 'load')
        if action == 'place':
            import library
            items, name = data.get('items'), ' '.join(str(data.get('name') or '').split())[:80]
            if not isinstance(items, list) or not 1 <= len(items) <= 500:
                abort(400)
            for item in items:
                library._locate(str(item))
            place(user, [str(item) for item in items], name)
        elif action == 'order':
            import library
            import series
            series_id, items = str(data.get('series') or ''), data.get('items')
            if not re.fullmatch(r'series-[0-9a-f]{32}', series_id) or not isinstance(items, list) or not 1 <= len(items) <= 500:
                abort(400)
            folder = series.locate(series_id)
            owned = {chapter['id'] for chapter in folder['chapters']}
            ordered = [str(item) for item in items]
            if set(ordered) != owned or len(ordered) != len(owned):
                abort(400)
            for item in ordered:
                library._locate(item)
            reorder(user, series_id, ordered)
        elif action != 'load':
            abort(400)
        rows = mine()
        names = set(rows.values())
        import library
        for item in library._library_items():
            chapter = item.get('chapter') or {}
            if chapter.get('auto') or chapter.get('custom'):
                names.add(chapter['title'])
        return jsonify(folders=sorted(names, key=str.casefold), items=rows)
