"""Settings and collections of a profile, shared by its devices.

Reader settings per kind, the home layout, daily goal, speed per title and collections are all
small values under a key. The newest change of a key wins. Every device remembers the last
revision it has seen, so an idle check answers with next to nothing."""
import json
import os
import re
import tempfile
import threading
import time
from pathlib import Path

import profiles
from flask import abort, jsonify, request

store = Path('/settings/preferences.json')
lock = threading.RLock()
_KEY = re.compile(r'[a-z][A-Za-z0-9._-]{0,95}')
MAX_KEYS = 4000
MAX_VALUE = 40_000
MAX_ACCOUNT = 4_000_000


def read():
    try:
        data = json.loads(store.read_text())
        if not isinstance(data, dict):
            raise ValueError('Preferences file must contain an object')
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


def clean(changes, now):
    result = {}
    for key, row in changes.items():
        if not _KEY.fullmatch(key) or not isinstance(row, dict) or 'value' not in row:
            abort(400, description='Invalid setting.')
        at = row.get('at')
        if type(at) is not int or not 0 < at < 1 << 53:
            abort(400, description='Invalid time.')
        try:
            if len(json.dumps(row['value'], allow_nan=False)) > MAX_VALUE:
                abort(413, description='This setting is too large.')
        except ValueError:
            abort(400)
        # A device whose clock runs ahead must not win over every later change.
        result[key] = dict(value=row['value'], at=min(at, now + 60_000))
    return result


def merged(old, new):
    """The chosen versions of all titles are one setting: keep what two devices chose for different titles."""
    if not old or not isinstance(old['value'], dict) or not isinstance(new['value'], dict):
        return new
    late, early = (new, old) if new['at'] > old['at'] else (old, new)
    value = {**early['value'], **late['value']}
    if len(json.dumps(value)) > MAX_VALUE or late is old and value == old['value']:
        return new
    return dict(value=value, at=max(new['at'], old['at'] + 1))


def install(app):
    @app.post('/preferences')
    def preferences_api():
        data, user = request.json, profiles.request_key()
        changes, since = data.get('changes', {}), data.get('since', 0)
        if not isinstance(changes, dict) or len(changes) > 500 or type(since) is not int:
            abort(400)
        changes = clean(changes, int(time.time() * 1000))
        try:
            with lock:
                everything = read()
                account = everything.setdefault(user, dict(rev=0, rows={}))
                rows = account['rows']
                if 'versions' in changes:
                    changes['versions'] = merged(rows.get('versions'), changes['versions'])
                newer = {k: v for k, v in changes.items() if k not in rows or rows[k]['at'] < v['at']}
                if newer:
                    account['rev'] += 1
                    for key, row in newer.items():
                        rows[key] = dict(row, rev=account['rev'])
                    if len(rows) > MAX_KEYS or len(json.dumps(account)) > MAX_ACCOUNT:
                        abort(413, description='Too many saved settings.')
                    write(everything)
        except (OSError, ValueError):
            app.logger.exception('Could not access preferences')
            return jsonify(error='Settings cannot be saved. Check the settings volume.'), 503
        # A revision from before a restored backup means nothing here: send everything.
        if since > account['rev']:
            since = 0
        return jsonify(rev=account['rev'], values={k: dict(value=v['value'], at=v['at'])
                                                   for k, v in rows.items() if v['rev'] > since})
