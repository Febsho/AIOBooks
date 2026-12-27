"""Sign-ins that survive a restart of the server.

Only a hash of each session id is stored, so the file alone does not let anyone in."""
import hashlib
import json
import os
import tempfile
import threading
import time
from pathlib import Path

store = Path('/settings/signins.json')
# Browsers limit cookies to 400 days. Every visit extends the sign-in.
LIFETIME = 400 * 86400
RENEW = 7 * 86400


def digest(sid):
    return hashlib.sha256(sid.encode()).hexdigest()


class Sessions(dict):
    def __init__(self):
        super().__init__()
        self.lock = threading.RLock()

    def _read(self):
        try:
            data = json.loads(store.read_text())
            return data if isinstance(data, dict) else {}
        except (OSError, ValueError):
            return {}

    def _write(self, data):
        now = time.time()
        data = {k: v for k, v in data.items() if v['until'] > now}
        try:
            temp = tempfile.NamedTemporaryFile(mode='w', dir=store.parent, delete=False)
        except OSError:
            return
        path = Path(temp.name)
        try:
            with temp:
                json.dump(data, temp)
            os.chmod(path, 0o600)
            os.replace(path, store)
        except OSError as error:
            print('signins', type(error).__name__, flush=True)
        finally:
            path.unlink(missing_ok=True)

    def remember(self, sid):
        """Keep this sign-in across restarts."""
        with self.lock:
            session = super().get(sid)
            if session is None:
                return  # Signed out meanwhile.
            data = self._read()
            data[digest(sid)] = {k: session[k] for k in ('username', 'until', 'account', 'generation', 'external', 'jellyfin', 'device', 'app') if k in session}
            self._write(data)

    def get(self, sid, default=None):
        found = super().get(sid)
        now = time.time()
        if found is None and sid:
            with self.lock:
                found = super().get(sid)
                row = self._read().get(digest(sid)) if found is None else None
                if row and row['until'] > now:
                    found = self[sid] = dict(row, legacy='account' not in row, token='', books=[], results={})
        if found is None:
            return default
        if 'token' in found and 'username' in found and now < found['until'] < now + LIFETIME - RENEW:
            found['until'] = now + LIFETIME
            self.remember(sid)
        return found

    def pop(self, sid, *default):
        with self.lock:
            data = self._read()
            if data.pop(digest(sid), None) is not None:
                self._write(data)
            return super().pop(sid, *default)

    def forget_user(self, name, keep='', app_only=False):
        """After a new password or a removed profile, only the current browser stays signed in."""
        with self.lock:
            data, kept = self._read(), digest(keep) if keep else ''
            left = {k: v for k, v in data.items() if v.get('account', v['username']) != name or k == kept
                    or app_only and not v.get('app')}
            if len(left) != len(data):
                self._write(left)
            for sid, session in list(self.items()):
                if (session.get('account', session['username']) == name and sid != keep
                        and (not app_only or session.get('app'))):
                    super().pop(sid, None)
