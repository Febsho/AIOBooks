"""Server-wide settings and local accounts. Audiobookshelf and SABnzbd are optional."""
import json
import os
import re
import secrets
import threading
import tempfile
import time
from pathlib import Path
from urllib.parse import urlsplit

import requests
from flask import abort, jsonify, request
from werkzeug.security import check_password_hash, generate_password_hash

SETTINGS = Path('/settings/server.json')
USERS = Path('/settings/users.json')
lock = threading.RLock()
# Printed to the log while no account exists, so a stranger cannot claim a fresh server.
setup_code = secrets.token_hex(8)
PENDING_LIMIT = 40
_DUMMY_PASSWORD = generate_password_hash(secrets.token_urlsafe(32))


def _load(path):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return {}


def _store(path, data):
    with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, delete=False) as handle:
        temp = Path(handle.name)
        try:
            json.dump(data, handle)
            handle.close()
            temp.replace(path)
        finally:
            temp.unlink(missing_ok=True)


def get():
    stored = _load(SETTINGS)
    values = dict(downloader='builtin', download_dir='/downloads',
                  sab_url='http://aiobooks-sab:8080', sab_key=os.getenv('SAB_KEY', ''),
                  abs_url=os.getenv('ABS_URL', ''), abs_key='', abs_library='')
    values.update({k: v for k, v in stored.items() if k in values})
    return values


def download_dir():
    return Path(get()['download_dir'])


# ---- accounts ----

def users():
    return _load(USERS)


def find_name(name, data):
    if not isinstance(name, str):
        return None
    if name in data:
        return name
    return next((n for n in data if n.casefold() == name.casefold()), None)


def identity(name, row):
    return row.get('id', name) if isinstance(row, dict) else name


def identities(data=None):
    data = users() if data is None else data
    return {identity(name, row): name for name, row in data.items()}


def generation(row):
    return row.get('generation', '') if isinstance(row, dict) else ''


def valid_name(name):
    return (isinstance(name, str) and len(name) <= 64
            and bool(re.fullmatch(r'[\w.@ -]+', name))
            and name == name.strip(' .') and any(c.isalnum() for c in name))


def valid_password(password):
    return (isinstance(password, str) and 8 <= len(password) <= 200
            and not any('\ud800' <= char <= '\udfff' for char in password))


def validate(name, password=None, *, rename=False):
    if not valid_name(name):
        raise ValueError('Enter a username using letters, numbers, spaces or . _ - @. Start and end without a space or dot.')
    if not rename and not valid_password(password):
        raise ValueError('Use a password of 8 to 200 characters.')


def pending_path():
    return USERS.with_name('pending-accounts.json')


def pending(data=None):
    data = users() if data is None else data
    names = {name.casefold() for name in data}
    return {name: row for name, row in _load(pending_path()).items() if name.casefold() not in names}


def new_identity(name, data):
    import profiles
    used = identities(data).keys() | set(profiles.state().get('retired', []))
    return 'id:' + secrets.token_hex(16) if name in used else name


def add_user(name, password, shared=False):
    import profiles
    validate(name, password)
    with lock:
        data = users()
        if find_name(name, data) or find_name(name, pending(data)) or find_name(name, profiles.state().get('admins', [])):
            raise ValueError('That username is unavailable.')
        user = new_identity(name, data)
        data[name] = dict(id=user, password=generate_password_hash(password), shared=shared)
        _store(USERS, data)


def register(name, password):
    import profiles
    validate(name, password)
    hashed = generate_password_hash(password)
    with lock:
        data = users()
        if not data:
            raise ValueError('The host must finish setup before you can register.')
        queue = pending(data)
        if len(queue) >= PENDING_LIMIT:
            raise OverflowError('Registration is temporarily full. Try again later.')
        if find_name(name, data) or find_name(name, queue) or find_name(name, profiles.state().get('admins', [])):
            return
        queue[name] = dict(password=hashed, at=int(time.time()))
        _store(pending_path(), queue)


