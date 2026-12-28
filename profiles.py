"""Profiles: every account has its own library, connections and downloads.

The first account is the host. The others may use the host's connections when the
host allows it, and always add their own.
"""
import contextvars
import hashlib
import json
import threading
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from flask import request

import server

STATE = Path('/settings/profiles.json')
FOLDER = Path('/settings/profiles')
# Who has a title in their library. A title without this file belongs to the host.
OWNERS = '.aio-owners'
HOST = ''
NOBODY = '\0'
# The profile a request or a background job acts for. None: the server itself.
current = contextvars.ContextVar('profile', default=None)
lock = threading.RLock()
_ACTIVE = object()


class Pool(ThreadPoolExecutor):
    """Work started for a profile keeps using that profile's connections."""

    def submit(self, fn, /, *args, **kwargs):
        return super().submit(contextvars.copy_context().run, fn, *args, **kwargs)


_background = Pool(8)
_running = {}


def background(key, work):
    """The running call of `work` for this key, or a new one, so that a hanging service holds one thread."""
    with lock:
        for old, future in list(_running.items()):
            if future.done():
                del _running[old]
        if key not in _running:
            _running[key] = _background.submit(work)
        return _running[key]


def request_key():
    return getattr(request, 'profile', request.user.get('username'))


def state():
    return server._load(STATE)


def _change(edit):
    with lock:
        data = state()
        edit(data)
        server._store(STATE, data)


_accounts = None, {}, {}


def accounts():
    """(users, names by identity), read again only after users.json changed. Do not modify them."""
    global _accounts
    path = server.USERS
    try:
        stat = path.stat()
        stamp = path, stat.st_ino, stat.st_mtime_ns, stat.st_ctime_ns, stat.st_size
    except FileNotFoundError:
        stamp = path,
    known = _accounts
    if known[0] != stamp:
        users = server.users()
        known = _accounts = stamp, users, server.identities(users)
    return known[1:]


def host_name():
    return next(iter(server.users()), None)


def managers():
    value = state().get('managers', [])
    return value if isinstance(value, list) else []


def set_manager(name, manager):
    def edit(data):
        others = [x for x in data.get('managers', []) if x != name]
        data['managers'] = others + [name] if manager else others
    _change(edit)


def is_host(name=_ACTIVE):
    """Whether a profile has the host's rights: the first account, and everyone it made an admin."""
    name = current.get() if name is _ACTIVE else name
    if name is not None and name != NOBODY and name in managers():
        return True
    return is_owner(name)


def is_owner(name=_ACTIVE):
    """The first account. Titles and lists without a profile name are its own."""
    name = current.get() if name is _ACTIVE else name
    if name is None:
        return True
    users = accounts()[0]
    # Without local accounts there are no profiles to keep apart.
    if name == NOBODY:
        return False
    if not users:
        return name not in state().get('admins', [])
    first, row = next(iter(users.items()))
    return name == server.identity(first, row)


def uses_host(name=_ACTIVE):
    """Whether the host's Usenet servers, indexers and sources are available."""
    name = current.get() if name is _ACTIVE else name
    if is_host(name):
        return True
    users, names = accounts()
    row = users.get(names.get(name))
    if isinstance(row, dict) and 'shared' in row:
        return row['shared'] is True
    flags = state()
    known = name in flags.get('admins', []) and name not in flags.get('retired', [])
    return (row is not None or known) and name not in flags.get('private', [])


def set_sharing(name, shared):
    def edit(data):
        private = set(data.get('private', [])) - {name}
        if not shared:
            private.add(name)
        data['private'] = sorted(private)
    _change(edit)


def retire(name):
    def edit(data):
        retired = data.setdefault('retired', [])
        if name not in retired:
            retired.append(name)
    _change(edit)


def add_admin(name):
    with lock:
        data = state()
        admins = data.setdefault('admins', [])
        if name not in admins:
            admins.append(name)
            server._store(STATE, data)


def key(name=_ACTIVE):
    """The name a profile is filed under. All hosts share one."""
    name = current.get() if name is _ACTIVE else name
    return HOST if is_owner(name) else name


def connections_file(name):
    return FOLDER / (hashlib.sha256(name.encode()).hexdigest()[:32] + '.json')


# ---- who has which title ----

def owners(directory):
    marker = directory / OWNERS
    if marker.is_symlink():
        return []
    try:
        stored = json.loads(marker.read_text())
    except FileNotFoundError:
        return [HOST]
    except (OSError, ValueError):
        return []
    if not isinstance(stored, list):
        return []
    users = accounts()[1]
    return [x for x in stored if isinstance(x, str) and (x == HOST or x in users)]


def set_owners(directory, names):
    server._store(directory / OWNERS, names)


def visible(directory):
    return key() in owners(directory)


def claim(directory):
    """Put a title that is already on the server into this library too."""
    with lock:
        names = owners(directory)
        if key() not in names:
            set_owners(directory, names + [key()])


def release(directory):
    """Take a title out of this library. False when nobody else has it, so the files can go."""
    with lock:
        rest = [x for x in owners(directory) if x != key()]
        if rest:
            set_owners(directory, rest)
        return bool(rest)


def forget(name, library):
    """Remove everything filed for a deleted profile, so a new one of that name starts empty."""
    with lock:
        set_sharing(name, True)
        set_manager(name, False)
        connections_file(name).unlink(missing_ok=True)
        if not library.is_dir():
            return
        for directory in library.iterdir():
            marker = directory / OWNERS
            if directory.is_symlink() or marker.is_symlink() or not marker.is_file():
                continue
            try:
                stored = json.loads(marker.read_text())
                if isinstance(stored,list) and name in stored:
                    set_owners(directory, [x for x in stored if x != name] or [HOST])
            except (OSError, ValueError):
                pass
