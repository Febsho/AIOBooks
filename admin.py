"""Host-only dashboard: activity, users, sources and recent errors."""
import os
import time
from datetime import date, timedelta
from pathlib import Path

from flask import abort, jsonify, request

import library
import profiles
import server
import stats
import telemetry
import streaming

_jobs = {}


def _host():
    if not getattr(request, 'user', None):
        abort(401)
    if not profiles.is_host():
        return jsonify(error='Only the host can open the admin panel.'), 403


def _names():
    users = server.users()
    known = {server.identity(name, row): name for name, row in users.items()}
    host = profiles.host_name()
    if host:
        known.setdefault(host, host)
        known.setdefault(profiles.HOST, host)
    return known


def _label(profile, names=None):
    names = _names() if names is None else names
    if not profile:
        return names.get(profiles.HOST) or profiles.host_name() or 'Host'
    return names.get(profile, profile)


def machine():
    status = server.machine()
    if status.get('load') is None:
        try:
            status['load'] = round(os.getloadavg()[0], 2)
        except (OSError, AttributeError):
            pass
    if status.get('memory') is None:
        try:
            total = os.sysconf('SC_PAGE_SIZE') * os.sysconf('SC_PHYS_PAGES')
            used = free = None
            try:
                import subprocess
                page = int(subprocess.check_output(['sysctl', '-n', 'hw.pagesize'], text=True, timeout=2))
                vm = subprocess.check_output(['vm_stat'], text=True, timeout=2)
                counts = {}
                for line in vm.splitlines():
                    if ':' in line:
                        key, value = line.split(':', 1)
                        counts[key.strip()] = int(value.strip().rstrip('.'))
                free = page * (counts.get('Pages free', 0) + counts.get('Pages speculative', 0))
                used = max(0, total - free)
            except Exception:
                pass
            status['memory'] = dict(total=total, used=used, free=free)
        except (ValueError, OSError, AttributeError):
            pass
    if status.get('uptime') is None:
        try:
            status['uptime'] = int(time.time() - Path('/proc/1').stat().st_ctime)
        except OSError:
            try:
                import subprocess
                boot = subprocess.check_output(['sysctl', '-n', 'kern.boottime'], text=True, timeout=2)
                stamp = int(boot.split('sec = ')[1].split(',')[0])
                status['uptime'] = max(0, int(time.time() - stamp))
            except Exception:
                pass
    return status


def library_counts():
    counts = dict(audio=0, ebook=0, comic=0, manga=0, streamed=0, total=0)
    roots = [library.ROOT]
    try:
        if library.ROOT.is_dir() and not library.ROOT.is_symlink():
            roots.extend(path for path in library.ROOT.iterdir()
                         if path.name.startswith('.profile-') and path.is_dir() and not path.is_symlink())
    except OSError:
        return counts
    seen = set()
    for root in roots:
        try:
            entries = list(root.iterdir())
        except OSError:
            continue
        for directory in entries:
            if directory.name.startswith('.') or directory.is_symlink() or not directory.is_dir():
                continue
            try:
                ident = directory.stat().st_ino
            except OSError:
                continue
            if ident in seen:
                continue
            seen.add(ident)
            files, _ = library._find_files(directory)
            if not files:
                continue
            kind = library._kind(directory.name, files, library._metadata(directory))
            if kind in counts:
                counts[kind] += 1
                counts['total'] += 1
            if (directory / library.streaming.MANIFEST).is_file():
                counts['streamed'] += 1
    return counts


def _history():
    try:
        return stats.read()
    except Exception:
        return {}


def _account_totals(account):
    seconds = pages = last = 0
    titles = {}
    days = {}
    for recorded in account.get('devices', {}).values():
        for day, rows in recorded.items():
            bucket = days.setdefault(day, dict(seconds=0, pages=0))
            for item, row in rows.items():
                sec = float(row.get('seconds') or 0)
                pg = int(row.get('pages') or 0)
                seconds += sec
                pages += pg
                last = max(last, int(row.get('at') or 0))
                bucket['seconds'] += sec
                bucket['pages'] += pg
                title = titles.setdefault(item, dict(id=item, title=row.get('title') or item,
                                                     seconds=0, pages=0, kind=row.get('kind') or ''))
                title['seconds'] += sec
                title['pages'] += pg
                if row.get('title'):
                    title['title'] = row['title']
    for item, meta in account.get('titles', {}).items():
        if item in titles and meta.get('title'):
            titles[item]['title'] = meta['title']
    return dict(seconds=seconds, pages=pages, last=last, titles=titles, days=days)