def password_matches(row, password):
    hashed = row.get('password') if isinstance(row, dict) else row
    if not isinstance(password, str) or len(password) > 200:
        return False
    try:
        valid = check_password_hash(hashed or _DUMMY_PASSWORD, password)
    except (ValueError, UnicodeEncodeError):
        return False
    return bool(hashed and valid)


def check(name, password):
    data = users()
    return password_matches(data.get(find_name(name, data)), password)


# ---- Audiobookshelf, only when configured ----

def audiobookshelf():
    """(url, headers, library id or '') when an address and API key are saved, else None."""
    s = get()
    if not (s['abs_url'] and s['abs_key']):
        return None
    return s['abs_url'], {'Authorization': 'Bearer ' + s['abs_key']}, s['abs_library']


def abs_libraries(url, headers):
    r = requests.get(url + '/api/libraries', headers=headers, timeout=12)
    r.raise_for_status()
    return [x for x in r.json()['libraries'] if x.get('mediaType') == 'book']


def machine():
    """Disk space and load of the server, for the admin's overview."""
    import shutil
    status = dict(disks=[], cpus=os.cpu_count() or 1, load=None, memory=None, uptime=None)
    seen = set()
    for label, folder in (('Downloads', get().get('download_dir')), ('Library', '/local'), ('Settings', '/settings')):
        try:
            usage, device = shutil.disk_usage(folder), os.stat(folder).st_dev
        except (OSError, TypeError):
            continue
        if device not in seen:
            seen.add(device)
            status['disks'].append(dict(name=label, total=usage.total, used=usage.used, free=usage.free))
    try:
        status['load'] = round(os.getloadavg()[0], 2)
    except (OSError, AttributeError):
        pass
    try:
        with open('/proc/meminfo') as handle:
            rows = dict(line.split(':', 1) for line in handle)
        total, free = (int(rows[k].split()[0]) * 1024 for k in ('MemTotal', 'MemAvailable'))
        status['memory'] = dict(total=total, used=total - free, free=free)
        with open('/proc/uptime') as handle:
            status['uptime'] = int(float(handle.read().split()[0]))
    except (OSError, ValueError, KeyError):
        pass
    return status


STATUS_WAIT = 3

# Called with the name of an account that is about to be removed.
removal_hooks = []


# ---- settings ----

def _address(value):
    value = str(value or '').strip().rstrip('/')
    if value:
        u = urlsplit(value)
        if u.scheme not in ('http', 'https') or not u.hostname or u.query or u.fragment or u.username:
            raise ValueError('Enter an address like http://host:port.')
    return value


def _folder(value):
    path = Path(str(value or '').strip())
    if not path.is_absolute() or '..' in path.parts or path == Path('/'):
        raise ValueError('Enter a full folder path such as /downloads.')
    path = path.resolve()
    for reserved in ('/local', '/settings', '/app'):
        if path.is_relative_to(reserved):
            raise ValueError('The download folder must be outside ' + reserved + '.')
    try:
        path.mkdir(parents=True, exist_ok=True)
        probe = path / ('.aio-write-' + secrets.token_hex(6))
        probe.touch()
        probe.unlink()
    except OSError:
        raise ValueError('The app cannot write to that folder. Mount it into the container first.')
    return str(path)


