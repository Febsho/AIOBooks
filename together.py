"""Achievements of one profile, and the places of other profiles in the same title.

Sharing a place is off until a profile turns it on, and only profiles that share see others."""
import re
from datetime import date, timedelta

from flask import abort, jsonify, request

import library
import profiles
import stats
import sync

_ITEM = re.compile(r'[0-9a-f]{32}')

# id, name, description, measure, goal
BADGES = (
    ('first', 'First steps', 'Read or listen for the first time', 'days', 1),
    ('streak3', 'Warming up', '3 days in a row', 'streak', 3),
    ('streak7', 'One week', '7 days in a row', 'streak', 7),
    ('streak30', 'One month', '30 days in a row', 'streak', 30),
    ('pages100', 'Page turner', 'Read 100 pages', 'pages', 100),
    ('pages1000', 'Thousand pages', 'Read 1,000 pages', 'pages', 1000),
    ('pages10000', 'Library dweller', 'Read 10,000 pages', 'pages', 10000),
    ('hours10', 'Good listener', 'Listen for 10 hours', 'listened', 10),
    ('hours100', 'All ears', 'Listen for 100 hours', 'listened', 100),
    ('done1', 'The end', 'Finish a title', 'finished', 1),
    ('done10', 'Ten down', 'Finish 10 titles', 'finished', 10),
    ('done50', 'Collector', 'Finish 50 titles', 'finished', 50),
    ('night', 'Night owl', 'An hour between midnight and 5 am', 'night', 1),
)


def measures(account, progress):
    days, pages, listened, night = set(), 0, 0.0, 0.0
    for recorded in account.get('devices', {}).values():
        for day, rows in recorded.items():
            for row in rows.values():
                if row['seconds'] > 0 or row['pages'] > 0:
                    days.add(date(*map(int, day.split('-'))))
                pages += row['pages']
                if row.get('kind') == 'audio':
                    listened += row['seconds']
                night += sum(v for h, v in row.get('hours', {}).items() if int(h) < 5)
    best = run = 0
    previous = None
    for day in sorted(days):
        run = run + 1 if previous and day - previous == timedelta(days=1) else 1
        best, previous = max(best, run), day
    finished = sum(1 for r in progress.get('items', {}).values() if r.get('done', 0) >= sync.FINISHED)
    return dict(days=len(days), streak=best, pages=pages, listened=int(listened // 3600),
                finished=finished, night=int(night // 3600))


def badges(account, progress):
    have = measures(account, progress)
    return [dict(id=key, name=name, about=about, value=min(have[measure], goal), goal=goal,
                 earned=have[measure] >= goal) for key, name, about, measure, goal in BADGES]


def place(progress, item):
    """How far a profile got in a title, or None when it never opened it."""
    record = progress.get('items', {}).get(item)
    if not record or record.get('reset'):
        return None
    return dict(done=sync.clamp(record.get('done', 0)), at=record.get('at', 0))


def companions(data, item, user):
    if not data.get(user, {}).get('together'):
        return []
    rows = []
    for name, progress in data.items():
        if name != user and progress.get('together'):
            found = place(progress, item)
            if found:
                rows.append(dict(name=name, **found))
    return sorted(rows, key=lambda row: -row['done'])


def install(app):
    @app.post('/achievements')
    def achievements():
        user = profiles.request_key()
        with stats.lock:
            account = stats.read().get(user, {})
        progress = sync.account(user)
        return jsonify(achievements=badges(account, progress), finished=measures(account, progress)['finished'])

    @app.post('/together')
    def together():
        data, user = request.json, profiles.request_key()
        share = data.get('share')
        if share is not None:
            if type(share) is not bool:
                abort(400)
            sync.change(user, lambda a: a.__setitem__('together', share))
        item, readers = data.get('item'), []
        if item is not None:
            if not isinstance(item, str) or not _ITEM.fullmatch(item):
                abort(400)
            library._locate(item)  # Only titles of this library.
            readers = companions(sync.read(), item, user)
        return jsonify(share=bool(sync.account(user).get('together')), readers=readers)
