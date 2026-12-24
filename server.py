"""Server-wide settings and local accounts. Audiobookshelf and SABnzbd are optional."""
import json
import os
import re
import secrets
import threading
from pathlib import Path
from urllib.parse import urlsplit

import requests
from flask import abort, jsonify, request
from werkzeug.security import check_password_hash, generate_password_hash

SETTINGS = Path('/settings/server.json')
USERS = Path('/settings/users.json')
lock = threading.RLock()
# Printed to the log while no account exists, so a stranger cannot claim a fresh server.
setup_code = secrets.token_hex(4)


def _load(path):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return {}


def _store(path, data):
    temp = path.with_suffix('.tmp')
    with open(temp, 'w', opener=lambda p, flags: os.open(p, flags, 0o600)) as handle:
        json.dump(data, handle)
    temp.replace(path)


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


def valid_name(name):
    return isinstance(name, str) and bool(re.fullmatch(r'[\w.@ -]{1,64}', name)) and name == name.strip()


def add_user(name, password):
    if not valid_name(name):
        raise ValueError('Use letters, numbers, spaces and . _ - @ in the username.')
    if not isinstance(password, str) or not 8 <= len(password) <= 200:
        raise ValueError('The password needs at least 8 characters.')
    with lock:
        data = users()
        if name.casefold() in (x.casefold() for x in data):
            raise ValueError('That user already exists.')
        data[name] = generate_password_hash(password)
        _store(USERS, data)


def check(name, password):
    stored = users().get(name)
    return bool(stored and isinstance(password, str) and check_password_hash(stored, password))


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


def install(app, sessions):
    if not users():
        print('AIOBooks setup code:', setup_code, flush=True)

    import profiles

    @app.post('/server')
    def server_settings():
        data, user = request.json, request.user['username']
        action = data.get('action', 'load')
        host = profiles.is_host(user)
        try:
            if action in ('save', 'adduser', 'removeuser', 'share') and not host:
                return jsonify(error='Only the host can do this.'), 403
            if action == 'save':
                save(data)
            elif action == 'adduser':
                add_user(data.get('username'), data.get('password'))
                profiles.set_sharing(data['username'], data.get('share') is not False)
            elif action == 'share':
                if not valid_name(data.get('username')) or data['username'] not in users():
                    raise ValueError('Unknown profile.')
                profiles.set_sharing(data['username'], data.get('share') is True)
            elif action in ('removeuser', 'password'):
                with lock:
                    stored = users()
                    name = data.get('username') if action == 'removeuser' else user
                    if action == 'removeuser':
                        if not valid_name(name) or name == user or name not in stored or name == profiles.host_name():
                            raise ValueError('You cannot remove this account.')
                        for hook in removal_hooks:
                            hook(name)
                        del stored[name]
                    else:
                        if not check(user, data.get('current')):
                            raise ValueError('The current password is wrong.')
                        if not isinstance(data.get('password'), str) or not 8 <= len(data['password']) <= 200:
                            raise ValueError('The password needs at least 8 characters.')
                        stored[name] = generate_password_hash(data['password'])
                    _store(USERS, stored)
                # Signed-in browsers of that account have to sign in again.
                if hasattr(sessions, 'forget_user'):
                    sessions.forget_user(name, request.sid)
                else:
                    for key, value in list(sessions.items()):
                        if value['username'] == name and key != request.sid:
                            sessions.pop(key, None)
            elif action != 'load':
                abort(400)
            # Other profiles see who there is, not how the server is set up.
            settings = public() if host else dict(public(), sab_url='', abs_url='', download_dir='', abs_library='',
                                                  sab_key_set=False, abs_key_set=False)
            return jsonify(settings=settings, users=sorted(users()), me=user, host=host,
                           profiles=[dict(name=n, host=profiles.is_host(n), shared=profiles.uses_host(n))
                                     for n in sorted(users())])
        except ValueError as error:
            return jsonify(error=str(error)), 400
        except OSError as error:
            print('server', type(error).__name__, error, flush=True)
            return jsonify(error='The server cannot write to /settings. Check the volume permissions.'), 400