def users():
    names = _names()
    history = _history()
    events = telemetry.rows('SELECT profile, MAX(ts) AS last FROM events GROUP BY profile')
    last_event = {row['profile']: row['last'] for row in events}
    accounts = server.users()
    pending = server.pending(accounts)
    listed = []
    seen = set()
    for username, row in accounts.items():
        ident = server.identity(username, row)
        seen.add(ident)
        totals = _account_totals(history.get(ident) or history.get(username) or {})
        listed.append(dict(
            name=username, profile=ident, host=profiles.is_owner(ident), admin=profiles.is_host(ident),
            shared=profiles.uses_host(ident), seconds=totals['seconds'], pages=totals['pages'],
            last=max(totals['last'] // 1000 if totals['last'] > 10**11 else totals['last'],
                     last_event.get(ident, 0), last_event.get('', 0) if profiles.is_owner(ident) else 0)))
    for name in profiles.state().get('admins', []):
        if name in seen or name in profiles.state().get('retired', []):
            continue
        totals = _account_totals(history.get(name) or {})
        listed.append(dict(name=name, profile=name, host=False, admin=True, shared=profiles.uses_host(name),
                           seconds=totals['seconds'], pages=totals['pages'],
                           last=max(totals['last'] // 1000 if totals['last'] > 10**11 else totals['last'],
                                    last_event.get(name, 0))))
    listed.sort(key=lambda row: (not row['host'], row['name'].casefold()))
    return dict(users=listed, pending=[dict(name=n, requestedAt=row.get('at')) for n, row in pending.items()],
                pendingCount=len(pending))


def analytics():
    history = _history()
    names = _names()
    days = {}
    titles = {}
    people = []
    today = date.today()
    for offset in range(29, -1, -1):
        day = today - timedelta(days=offset)
        key = f'{day.year}-{day.month}-{day.day}'
        days[key] = dict(day=key, seconds=0, pages=0)
    for profile, account in history.items():
        if not isinstance(account, dict):
            continue
        totals = _account_totals(account)
        people.append(dict(name=_label(profile, names), profile=profile,
                           seconds=totals['seconds'], pages=totals['pages']))
        for day, bucket in totals['days'].items():
            slot = days.setdefault(day, dict(day=day, seconds=0, pages=0))
            slot['seconds'] += bucket['seconds']
            slot['pages'] += bucket['pages']
        for item, title in totals['titles'].items():
            row = titles.setdefault(item, dict(id=item, title=title['title'], seconds=0, pages=0, kind=title['kind']))
            row['seconds'] += title['seconds']
            row['pages'] += title['pages']
            if title.get('title'):
                row['title'] = title['title']
    event_days = telemetry.rows(
        "SELECT date(ts, 'unixepoch') AS day, COUNT(*) AS n FROM events WHERE ts >= ? GROUP BY day",
        (int(time.time()) - 30 * 86400,))
    people.sort(key=lambda row: (-row['seconds'], row['name'].casefold()))
    top = sorted(titles.values(), key=lambda row: (-row['seconds'], -row['pages'], row['title']))[:12]
    series = [days[key] for key in sorted(days, key=lambda value: tuple(int(p) for p in value.split('-')))][-30:]
    return dict(days=series, titles=top, users=people, events=event_days)


def sources():
    queries = telemetry.rows('''
        SELECT source,
               COUNT(*) AS queries,
               SUM(CASE WHEN outcome='error' THEN 1 ELSE 0 END) AS errors,
               AVG(duration_ms) AS latency,
               MAX(CASE WHEN outcome='ok' THEN ts END) AS last_success,
               SUM(results) AS results
        FROM events WHERE event='query' AND source != ''
        GROUP BY source ORDER BY queries DESC''')
    pulls = telemetry.rows('''
        SELECT source, event,
               COUNT(*) AS n,
               SUM(CASE WHEN outcome='error' THEN 1 ELSE 0 END) AS errors,
               AVG(duration_ms) AS latency,
               MAX(CASE WHEN outcome='ok' THEN ts END) AS last_success
        FROM events WHERE event IN ('pull', 'fallback')
        GROUP BY source, event ORDER BY n DESC''')
    for row in queries + pulls:
        total = row.get('queries') or row.get('n') or 0
        row['error_rate'] = round((row.get('errors') or 0) / total, 3) if total else 0
        if row.get('latency') is not None:
            row['latency'] = round(row['latency'])
    return dict(queries=queries, pulls=pulls)


def errors():
    found = telemetry.rows('''
        SELECT ts, profile, event, title, source, outcome, duration_ms, detail
        FROM events
        WHERE outcome IN ('error', 'Error') OR (event='job' AND outcome='error')
        ORDER BY ts DESC, id DESC LIMIT 80''')
    names = _names()
    for row in found:
        row['name'] = _label(row.get('profile'), names)
    return dict(errors=found)


