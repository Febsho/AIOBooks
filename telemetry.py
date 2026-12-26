"""Host dashboard events. Search terms, URLs, keys and addresses are never stored."""
import re
import sqlite3
import threading
import time
from pathlib import Path

import profiles

store = Path('/settings/telemetry.sqlite3')
lock = threading.RLock()
KEEP_DAYS = 180
KEEP_ROWS = 200000
LIVE_FOR = 15 * 60
STREAM_GAP = 10 * 60
_URL = re.compile(r'https?://\S+', re.I)
_SECRET = re.compile(r'(?i)\b(api[_-]?key|token|password|secret|authorization)\b[=: ]+\S+')
_IP = re.compile(r'\b(?:\d{1,3}\.){3}\d{1,3}\b')
_live = {}
_ready = False
_writes = 0


def _text(value, limit):
    text = str(value or '')[:limit]
    text = _URL.sub('[url]', text)
    text = _SECRET.sub(r'\1=[redacted]', text)
    return _IP.sub('[address]', text)


def _profile(name=None):
    if name is None:
        name = profiles.current.get()
    if name in (None, profiles.NOBODY):
        return ''
    return str(name)[:80]


def _connect():
    path = Path(store)
    path.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(path, timeout=5, check_same_thread=False)
    db.row_factory = sqlite3.Row
    db.execute('PRAGMA journal_mode=WAL')
    db.execute('PRAGMA busy_timeout=3000')
    return db


def _prepare(db):
    global _ready
    db.execute('''CREATE TABLE IF NOT EXISTS events (
        id INTEGER PRIMARY KEY,
        ts INTEGER NOT NULL,
        profile TEXT,
        event TEXT NOT NULL,
        title_id TEXT,
        title TEXT,
        source TEXT,
        outcome TEXT,
        duration_ms INTEGER,
        pages INTEGER,
        bytes INTEGER,
        results INTEGER,
        detail TEXT
    )''')
    db.execute('CREATE INDEX IF NOT EXISTS events_ts ON events(ts)')
    db.execute('CREATE INDEX IF NOT EXISTS events_profile ON events(profile)')
    db.execute('CREATE INDEX IF NOT EXISTS events_event ON events(event)')
    db.execute('CREATE INDEX IF NOT EXISTS events_source ON events(source)')
    _ready = Path(store)


def _prune(db, now):
    db.execute('DELETE FROM events WHERE ts < ?', (now - KEEP_DAYS * 86400,))
    extra = db.execute('SELECT COUNT(*) FROM events').fetchone()[0] - KEEP_ROWS
    if extra > 0:
        db.execute('DELETE FROM events WHERE id IN (SELECT id FROM events ORDER BY ts ASC, id ASC LIMIT ?)', (extra,))


def record(event, *, profile=None, title_id='', title='', source='', outcome='',
           duration_ms=None, pages=None, bytes=None, results=None, detail=''):
    """Append one event. A failed database never raises to the caller."""
    global _writes
    try:
        now = int(time.time())
        row = (now, _profile(profile), _text(event, 40), _text(title_id, 32), _text(title, 300),
               _text(source, 120), _text(outcome, 40),
               None if duration_ms is None else max(0, int(duration_ms)),
               None if pages is None else max(0, int(pages)),
               None if bytes is None else max(0, int(bytes)),
               None if results is None else max(0, int(results)),
               _text(detail, 240))
        with lock:
            db = _connect()
            try:
                if _ready != Path(store):
                    _prepare(db)
                db.execute('''INSERT INTO events
                    (ts, profile, event, title_id, title, source, outcome, duration_ms, pages, bytes, results, detail)
                    VALUES (?,?,?,?,?,?,?,?,?,?,?,?)''', row)
                _writes += 1
                if _writes == 1 or _writes % 50 == 0:
                    _prune(db, now)
                db.commit()
            finally:
                db.close()
    except Exception as error:
        print('telemetry', type(error).__name__, flush=True)


def query(source, work):
    """Run an outbound source lookup and record duration, result count or failure."""
    started = time.monotonic()
    try:
        rows = list(work())
    except Exception as error:
        record('query', source=source, outcome='error',
               duration_ms=(time.monotonic() - started) * 1000, results=0, detail=type(error).__name__)
        raise
    record('query', source=source, outcome='ok',
           duration_ms=(time.monotonic() - started) * 1000, results=len(rows))
    return rows


def pull(source, title='', title_id='', fallback=False):
    """Time a download or stream open. Use as a context manager."""
    return _Pull(source, title, title_id, fallback)


