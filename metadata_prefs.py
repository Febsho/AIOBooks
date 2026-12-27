"""Metadata preferences of a profile, per kind of title.

Shared caches stay neutral: preferences are applied to each profile's own copy of a result, and
where they change what is asked upstream, they are part of that cache's key. The defaults change
nothing."""
import copy
import json
import os
import tempfile
import threading
from pathlib import Path

from flask import abort, jsonify, request

import languages
import profiles
import server

store = Path('/settings/metadata-prefs.json')
lock = threading.RLock()

KINDS = dict(ebook='Books', audio='Audiobooks', comic='Comics', manga='Manga')
_LANGUAGES = (('', 'No preference'), ('de', 'German'), ('en', 'English'), ('fr', 'French'), ('es', 'Spanish'), ('it', 'Italian'))
_MARKETS = dict(de=('Germany',), en=('US', 'UK'), fr=('France',))
_SECTIONS = dict(classics='Everyone Knows These', charts='Apple Books charts', catalog='Catalog shelves')
_COVERS = dict(ebook=('Open Library', 'Google Books', 'Apple Books'),
               audio=('Audible', 'Open Library', 'Google Books', 'Apple Books'),
               comic=('Open Library', 'Google Books', 'Apple Books'),
               manga=('AniList', 'MangaDex', 'Open Library', 'Google Books', 'Apple Books'))
_LOOKUP = (('Audible', 'Audible (US)'), ('Audible DE', 'Audible (Germany)'), ('Open Library', 'Open Library'))


def _field(ident, label, hint, kind, options, default):
    field = dict(id=ident, label=label, hint=hint, type=kind, default=default)
    if options is not None:
        field['options'] = [dict(value=value, label=name) for value, name in options]
    return field


def _fields(kind):
    fields = [_field('language', 'Preferred language', {
        'manga': 'Releases stating this language come first when you search sources without choosing one. Also used to pick covers.'
    }.get(kind, 'Editions and store charts in this language come first, and so do releases when you search sources without '
          'choosing a language. Many catalog entries state no language.'), 'select', _LANGUAGES, '')]
    if kind != 'manga':
        fields.append(_field('otherLanguages', 'Other languages', 'What happens to catalog titles known to be in another language. '
                             'Needs a preferred language; titles of unknown language always stay.',
                             'select', (('after', 'Show after'), ('hide', 'Hide')), 'after'))
        sections = ('charts', 'catalog') if kind == 'comic' else ('classics', 'charts', 'catalog')
        fields.append(_field('sections', 'Discovery shelves', 'Which groups of shelves appear, and in which order. '
                             'Your personal shelves always stay.', 'order', [(x, _SECTIONS[x]) for x in sections], list(sections)))
    else:
        fields.append(_field('title', 'Series titles', 'Which title a manga is shown under.', 'select',
                             (('default', 'English, else Rōmaji'), ('romaji', 'Rōmaji')), 'default'))
        fields.append(_field('providers', 'Search catalogs', 'Asked in this order when you search for manga; the next one only if the '
                             'one before fails or finds nothing. Discovery shelves are shared by all profiles.',
                             'order', (('anilist', 'AniList'), ('jikan', 'MyAnimeList')), ['anilist', 'jikan']))
    fields.append(_field('covers', 'Online cover sources', 'For library titles without a good cover of their own. In the default order '
                         'all are compared and the best picture wins; once changed, the first source with a match wins.',
                         'order', [(x, x) for x in _COVERS[kind]], list(_COVERS[kind])))
    if kind != 'manga':
        fields.append(_field('lookup', 'Library details from', 'Fills in missing details of new downloads and the "Auto" lookup when '
                             'editing a title. The default order starts with German Audible for German titles.',
                             'order', _LOOKUP, [value for value, _ in _LOOKUP]))
    fields.append(_field('ratings', 'Show ratings', 'Public ratings on catalog titles.', 'toggle', None, True))
    return fields


FIELDS = {kind: {field['id']: field for field in _fields(kind)} for kind in KINDS}
DEFAULTS = {kind: {ident: field['default'] for ident, field in fields.items()} for kind, fields in FIELDS.items()}


def _preset(ident, label, hint, values):
    return dict(id=ident, label=label, hint=hint, values=values)


def _everywhere(**values):
    return {kind: {k: v for k, v in values.items() if k in FIELDS[kind]} for kind in KINDS}


PRESETS = [
    _preset('default', 'Standard', 'The settings AIOBooks starts with.', DEFAULTS),
    _preset('german', 'German first', 'German editions, releases and the German store charts first.',
            {kind: dict(values, **({'sections': ['charts', 'classics', 'catalog']} if kind in ('ebook', 'audio') else {}))
             for kind, values in _everywhere(language='de', otherLanguages='after').items()}),
    _preset('english', 'English', 'English editions and releases first; titles known to be in another language are hidden.',
            _everywhere(language='en', otherLanguages='hide')),
    _preset('manga', 'Manga reader', 'Rōmaji series titles and MangaDex covers first.',
            dict(manga=dict(title='romaji', providers=['anilist', 'jikan'],
                            covers=['MangaDex', 'AniList', 'Open Library', 'Google Books', 'Apple Books']))),
]


def schema():
    return [dict(kind=kind, label=label, fields=[{k: v for k, v in f.items() if k != 'default'} for f in FIELDS[kind].values()])
            for kind, label in KINDS.items()]


# ---- storage ----

def read():
    try:
        data = json.loads(store.read_text())
        if not isinstance(data, dict):
            raise ValueError('Metadata settings must contain an object')
        return data
    except FileNotFoundError:
        return {}