def overview():
    jobs = []
    try:
        import app as main
        source = getattr(main, 'jobs', None) or (_jobs() if callable(_jobs) else _jobs) or {}
        items = source.values() if isinstance(source, dict) else source
        for job in items:
            if job.get('active'):
                jobs.append({k: job.get(k) for k in ('id', 'title', 'kind', 'status', 'detail', 'progress', 'user', 'engine', 'source', 'transfer')})
    except Exception:
        jobs = []
    names = _names()
    for job in jobs:
        job['name'] = _label(job.get('user'), names)
        job.pop('user', None)
    live = []
    for row in telemetry.streams():
        live.append(dict(row, name=_label(row.get('profile'), names)))
    recent = telemetry.rows('SELECT COUNT(*) AS n FROM events WHERE ts >= ?', (int(time.time()) - 86400,))
    failed = telemetry.rows(
        "SELECT COUNT(*) AS n FROM events WHERE ts >= ? AND outcome IN ('error', 'Error')",
        (int(time.time()) - 86400,))
    try:
        import torrentstream
        torrents = torrentstream.engine_stats()
    except Exception:
        torrents = dict(available=False, torrents=0, download=0, upload=0, downloaded=0, size=0, items=[])
    return dict(engine=streaming.engine_stats(), torrent=torrents, streams=live, jobs=jobs, library=library_counts(), machine=machine(),
                eventsToday=(recent[0]['n'] if recent else 0),
                errorsToday=(failed[0]['n'] if failed else 0),
                users=len(server.users()), pending=len(server.pending()))


def install(app, jobs=None):
    global _jobs
    if jobs is not None:
        _jobs = jobs

    def guard(view):
        def wrapped():
            denied = _host()
            if denied:
                return denied
            return view()
        wrapped.__name__ = view.__name__
        return wrapped

    path = server.SETTINGS.with_name('stream-engine.json')
    def valid(data):
        agent = data.get('userAgent') if isinstance(data, dict) else None
        agent_ok = agent is None or (isinstance(agent, str) and '\n' not in agent and '\r' not in agent and len(agent) <= 200)
        return (isinstance(data, dict) and type(data.get('cacheMB')) is int and 16 <= data['cacheMB'] <= 512
                and type(data.get('ahead')) is int and 0 <= data['ahead'] <= 8 and agent_ok)
    try:
        initial = server._load(path)
        if valid(initial):
            streaming.tune(initial['cacheMB'], initial['ahead'])
    except (ValueError, OSError):
        pass

    @app.post('/admin/engine')
    @guard
    def admin_engine():
        if request.json:
            if not valid(request.json): abort(400, description='Choose 16–512 MiB and 0–8 articles.')
            with server.lock:
                settings = dict(cacheMB=request.json['cacheMB'], ahead=request.json['ahead'])
                server._store(server.SETTINGS.with_name('stream-engine.json'), settings)
                streaming.tune(settings['cacheMB'], settings['ahead'])
                if 'userAgent' in request.json:
                    import connections
                    agent = ' '.join(str(request.json.get('userAgent') or '').split())[:200]
                    stored = connections.own()
                    if agent:
                        stored['userAgent'] = agent
                    else:
                        stored.pop('userAgent', None)
                    connections.save(stored)
        mounts = [dict(path=p, writable=os.path.isdir(p) and os.access(p, os.W_OK))
                  for p in ('/settings','/local','/downloads','/seed','/tmp')]
        import connections
        try:
            import torrentstream
            torrents = torrentstream.engine_stats()
        except Exception:
            torrents = dict(available=False)
        return jsonify(engine=streaming.engine_stats(), torrent=torrents, mounts=mounts, userAgent=connections.user_agent())

    @app.post('/admin/overview')
    @guard
    def admin_overview():
        return jsonify(overview())

    @app.post('/admin/users')
    @guard
    def admin_users():
        return jsonify(users())

    @app.post('/admin/analytics')
    @guard
    def admin_analytics():
        return jsonify(analytics())

    @app.post('/admin/sources')
    @guard
    def admin_sources():
        return jsonify(sources())

    @app.post('/admin/errors')
    @guard
    def admin_errors():
        return jsonify(errors())

    @app.post('/admin/clear')
    @guard
    def admin_clear():
        if not telemetry.clear():
            return jsonify(error='The event log could not be cleared.'), 503
        return jsonify(ok=True)

    @app.post('/admin/export')
    @guard
    def admin_export():
        return jsonify(events=telemetry.export(), exported=int(time.time()))
