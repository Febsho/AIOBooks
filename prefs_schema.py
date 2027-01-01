"""Preference pages of a profile: a schema of fields per kind, and only the changed values on disk."""
import copy
import json
import os
import tempfile
import threading

from flask import abort, jsonify, request

import profiles
import server

MAX_TAGS, MAX_TAG = 30, 60


def field(ident, label, hint, kind, group, default, options=None, **extra):
    found = dict(id=ident, label=label, hint=hint, type=kind, group=group, default=default, **extra)
    if options is not None:
        found['options'] = [dict(value=value, label=name) for value, name in options]
    return found


def number(ident, label, hint, group, maximum, unit=''):
    return field(ident, label, hint, 'number', group, 0, min=0, max=maximum, **({'unit': unit} if unit else {}))


def tags(ident, label, hint, group):
    return field(ident, label, hint, 'tags', group, [])


def valid(spec, value):
    kind = spec['type']
    if kind == 'toggle':
        return type(value) is bool
    if kind == 'number':
        return type(value) is int and spec['min'] <= value <= spec['max']
    if kind == 'catalogs':
        return (isinstance(value, list) and len(value) <= 10
                and all(isinstance(item, dict) and set(item) == {'name', 'query'}
                        and all(isinstance(x, str) and 0 < len(x.strip()) <= 60 for x in item.values())
                        for item in value)
                and len({item['name'].strip().casefold() for item in value}) == len(value))
    if kind == 'tags':
        return (isinstance(value, list) and len(value) <= MAX_TAGS
                and all(isinstance(x, str) and 0 < len(x.strip()) <= MAX_TAG for x in value))
    options = [o['value'] for o in spec['options']]
    if kind == 'select':
        return value in options
    return isinstance(value, list) and all(x in options for x in value) and len(set(value)) == len(value)


def clean(spec, value):
    return list(dict.fromkeys(x.strip() for x in value)) if spec['type'] == 'tags' else value


class Page:
    """One settings page: its kinds, fields, presets and store."""

    def __init__(self, kinds, fields, path, title, version=1, migrate=None):
        self.kinds, self.title, self.version, self.migrate = kinds, title, version, migrate
        self.fields = {kind: {f['id']: f for f in fields(kind)} for kind in kinds}
        self.defaults = {kind: {ident: f['default'] for ident, f in rows.items()} for kind, rows in self.fields.items()}
        # `path` is read late, so that tests and tools can point the module elsewhere.
        self.path = path
        self.lock = threading.RLock()
        self.presets = []

    def schema(self):
        return [dict(kind=kind, label=label, fields=[{k: v for k, v in f.items() if k != 'default'}
                                                     for f in self.fields[kind].values()])
                for kind, label in self.kinds.items()]

    def read(self):
        try:
            data = json.loads(self.path().read_text())
            if not isinstance(data, dict):
                raise ValueError(self.title + ' settings must contain an object')
            return data
        except FileNotFoundError:
            return {}

    def write(self, data):
        target = self.path()
        temp = tempfile.NamedTemporaryFile(mode='w', dir=target.parent, delete=False)
        path = type(target)(temp.name)
        try:
            with temp:
                json.dump(data, temp)
            os.replace(path, target)
        finally:
            path.unlink(missing_ok=True)

    def complete(self, stored):
        """Every field of every kind: what is stored and still valid, else the default."""
        values = copy.deepcopy(self.defaults)
        if not isinstance(stored, dict):
            return values
        if self.migrate and stored and stored.get('v') != self.version:
            stored = self.migrate(stored)
        for kind, fields in self.fields.items():
            row = stored.get(kind)
            for ident, value in row.items() if isinstance(row, dict) else ():
                if ident in fields and valid(fields[ident], value):
                    values[kind][ident] = value
        return values

    def current(self):
        """The acting profile's values. Work without a profile gets the defaults."""
        name = profiles.current.get()
        stored = {}
        if name is not None and name != profiles.NOBODY:
            try:
                with self.lock:
                    stored = self.read().get(name, {})
            except (OSError, ValueError) as error:
                print(self.title, type(error).__name__, flush=True)
        return self.complete(stored)

    def checked(self, changes):
        """A valid partial set of values, or a 400."""
        if not isinstance(changes, dict):
            abort(400, description='Invalid settings.')
        result = {}
        for kind, row in changes.items():
            if kind not in self.fields or not isinstance(row, dict):
                abort(400, description='Unknown kind of title.')
            for ident, value in row.items():
                if ident not in self.fields[kind] or not valid(self.fields[kind][ident], value):
                    abort(400, description='Invalid setting: ' + str(ident)[:40])
                result.setdefault(kind, {})[ident] = clean(self.fields[kind][ident], value)
        return result

    def store(self, user, values):
        """Keep only what differs, so later defaults reach everyone who did not choose."""
        with self.lock:
            everything = self.read()
            mine = {kind: {k: v for k, v in row.items() if v != self.defaults[kind][k]} for kind, row in values.items()}
            mine = {kind: row for kind, row in mine.items() if row}
            if mine:
                everything[user] = dict(mine, v=self.version) if self.version > 1 else mine
            else:
                everything.pop(user, None)
            self.write(everything)

    def forget(self, name):
        with self.lock:
            data = self.read()
            if data.pop(name, None) is not None:
                self.write(data)

    def install(self, app, route, endpoint):
        server.removal_hooks.append(self.forget)

        def api():
            data, user = request.json, profiles.request_key()
            action = data.get('action', 'load')
            if action not in ('load', 'save', 'reset'):
                abort(400)
            changes = self.checked(data.get('values')) if action == 'save' else {}
            warnings = []
            try:
                with self.lock:
                    try:
                        values = self.complete(self.read().get(user, {}))
                    except (OSError, ValueError):
                        if action == 'save':
                            raise
                        app.logger.exception('Could not read %s settings', self.title)
                        values = self.complete({})
                        warnings.append('Your saved settings cannot be read, so the defaults are shown. Check the settings volume.')
                    if action == 'reset':
                        values = self.complete({})
                        self.store(user, values)
                    elif changes:
                        for kind, row in changes.items():
                            values[kind].update(row)
                        self.store(user, values)
            except (OSError, ValueError):
                app.logger.exception('Could not access %s settings', self.title)
                return jsonify(error='Settings cannot be saved. Check the settings volume.'), 503
            return jsonify(schema=self.schema(), presets=self.presets, values=values,
                           **({'warnings': warnings} if warnings else {}))

        app.add_url_rule(route, endpoint, api, methods=['POST'])