def save(data):
    old = get()
    new = dict(old)
    if data.get('downloader') not in ('builtin', 'sabnzbd'):
        raise ValueError('Choose a downloader.')
    new['downloader'] = data['downloader']
    new['download_dir'] = _folder(data.get('download_dir'))
    for key in ('sab_url', 'abs_url'):
        new[key] = _address(data.get(key))
    for key, address in (('sab_key', 'sab_url'), ('abs_key', 'abs_url')):
        typed = str(data.get(key) or '').strip()
        if typed and (len(typed) > 4000 or not typed.isascii() or any(c.isspace() for c in typed)):
            raise ValueError('Invalid API key.')
        # A stored key is never sent to a new address.
        new[key] = typed or (old[key] if new[address] == old[address] else '')
    new['abs_library'] = str(data.get('abs_library') or '').strip()
    if new['downloader'] == 'sabnzbd' and not (new['sab_url'] and new['sab_key']):
        raise ValueError('SABnzbd needs an address and an API key.')
    if new['abs_url']:
        if not new['abs_key']:
            raise ValueError('Audiobookshelf needs an API key.')
        try:
            found = abs_libraries(new['abs_url'], {'Authorization': 'Bearer ' + new['abs_key']})
        except (requests.RequestException, ValueError, KeyError):
            raise ValueError('Audiobookshelf did not accept this address and key.')
        ids = [x['id'] for x in found]
        if not new['abs_library'] and ids:
            new['abs_library'] = ids[0]
        if new['abs_library'] not in ids:
            raise ValueError('Audiobookshelf has no book library with that ID.')
    with lock:
        _store(SETTINGS, new)


def public():
    s = get()
    return dict(downloader=s['downloader'], download_dir=s['download_dir'], sab_url=s['sab_url'],
                sab_key_set=bool(s['sab_key']), abs_url=s['abs_url'], abs_key_set=bool(s['abs_key']),
                abs_library=s['abs_library'])


