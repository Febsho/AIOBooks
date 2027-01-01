"""A profile's preferences as one document: export, import, reset. Never connections or passwords."""
from flask import abort, jsonify, request

import metadata_prefs
import profiles
import release_prefs

_PAGES = dict(metadata=metadata_prefs.page, releases=release_prefs.page)


# Only the listed fields are changed. A reader's languages and custom catalogs survive.
TEMPLATES = {
    'listen': dict(metadata=dict(audio=dict(hideUnreleased=True, sort='newest')),
                   releases=dict(audio=dict(abridged='hide', minBitrate=128,
                                            sort=['match', 'language', 'bitrate', 'format', 'score']))),
    'reader': dict(metadata=dict(ebook=dict(descriptions='language', hideUnreleased=True)),
                   releases=dict(ebook=dict(formats=['EPUB', 'AZW3', 'MOBI', 'PDF'],
                                            sort=['match', 'language', 'format', 'smallest']))),
    'illustrated': dict(metadata=dict(manga=dict(providers=['anilist', 'jikan'],
                                               covers=['MangaDex', 'AniList', 'Open Library', 'Google Books', 'Apple Books'])),
                        releases={kind: dict(formats=['CBZ', 'CBR', 'PDF'], sort=['match', 'format', 'language'])
                                  for kind in ('comic', 'manga')}),
}


def install(app):
    @app.post('/config')
    def config_api():
        data, user = request.json, profiles.request_key()
        action = data.get('action', 'export')
        if action not in ('export', 'import', 'reset', 'template'):
            abort(400)
        changes = {}
        if action == 'template':
            key = data.get('id')
            if not isinstance(key, str) or key not in TEMPLATES:
                abort(400)
            changes = {name: _PAGES[name].checked(rows) for name, rows in TEMPLATES[key].items()}
        if action == 'import':
            config = data.get('config')
            if not isinstance(config, dict) or type(config.get('version')) is not int or config['version'] != 1:
                abort(400, description='This is not an AIOBooks configuration.')
            if set(config) - {'version', *_PAGES} or not set(config) & set(_PAGES):
                abort(400, description='This is not an AIOBooks configuration.')
            # Everything is checked before anything is written. A part that is missing stays as it is.
            changes = {name: page.checked(config[name]) for name, page in _PAGES.items() if name in config}
        try:
            for name, page in _PAGES.items():
                with page.lock:
                    if action == 'reset':
                        page.store(user, page.complete({}))
                    elif name in changes:
                        values = page.complete(page.read().get(user, {}) if action == 'template' else {})
                        for kind, row in changes[name].items():
                            values[kind].update(row)
                        page.store(user, values)
            found = {name: page.complete(page.read().get(user, {})) for name, page in _PAGES.items()}
        except (OSError, ValueError):
            app.logger.exception('Could not access the configuration')
            return jsonify(error='Settings cannot be saved. Check the settings volume.'), 503
        return jsonify(dict(version=1, **found))
