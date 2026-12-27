"""Reading and listening history, shared by the devices of one account.

Every device owns its own numbers, so time spent on two devices adds up. Listening time
is also sent to Audiobookshelf when that account is connected."""
import hashlib
import json
import math
import os
import re
import threading
import time
import uuid
from datetime import date
from pathlib import Path

import profiles
from flask import abort, jsonify, request

import covers
import library
import library_tools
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
        if not isinstance(hours, dict):
            raise ValueError('Hours must be an object')
        entry['hours'] = {str(h): float(hours[str(h)]) for h in range(24) if str(h) in hours}
        if any(not math.isfinite(value) or value < 0 for value in entry['hours'].values()):
            raise ValueError('Invalid hourly totals')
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


# ---- covers and authors that outlive the library ----

def cover_folder(user):
    return store.with_name('statcovers') / hashlib.sha256(user.encode()).hexdigest()[:32]


def keep_titles(user, account, limit=20):
    """Remember cover and author of titles in the history, while they are still in the library."""
    titles = account.setdefault('titles', {})
    wanted = {item for days in account.get('devices', {}).values() for rows in days.values() for item in rows} - titles.keys()
    if not wanted:
        return False
    try:
        items = {item['id']: item for item in library._library_items() if item['id'] in wanted}
    except OSError:
        return False
    for ident, item in list(items.items())[:limit]:
        directory, _, cover = library._locate(ident)
        image = library_tools.manual_cover(directory) or (directory / cover.name if cover else None)
        content = None
        try:
            if image and not image.is_symlink() and image.stat().st_size <= 5 << 20:
                content = image.read_bytes()
            elif item['kind'] in ('comic', 'manga'):
                content = library.chapter_image(ident).get_data()
            else:
                content = library.best_cover(directory, item['kind'], lambda: covers.ranked(
                    library_tools.cover_book(directory, library._metadata(directory), item['kind']), timeout=0))
        except Exception as error:
            print('statistics cover', type(error).__name__, flush=True)
        if content:
            path = cover_folder(user) / ident
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content)
        titles[ident] = dict(title=item['title'], author=item['author'], kind=item['kind'])
    return bool(items)


# ---- Audiobookshelf listening time ----

def send_listening(user, device, days):
    connection = sync.connections(user).get('audiobookshelf')
    if not connection:
        return
    try:
        adapter = sync.Audiobookshelf(connection)
        entries = sync.catalog(user, adapter)
        before = profiles.current.set(user)
        try:
            items = sync.titles()
        finally:
            profiles.current.reset(before)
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
        data, user = request.json, profiles.request_key()
        device = data.get('device')
        if not isinstance(device, str) or not re.fullmatch(r'[\w-]{8,64}', device):
            abort(400)
        with lock:
            everything = read()
            account = everything.setdefault(user, {})
            clearing = data.get('action') == 'clear'
            if clearing:
                account.clear()
                account['cleared'] = int(time.time() * 1000)
            removed = account.setdefault('removed', {})
            removing = data.get('action') == 'remove'
            if removing:
                item = data.get('item')
                if not isinstance(item, str) or not _ID.fullmatch(item):
                    abort(400)
                removed[item] = int(time.time() * 1000)
                for recorded_days in account.get('devices', {}).values():
                    for rows in recorded_days.values():
                        rows.pop(item, None)
                account.get('titles', {}).pop(item, None)
                (cover_folder(user) / item).unlink(missing_ok=True)
            days = {}
            try:
                raw_days = data.get('days', {})
                if not isinstance(raw_days, dict):
                    abort(400)
                for day, rows in raw_days.items():
                    if _DAY.fullmatch(day):
                        date(*map(int, day.split('-')))
                        rows = clean(rows)
                        # History cleared elsewhere must not come back from this device.
                        qualifying = {k: v for k, v in rows.items()
                                      if v['at'] > account.get('cleared', 0) and v['at'] > removed.get(k, 0)}
                        if qualifying:
                            days[day] = qualifying
            except (AttributeError, TypeError, ValueError, OverflowError):
                abort(400)
            changed = {}
            if days:
                recorded = account.setdefault('devices', {}).setdefault(device, {})
                for day, rows in days.items():
                    previous = recorded.setdefault(day, {})
                    newer = {key: row for key, row in rows.items()
                             if row['at'] > previous.get(key, {}).get('at', -1)}
                    if newer:
                        previous.update(newer)
                        changed[day] = newer
            if clearing:
                removed.clear()
            kept = keep_titles(user, account)
            if clearing or changed or removing or kept:
                write(everything)
            result = dict(others=others(account, device), cleared=account.get('cleared', 0),
                          removed=removed, titles=account.get('titles', {}))
        if changed:
            threading.Thread(target=send_listening, args=(user, device, changed), daemon=True).start()
        return jsonify(result)

    @app.get('/stats/cover/<item_id>')
    def stats_cover(item_id):
        if not request.user:
            abort(401)
        if not _ID.fullmatch(item_id):
            abort(404)
        path = cover_folder(profiles.request_key()) / item_id
        if path.is_symlink() or not path.is_file():
            abort(404)
        return library_tools.cover_response(path)
