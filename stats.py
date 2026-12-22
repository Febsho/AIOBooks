"""Reading and listening history, shared by the devices of one account.

Every device owns its own numbers, so time spent on two devices adds up. Listening time
is also sent to Audiobookshelf when that account is connected."""
import json
import os
import re
import threading
import time
import uuid
from datetime import date
from pathlib import Path

from flask import abort, jsonify, request

import sync

store = Path('/settings/stats.json')
lock = threading.RLock()
_DAY = re.compile(r'\d{4}-\d{1,2}-\d{1,2}')
_ID = re.compile(r'[0-9a-f]{32}')


def read():
    try:
        return json.loads(store.read_text())
    except FileNotFoundError:
        return {}


def write(data):
    temp = store.with_suffix('.tmp')
    temp.touch(mode=0o600)
    temp.write_text(json.dumps(data))
    os.replace(temp, store)


def clean(rows):
    """One day of one device, as sent by a browser."""
    result = {}
    for item, row in list(rows.items())[:200]:
        if not _ID.fullmatch(item):
            continue
        entry = dict(seconds=max(0.0, min(90000.0, float(row.get('seconds') or 0))),
                     pages=max(0, min(100000, int(row.get('pages') or 0))), at=int(row.get('at') or 0),
                     kind=str(row.get('kind') or '')[:10], title=str(row.get('title') or '')[:300])
        hours = row.get('hours') or {}
        entry['hours'] = {str(h): float(hours[str(h)]) for h in range(24) if str(h) in hours}
        result[item] = entry
    return result


def others(account, device):
    """What all other devices recorded, added up per day and title."""
    total = {}
    for name, days in account.get('devices', {}).items():
        if name == device:
            continue
        for day, rows in days.items():
            for item, row in rows.items():
                entry = total.setdefault(day, {}).setdefault(
                    item, dict(row, seconds=0, pages=0, at=0, hours={}))
                entry['seconds'] += row['seconds']
                entry['pages'] += row['pages']
                entry['at'] = max(entry['at'], row['at'])
                for hour, seconds in row.get('hours', {}).items():
                    entry['hours'][hour] = entry['hours'].get(hour, 0) + seconds
    return total


# ---- Audiobookshelf listening time ----

def send_listening(user, device, days):
    connection = sync.connections(user).get('audiobookshelf')
    if not connection:
        return
    try:
        adapter = sync.Audiobookshelf(connection)
        entries = sync.catalog(user, adapter)
        items = sync.titles()
        records = sync.account(user).get('items', {})
        for day, rows in days.items():
            when = date(*map(int, day.split('-')))
            for key, row in rows.items():
                item = items.get(key)
                if not item or item['kind'] != 'audio' or row['seconds'] < 1 or key not in records:
                    continue
                entry = sync.pick(item, entries)
                if not entry:
                    continue
                seconds, total = sync.to_seconds(item, records[key])
                # The same id every time, so Audiobookshelf updates the session instead of adding one.
                adapter.call('POST', '/api/session/local', json=dict(
                    id=str(uuid.uuid5(uuid.NAMESPACE_URL, '|'.join((user, device, day, key)))),
                    libraryItemId=entry['id'], libraryId=entry.get('library'), bookId=entry.get('media'),
                    mediaType='book', mediaMetadata={}, displayTitle=item['title'], displayAuthor=item['author'],
                    mediaPlayer='AIOBooks', playMethod=3, chapters=[], duration=total,
                    date=when.isoformat(), dayOfWeek=when.strftime('%A'), startTime=0, currentTime=seconds,
                    timeListening=round(row['seconds']), startedAt=row['at'] - int(row['seconds'] * 1000),
                    updatedAt=row['at']))
    except (sync.SyncError, KeyError, TypeError, ValueError, OSError) as error:
        print('listening', type(error).__name__, error, flush=True)


def install(app):
    @app.post('/stats')
    def stats():
        data, user = request.json, request.user['username']
        device = str(data.get('device') or '')
        if not re.fullmatch(r'[\w-]{8,64}', device):
            abort(400)
        with lock:
            everything = read()
            account = everything.setdefault(user, {})
            if data.get('action') == 'clear':
                account.clear()
                account['cleared'] = int(time.time() * 1000)
                write(everything)
            days = {}
            try:
                for day, rows in (data.get('days') or {}).items():
                    if _DAY.fullmatch(day):
                        rows = clean(rows)
                        # History cleared elsewhere must not come back from this device.
                        days[day] = {k: v for k, v in rows.items() if v['at'] > account.get('cleared', 0)}
            except (AttributeError, TypeError, ValueError, OverflowError):
                abort(400)
            if days:
                account.setdefault('devices', {}).setdefault(device, {}).update(days)
                write(everything)
            result = dict(others=others(account, device), cleared=account.get('cleared', 0))
        if days:
            threading.Thread(target=send_listening, args=(user, device, days), daemon=True).start()
        return jsonify(result)
