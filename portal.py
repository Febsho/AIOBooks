"""The start page's profile overview and the app passwords for Jellyfin clients and OPDS readers.

An app password only signs in there. It never gives access to the web app's own routes."""
import hashlib
import secrets
from pathlib import Path

from flask import abort, jsonify, request

import profiles
import server

store = Path('/settings/portal.json')
# Easy to type on a TV or e-reader: no l, o, 0 or 1.
_ALPHABET = 'abcdefghijkmnpqrstuvwxyz23456789'


def _passwords():
    try:
        data = server._load(store)
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def _new():
    return '-'.join(''.join(secrets.choice(_ALPHABET) for _ in range(5)) for _ in range(4))


def matches(account, password):
    stored = _passwords().get(account)
    return bool(stored) and secrets.compare_digest(stored.encode(), password.encode('utf-8', 'surrogatepass'))


def mark(account):
    """Stored with a sign-in made with the app password, so that it ends when the password changes."""
    stored = _passwords().get(account)
    return hashlib.sha256(stored.encode()).hexdigest() if stored else None


def forget(account):
    with server.lock:
        data = server._load(store)
        if data.pop(account, None) is not None:
            server._store(store, data)


def install(app, sessions, browser_sessions):
    server.removal_hooks.append(forget)

    @app.post('/portal')
    def portal_overview():
        # Cookie sign-ins only: the token of a Jellyfin client must not read passwords.
        if request.jellyfin_token:
            abort(403)
        action = request.json.get('action', 'load')
        if action not in ('load', 'rotate'):
            abort(400)
        owner = profiles.is_owner()
        signed = {key for _, _, key, _ in browser_sessions()}
        warnings = []
        try:
            with server.lock:
                accounts = server.users()
                try:
                    data = server._load(store)
                    if not isinstance(data, dict):
                        raise ValueError('App passwords must contain an object')
                    readable = True
                except (OSError, ValueError):
                    if action == 'rotate':
                        raise
                    # Never overwrite a file that cannot be read.
                    data, readable = {}, False
                    warnings.append('App passwords cannot be read. Check the settings volume.')
                changed = False
                if action == 'rotate':
                    name = server.find_name(request.json.get('name'), accounts)
                    account = server.identity(name, accounts[name]) if name is not None else None
                    if not owner and account != request.profile:
                        return jsonify(error='You can only change your own app password.'), 403
                    if account is None:
                        return jsonify(error='Unknown profile.'), 400
                    data[account] = _new()
                    rotated, changed = account, True
                rows, unsaved = [], set()
                for name, row in accounts.items():
                    account = server.identity(name, row)
                    if not owner and account != request.profile:
                        continue
                    if account not in data and readable:
                        data[account] = _new()
                        unsaved.add(account)
                        changed = True
                    rows.append((name, account, data.get(account, '')))
                if changed:
                    try:
                        server._store(store, data)
                    except OSError:
                        if action == 'rotate':
                            raise
                        # A password that was not saved would not work: show none.
                        rows = [(n, a, '' if a in unsaved else p) for n, a, p in rows]
                        warnings.append('App passwords cannot be saved. Check the settings volume permissions.')
                if action == 'rotate':
                    sessions.forget_user(rotated, app_only=True)
        except (OSError, ValueError) as error:
            print('portal', type(error).__name__, flush=True)
            return jsonify(error='The server cannot write to /settings. Check the volume permissions.'), 503
        # Older Audiobookshelf sign-ins have no local account, and so no app password.
        if not any(account == request.profile for _, account, _ in rows):
            rows.append((request.username, request.profile, ''))
        origin = request.headers.get('Origin') or request.host_url.rstrip('/')
        return jsonify(me=request.username, owner=owner,
                       links=dict(web=origin + '/app', jellyfin=origin, opds=origin + '/opds'),
                       profiles=[dict(name=name, me=account == request.profile, host=profiles.is_owner(account),
                                      admin=profiles.is_host(account), shared=profiles.uses_host(account),
                                      signedIn=account in signed, appPassword=password)
                                 for name, account, password in rows],
                       **({'warnings': warnings} if warnings else {}))
