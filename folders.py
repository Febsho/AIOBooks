"""A profile's own folders. A title in a folder is listed like a chapter of a series,
so every app shows folders the way it shows manga."""
import hashlib
import json
import re
import threading
from pathlib import Path

from flask import abort, jsonify, request

import profiles

store = Path('/settings/folders.json')
lock = threading.RLock()


def read():
    try:
        data = json.loads(store.read_text())
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def mine():
    try:
        user = profiles.request_key()
    except (RuntimeError, AttributeError):
        return {}
    value = read().get(user)
    return value if isinstance(value, dict) else {}


def ident(name):
    return 'series-' + hashlib.sha256(('folder\0' + name.casefold()).encode()).hexdigest()[:32]


def entry(name, title, author):
    """The series information of a title in the folder `name`."""
    number = re.search(r'(?:#|\b(?:vol(?:ume)?|band|book|teil|chapter|issue|no)\b\.?)\s*0*(\d{1,5})\b|\s0*(\d{1,4})\s*$', title, re.I)
    return dict(id=ident(name), title=name, author=author, number=str(int(number[1] or number[2])) if number else None,
                volume=None, label=title[:220], custom=True)


def place(user, items, name):
    with lock:
        data = read()
        rows = data.get(user)
        rows = rows if isinstance(rows, dict) else {}
        for item in items:
            if name:
                rows[item] = name
            else:
                rows.pop(item, None)
        data[user] = rows
        temp = store.with_suffix('.tmp')
        temp.write_text(json.dumps(data))
        temp.replace(store)


def install(app):
    @app.post('/folders')
    def folders_api():
        data, user = request.json, profiles.request_key()
        if data.get('action') == 'place':
            import library
            items, name = data.get('items'), ' '.join(str(data.get('name') or '').split())[:80]
            if not isinstance(items, list) or not 1 <= len(items) <= 500:
                abort(400)
            for item in items:
                library._locate(str(item))
            place(user, [str(item) for item in items], name)
        elif data.get('action', 'load') != 'load':
            abort(400)
        rows = mine()
        return jsonify(folders=sorted(set(rows.values()), key=str.casefold), items=rows)
