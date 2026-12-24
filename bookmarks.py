"""Bookmarks with notes, shared by the devices of one profile.

Devices send what they changed and get the whole list back. The newest change of a
bookmark wins, and deletions stay as markers so that no other device brings them back."""
import json
import math
import re
import tempfile
import threading
import time
from pathlib import Path
import os

import profiles
from flask import abort, jsonify, request

store = Path('/settings/bookmarks.json')
lock = threading.RLock()
LIMIT = 5000
KEEP_DELETED = 365 * 86400 * 1000
_ID = re.compile(r'[A-Za-z0-9-]{8,64}')
_ITEM = re.compile(r'[0-9a-f]{32}')


def read():
    try:
        data = json.loads(store.read_text())
        if not isinstance(data, dict):
            raise ValueError('Bookmarks file must contain an object')
        return data
    except FileNotFoundError:
        return {}


def write(data):
    temp = tempfile.NamedTemporaryFile(mode='w', dir=store.parent, delete=False)
    path = Path(temp.name)
    try:
        with temp:
            json.dump(data, temp, allow_nan=False)
        os.replace(path, store)
    finally:
        path.unlink(missing_ok=True)


def whole(row, name, limit, minimum=0):
    value = row.get(name, 0)
    if type(value) is not int or not minimum <= value <= limit:
        abort(400, description=f'Invalid {name}.')
    return value


def clean(row, now):
    """One bookmark as sent by a device. `place` is the position inside the file, 0 to 1."""
    if not isinstance(row, dict):
        abort(400)
    key = row.get('id')
    if not isinstance(key, str) or not _ID.fullmatch(key):
        abort(400, description='Invalid bookmark.')
    # A device whose clock runs ahead must not win over every later change.
    at = min(whole(row, 'at', 1 << 53, 1), now + 60_000)
    if row.get('deleted') is True:
        return key, dict(id=key, at=at, deleted=True)
    item, place = row.get('item'), row.get('place', 0)
    if not isinstance(item, str) or not _ITEM.fullmatch(item):
        abort(400, description='Invalid title.')
    if type(place) not in (int, float) or not math.isfinite(place) or not 0 <= place <= 1:
        abort(400, description='Invalid place.')
    label, text = row.get('label', ''), row.get('text', '')
    if not isinstance(label, str) or not isinstance(text, str):
        abort(400)
    result = dict(id=key, item=item, file=whole(row, 'file', 100_000), page=whole(row, 'page', 1_000_000),
                  count=whole(row, 'count', 1_000_000), place=float(place), label=label[:200],
                  text=text[:4000], created=whole(row, 'created', 1 << 53), at=at)
    # A bookmark with a quote is a saved quote. Title and author stay readable after the book is gone.
    for name, limit in (('quote', 2000), ('title', 300), ('author', 200)):
        if name in row:
            if not isinstance(row[name], str):
                abort(400)
            result[name] = row[name][:limit]
    return key, result


def merge(account, rows, now):
    changed = False
    for key, row in rows:
        old = account.get(key)
        if old and old['at'] >= row['at']:
            continue
        if old and not row.get('deleted'):
            # Older apps do not know quotes and must not erase them.
            row = {**{k: old[k] for k in ('quote', 'title', 'author') if k in old}, **row}
        account[key] = row
        changed = True
    for key in [k for k, row in account.items() if row.get('deleted') and row['at'] < now - KEEP_DELETED]:
        del account[key]
        changed = True
    return changed


def install(app):
    @app.post('/bookmarks')
    def bookmarks_api():
        data, user = request.json, profiles.request_key()
        rows = data.get('changes', [])
        if not isinstance(rows, list) or len(rows) > 1000:
            abort(400)
        now = int(time.time() * 1000)
        rows = [clean(row, now) for row in rows]
        try:
            with lock:
                everything = read()
                account = everything.setdefault(user, {})
                if merge(account, rows, now):
                    if sum(not row.get('deleted') for row in account.values()) > LIMIT:
                        abort(400, description='Bookmark limit reached. Delete some bookmarks first.')
                    write(everything)
        except (OSError, ValueError):
            app.logger.exception('Could not access bookmarks')
            return jsonify(error='Bookmarks are unavailable. Check the settings volume.'), 503
        return jsonify(bookmarks=list(account.values()))