class _Pull:
    def __init__(self, source, title, title_id, fallback):
        self.source, self.title, self.title_id, self.fallback = source, title, title_id, fallback
        self.started = 0

    def __enter__(self):
        self.started = time.monotonic()
        return self

    def __exit__(self, kind, error, _tb):
        outcome = 'ok' if error is None else 'canceled' if kind and kind.__name__ == 'Cancelled' else 'error'
        record('fallback' if self.fallback else 'pull', title=self.title, title_id=self.title_id,
               source=self.source, outcome=outcome, duration_ms=(time.monotonic() - self.started) * 1000,
               detail='' if error is None else type(error).__name__)
        return False


def job(entry):
    if not isinstance(entry, dict):
        return
    status = str(entry.get('status') or '')
    outcome = 'ok' if status in ('Saved', 'Import complete', 'Repaired', 'Ready to stream') else (
        'canceled' if status == 'Canceled' else 'error' if status in ('Error',) else status or 'done')
    record('job', profile=entry.get('user', ''), title=entry.get('title', ''),
           title_id=entry.get('itemId', ''), source='repair' if entry.get('repair') else 'download',
           outcome=outcome, detail=status)


def playing(title_id, title='', source='library', pages=None, size=None):
    """Remember an open title and record playback only when it starts."""
    try:
        now = time.time()
        profile = _profile()
        key = (profile, str(title_id or ''))
        with lock:
            previous = _live.get(key)
            row = _live.setdefault(key, dict(profile=profile, title_id=key[1][:32], active=0, chunks=0, sent=0))
            row.update(title=_text(title, 300), source=_text(source, 40), at=now, page=pages)
            if size:
                row['size'] = int(size)
            stale = [item for item, row in _live.items() if not row['active'] and now - row['at'] > LIVE_FOR]
            for item in stale:
                _live.pop(item, None)
        if previous and now - previous['at'] < STREAM_GAP:
            return
        record('stream', title_id=title_id, title=title, source=source, outcome='ok',
               pages=pages, bytes=size)
    except Exception as error:
        print('telemetry', type(error).__name__, flush=True)


def streams():
    now = time.time()
    with lock:
        return [dict(row) for row in _live.values() if row['active'] or now - row['at'] <= LIVE_FOR]


def forget(name):
    """Drop a deleted profile's events and live streams."""
    try:
        names = {str(name or '')}
        try:
            if profiles.is_owner(name):
                names.add(profiles.HOST)
        except Exception:
            pass
        with lock:
            for key in [item for item in _live if item[0] in names or item[0] == name]:
                _live.pop(key, None)
            db = _connect()
            try:
                if _ready != Path(store):
                    _prepare(db)
                for item in names | {str(name or '')}:
                    db.execute('DELETE FROM events WHERE profile=?', (item,))
                db.commit()
            finally:
                db.close()
    except Exception as error:
        print('telemetry', type(error).__name__, flush=True)


def rows(sql, args=()):
    try:
        with lock:
            db = _connect()
            try:
                if _ready != Path(store):
                    _prepare(db)
                return [dict(row) for row in db.execute(sql, args)]
            finally:
                db.close()
    except Exception as error:
        print('telemetry', type(error).__name__, flush=True)
        return []


def clear():
    try:
        with lock:
            db = _connect()
            try:
                if _ready != Path(store):
                    _prepare(db)
                db.execute('DELETE FROM events')
                db.commit()
            finally:
                db.close()
        return True
    except Exception as error:
        print('telemetry', type(error).__name__, flush=True)
        return False


def export():
    return rows('SELECT ts, profile, event, title_id, title, source, outcome, duration_ms, pages, bytes, results, detail FROM events ORDER BY ts DESC, id DESC')


def transfer_bytes(title_id, amount):
    """Count reader bytes against the live stream of this title."""
    try:
        with lock:
            row = _live.get((_profile(), str(title_id or '')))
            if row is None:
                return
            row['chunks'] += 1
            row['sent'] += max(0, int(amount or 0))
            row['at'] = time.time()
    except Exception as error:
        print('telemetry', type(error).__name__, flush=True)


def transfer(response, title_id, title, source, size=None):
    if response.status_code not in (200, 206):
        return response
    playing(title_id, title, source, size=size)
    with lock:
        row = _live.get((_profile(), str(title_id)))
    if row is None:
        return response
    original = response.response
    def measured():
        with lock:
            row['active'] += 1
        try:
            for chunk in original:
                with lock:
                    row['chunks'] += 1
                    row['sent'] += len(chunk)
                    row['at'] = time.time()
                yield chunk
        finally:
            with lock:
                row['active'] -= 1
            if hasattr(original, 'close'):
                original.close()
    response.response = measured()
    response.direct_passthrough = False
    return response
