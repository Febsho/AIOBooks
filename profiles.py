"""Several profiles inside one account, each with its own positions, history and trackers.

The first profile keeps the plain account name as its data key, so everything recorded
before profiles existed stays with it. The others use account + SEPARATOR + id."""
import json
import os
import secrets
import sqlite3
import threading
from contextlib import closing
from pathlib import Path

import releasefmt
import stats
import sync
import trackers

store = Path('/settings/profiles.json')
lock = threading.RLock()
# Cannot be typed into a username.
SEPARATOR = '\x1f'
LIMIT = 6
COLORS = ('#e5704b', '#4f8fe5', '#3fae8c', '#a66fd6', '#d9a531', '#d95f8c')


def _all():
    try:
        return json.loads(store.read_text())
    except FileNotFoundError:
        return {}


def _write(path, data):
    temp = path.with_suffix('.tmp')
    temp.touch(mode=0o600)
    temp.write_text(json.dumps(data))
    os.replace(temp, path)


def key(account, ident):
    return account + SEPARATOR + ident if ident else account


def listing(account):
    """All profiles of an account. The first one has the empty id and always exists."""
    rows = _all().get(account, [])
    first = next((r for r in rows if not r['id']), dict(id='', name=account, color=COLORS[0]))
    return [first] + [r for r in rows if r['id']]


def _name(value, rows, ident=None):
    name = ' '.join(value.split()) if isinstance(value, str) else ''
    if not 1 <= len(name) <= 30 or not name.isprintable():
        raise ValueError('Give the profile a name of up to 30 characters.')
    if any(r['name'].casefold() == name.casefold() and r['id'] != ident for r in rows):
        raise ValueError('There is already a profile with that name.')
    return name


def add(account, name):
    with lock:
        data, rows = _all(), listing(account)
        if len(rows) >= LIMIT:
            raise ValueError(f'An account can have {LIMIT} profiles.')
        used = [r['color'] for r in rows]
        color = next((c for c in COLORS if c not in used), COLORS[0])
        row = dict(id=secrets.token_hex(6), name=_name(name, rows), color=color)
        data[account] = rows + [row]
        _write(store, data)
        return row


def rename(account, ident, name):
    with lock:
        data, rows = _all(), listing(account)
        row = next((r for r in rows if r['id'] == ident), None)
        if not row:
            raise ValueError('That profile no longer exists.')
        row['name'] = _name(name, rows, ident)
        data[account] = rows
        _write(store, data)


def remove(account, ident):
    """Drops a profile together with everything recorded for it."""
    with lock:
        data, rows = _all(), listing(account)
        if not ident or ident not in (r['id'] for r in rows):
            raise ValueError('This profile cannot be removed.')
        data[account] = [r for r in rows if r['id'] != ident]
        _write(store, data)
    _purge(key(account, ident))


def _purge(user):
    for module, guard in ((sync, sync.lock), (trackers, trackers.lock), (stats, stats.lock)):
        with guard:
            data = module.read()
            if data.pop(user, None) is not None:
                _write(module.store, data)
    with releasefmt._lock:
        data = releasefmt._all()
        if data.pop(user, None) is not None:
            _write(releasefmt.PATH, data)


def forget_picks(database, user):
    if database.exists():
        with closing(sqlite3.connect(database)) as db, db:
            if db.execute("SELECT 1 FROM sqlite_master WHERE name='picks'").fetchone():
                db.execute('DELETE FROM picks WHERE user=?', (user,))