def install(app, sessions, verify_external):
    if not users():
        print('AIOBooks setup code:', setup_code, flush=True)

    import profiles

    def snapshot(user, host):
        warnings = []

        def part(work, fallback, warning='Some account files could not be read. Check the settings volume.'):
            try:
                return work()
            except Exception as error:
                print('server', type(error).__name__, flush=True)
                if warning not in warnings:
                    warnings.append(warning)
                return fallback

        name = part(lambda: identities().get(user), None) or request.user.get('username') or request.username
        if not host:
            return dict(settings={}, users=[], profiles=[], pending=[], pendingCount=0, me=name, host=False)
        accounts = part(users, {})
        queue = part(lambda: pending(accounts), {})
        known = {n: identity(n, row) for n, row in accounts.items()}
        state = part(profiles.state, {})
        known.update({n:n for n in state.get('admins', []) if n not in known.values()
                      and n not in state.get('retired', []) and find_name(n, accounts) is None})
        # A network folder that hangs must not hold the page.
        status = part(lambda: profiles.background(('machine',), machine).result(STATUS_WAIT),
                      dict(disks=[], cpus=os.cpu_count() or 1, load=None, memory=None, uptime=None),
                      'The server status is not available right now.')
        return dict(settings=part(public, {}, 'The server settings could not be read. Check the settings volume.'),
                    users=sorted(known), me=name, host=True, pendingCount=len(queue),
                    pending=[dict(name=n, requestedAt=row.get('at') if isinstance(row, dict) else None)
                             for n, row in queue.items()],
                    profiles=[dict(name=n, host=profiles.is_owner(known[n]), admin=profiles.is_host(known[n]),
                                   shared=profiles.uses_host(known[n])) for n in sorted(known)],
                    status=status, **({'warnings': warnings} if warnings else {}))

    @app.post('/server')
    def server_settings():
        data, user = request.json, request.profile
        action = data.get('action', 'load')
        host = profiles.is_host(user)
        if action in ('save', 'adduser', 'removeuser', 'share', 'approve', 'reject', 'admin') and not host:
            return jsonify(error='Only the host can do this.'), 403
        try:
            if action == 'save':
                save(data)
            elif action == 'adduser':
                add_user(data.get('username'), data.get('password'), data.get('share') is True)
            elif action == 'admin':
                accounts = users()
                name = find_name(data.get('username'), accounts)
                if name is None or profiles.is_owner(identity(name, accounts[name])):
                    raise ValueError('This account cannot be changed.')
                profiles.set_manager(identity(name, accounts[name]), data.get('admin') is True)
            elif action in ('share', 'approve', 'reject', 'removeuser', 'password', 'rename'):
                existing = users()
                current = data.get('current')
                external = (action in ('password','rename') and user not in identities(existing)
                            and bool(existing) and isinstance(current,str) and 0 < len(current) <= 200
                            and user in profiles.state().get('admins', [])
                            and verify_external(user,current))
                with lock:
                    accounts = users()
                    name = find_name(data.get('username'), accounts)
                    if action in ('approve', 'reject'):
                        queue = pending(accounts)
                        name = find_name(data.get('username'), queue)
                        if name is None:
                            raise ValueError('Unknown registration request.')
                        row = queue.pop(name)
                        if action == 'approve':
                            account_id = new_identity(name, accounts)
                            accounts[name] = dict(id=account_id, password=row['password'], shared=False)
                            _store(USERS, accounts)
                        _store(pending_path(), queue)
                    elif action == 'share':
                        shared = data.get('share') is True
                        if name is None:
                            legacy = find_name(data.get('username'), profiles.state().get('admins', []))
                            if legacy is None or legacy in identities(accounts) or legacy in profiles.state().get('retired', []):
                                raise ValueError('Unknown guest profile.')
                            profiles.set_sharing(legacy, shared)
                        else:
                            if profiles.is_owner(identity(name, accounts[name])):
                                raise ValueError('Unknown guest profile.')
                            row = accounts[name]
                            if isinstance(row, str):
                                row = dict(id=name, password=row)
                            row['shared'] = shared
                            accounts[name] = row
                            _store(USERS, accounts)
                    elif action == 'removeuser':
                        if name is None:
                            account_id = find_name(data.get('username'), profiles.state().get('admins', []))
                            if account_id is None or account_id in identities(accounts):
                                raise ValueError('You cannot remove this account.')
                        else:
                            account_id = identity(name, accounts[name])
                        if profiles.is_owner(account_id) or account_id == user:
                            raise ValueError('You cannot remove this account.')
                        profiles.retire(account_id)
                        if name is not None:
                            del accounts[name]
                            _store(USERS, accounts)
                        sessions.forget_user(account_id)
                        for hook in removal_hooks:
                            hook(account_id)
                    else:
                        old = identities(accounts).get(user)
                        stored = accounts.get(old)
                        adopt = (old is None and external and user not in profiles.state().get('retired', [])
                                 and not find_name(user, accounts) and not find_name(user, pending(accounts)))
                        if not adopt and not password_matches(stored, current):
                            raise ValueError('The current password is wrong.')
                        if adopt:
                            old = user
                            stored = dict(id=user, password='', shared=profiles.uses_host(user))
                        row = dict(stored) if isinstance(stored, dict) else dict(id=user, password=stored)
                        if action == 'password':
                            new_password = data.get('password')
                            if not valid_password(new_password):
                                raise ValueError('Use a password of 8 to 200 characters.')
                            row.update(password=generate_password_hash(new_password), generation=secrets.token_hex(16))
                            accounts[old] = row
                            _store(USERS, accounts)
                            request.user.update(generation=row['generation'], account=user, external=False)
                            if adopt:
                                import sync
                                sync.forget_signin(user)
                            sessions.forget_user(user, '' if getattr(request, 'jellyfin_token', False) else request.sid)
                            if request.sid in sessions:
                                sessions.remember(request.sid)
                        else:
                            new = data.get('username')
                            validate(new, rename=True)
                            collision = find_name(new, accounts)
                            legacy = find_name(new, profiles.state().get('admins', []))
                            if ((collision is not None and collision != old) or find_name(new, pending(accounts))
                                    or legacy is not None and legacy != user):
                                raise ValueError('That username is unavailable.')
                            if adopt:
                                row['password'] = generate_password_hash(current)
                                accounts[old] = row
                            _store(USERS, {new if n == old else n: row if n == old else v for n, v in accounts.items()})
            elif action != 'load':
                abort(400)
            return jsonify(snapshot(user, host))
        except ValueError as error:
            return jsonify(error=str(error)), 400
        except OSError as error:
            print('server', type(error).__name__, error, flush=True)
            return jsonify(error='The server cannot write to /settings. Check the volume permissions.'), 503