def write(data):
    temp = tempfile.NamedTemporaryFile(mode='w', dir=store.parent, delete=False)
    path = Path(temp.name)
    try:
        with temp:
            json.dump(data, temp)
        os.replace(path, store)
    finally:
        path.unlink(missing_ok=True)


def valid(field, value):
    if field['type'] == 'toggle':
        return type(value) is bool
    options = [o['value'] for o in field['options']]
    if field['type'] == 'select':
        return value in options
    return isinstance(value, list) and all(x in options for x in value) and len(set(value)) == len(value)


def complete(stored):
    """Every field of every kind: what is stored and still valid, else the default."""
    values = copy.deepcopy(DEFAULTS)
    for kind, fields in FIELDS.items():
        row = stored.get(kind) if isinstance(stored, dict) else None
        for ident, value in row.items() if isinstance(row, dict) else ():
            if ident in fields and valid(fields[ident], value):
                values[kind][ident] = value
    return values


def settings(kind):
    """The acting profile's settings. Work without a profile, such as the shared catalog, gets the defaults."""
    kind = kind if kind in KINDS else 'ebook'
    name = profiles.current.get()
    stored = {}
    if name is not None and name != profiles.NOBODY:
        try:
            with lock:
                stored = read().get(name, {})
        except (OSError, ValueError) as error:
            print('metadata settings', type(error).__name__, flush=True)
    return complete(stored)[kind]


def value(kind, field):
    return settings(kind).get(field)


def custom(kind, field):
    """A changed provider order, or None while it is the default."""
    found = value(kind, field)
    return None if found is None or found == DEFAULTS.get(kind, DEFAULTS['ebook']).get(field) else tuple(found)


# ---- applying them to a profile's copy of a result ----

def _present(book, chosen):
    changes = {}
    if book.get('kind') == 'manga' and chosen.get('title') == 'romaji':
        romaji = (book.get('metadata') or {}).get('Rōmaji')
        if romaji and romaji != book.get('title'):
            changes.update(title=romaji, aliases=list(dict.fromkeys([book['title'], *(book.get('aliases') or [])])))
            if 'short' in book:
                changes['short'] = romaji
    if not chosen.get('ratings', True) and book.get('rating'):
        changes['rating'] = None
    return dict(book, **changes) if changes else book


def book(kind, row):
    return _present(row, settings(kind))


def books(kind, rows, q=None, language=None, hide=True):
    """Preferred language first (or only). With `q`, titles that contain it stay ahead of those that do not.
    `language` is one the request asked for itself, which then wins over hiding."""
    chosen = settings(kind)
    preferred = chosen.get('language')
    if preferred:
        found = {id(b): languages.catalog_language(b) for b in rows}
        if hide and chosen.get('otherLanguages') == 'hide' and language in (None, '', preferred):
            rows = [b for b in rows if found[id(b)] in ('', preferred)]
        typed = ''.join(c if c.isalnum() else ' ' for c in (q or '').casefold()).split()

        def off_query(b):
            text = ''.join(c if c.isalnum() else ' ' for c in (b.get('title', '') + ' ' + (b.get('author') or '')).casefold())
            return not set(typed) <= set(text.split())

        rows = sorted(rows, key=lambda b: (off_query(b), found[id(b)] != preferred))
    return [_present(b, chosen) for b in rows]


def shelves(kind, groups):
    """Discovery shelves in the chosen sections, the preferred market and language first."""
    chosen = settings(kind)
    groups = list(groups)
    preferred = chosen.get('language')
    wanted = chosen.get('sections')
    if wanted is not None and (wanted != DEFAULTS[kind]['sections'] or preferred):
        def section(title):
            return 'charts' if 'Apple Books' in title else 'classics' if title == _SECTIONS['classics'] else 'catalog'
        markets = tuple('Apple Books · ' + name for name in _MARKETS.get(preferred, ()))
        picked = [group for name in wanted
                  for group in sorted((g for g in groups if section(g[0]) == name), key=lambda g: g[0] not in markets)]
        # Charts may still be loading: an empty page helps nobody.
        groups = picked if any(rows for _, rows in picked) else groups
    return [(title, books(kind, rows)) for title, rows in groups]


def release_language(kind, asked):
    """The language to list first among releases when the search names none."""
    return '' if asked or not kind else value(kind, 'language')


def install(app):
    def forget(name):
        with lock:
            data = read()
            if data.pop(name, None) is not None:
                write(data)

    server.removal_hooks.append(forget)

    @app.post('/metadata-settings')
    def metadata_settings_api():
        data, user = request.json, profiles.request_key()
        action = data.get('action', 'load')
        if action not in ('load', 'save'):
            abort(400)
        changes = data.get('values') if action == 'save' else {}
        if not isinstance(changes, dict):
            abort(400, description='Invalid settings.')
        for kind, row in changes.items():
            if kind not in FIELDS or not isinstance(row, dict):
                abort(400, description='Unknown kind of title.')
            for ident, chosen in row.items():
                if ident not in FIELDS[kind] or not valid(FIELDS[kind][ident], chosen):
                    abort(400, description='Invalid setting.')
        try:
            with lock:
                everything = read()
                values = complete(everything.get(user, {}))
                if changes:
                    for kind, row in changes.items():
                        values[kind].update(row)
                    # Only what differs is kept, so later defaults reach everyone who did not choose.
                    mine = {kind: {k: v for k, v in row.items() if v != DEFAULTS[kind][k]} for kind, row in values.items()}
                    mine = {kind: row for kind, row in mine.items() if row}
                    if mine:
                        everything[user] = mine
                    else:
                        everything.pop(user, None)
                    write(everything)
        except (OSError, ValueError):
            app.logger.exception('Could not access metadata settings')
            return jsonify(error='Settings cannot be saved. Check the settings volume.'), 503
        return jsonify(schema=schema(), presets=PRESETS, values=values)
