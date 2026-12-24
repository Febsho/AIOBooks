"""Persist actual upload time toward the minimum seeding period."""
import sqlite3
import threading
import time
from contextlib import closing
from pathlib import Path

import qbt

DB = Path('/settings/seeding.sqlite3')
MINIMUM = 72 * 3600
INTERVAL = 30
_lock = threading.Lock()
_started = False


def _db():
    db = sqlite3.connect(DB, timeout=10)
    db.execute('CREATE TABLE IF NOT EXISTS torrents (hash TEXT PRIMARY KEY, uploaded INTEGER NOT NULL, checked REAL NOT NULL, active REAL NOT NULL)')
    return db


def _poll():
    rows = qbt.request('list')
    now = time.time()
    with _lock, closing(_db()) as db, db:
        for torrent in rows:
            if not torrent.get('completion_on'):
                continue
            digest = torrent['hash']
            uploaded = int(torrent.get('uploaded') or 0)
            old = db.execute('SELECT uploaded,checked,active FROM torrents WHERE hash=?', (digest,)).fetchone()
            if old:
                previous_upload, checked, active = old
                elapsed = max(0, min(INTERVAL * 2, now - checked))
                if uploaded > previous_upload:
                    active += elapsed
            else:
                active = 0
            db.execute('INSERT OR REPLACE INTO torrents VALUES (?,?,?,?)', (digest, uploaded, now, active))


def remaining(digest, completed=True):
    if not completed:
        return 0
    with _lock, closing(_db()) as db, db:
        row = db.execute('SELECT active FROM torrents WHERE hash=?', (digest,)).fetchone()
    return max(0, MINIMUM - int(row[0] if row else 0))


def forget(digest):
    with _lock, closing(_db()) as db, db:
        db.execute('DELETE FROM torrents WHERE hash=?', (digest,))


def _loop():
    while True:
        try:
            _poll()
        except Exception:
            pass
        time.sleep(INTERVAL)


def start():
    global _started
    if _started:
        return
    with _lock:
        if _started:
            return
        with closing(_db()):
            pass
        threading.Thread(target=_loop, daemon=True, name='torrent-upload-time').start()
        _started = True
