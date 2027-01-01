"""Release filters and sorting, the configuration document, and settings pages that must always load."""
import json
import secrets
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import app
import catalog
import connections
import metadata_prefs
import portal
import profiles
import providers
import release_prefs
import releases
import server


def row(ident, title, **fields):
    return dict(dict(id=ident, title=title, source='Usenet · A', kind='ebook', size=5 << 20, lang='', assumed=False),
                **fields)


class Base(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        for module, name in ((metadata_prefs, 'store'), (release_prefs, 'store'), (portal, 'store'),
                             (server, 'USERS'), (server, 'SETTINGS'), (profiles, 'STATE'), (profiles, 'FOLDER'),
                             (connections, 'cfg')):
            self.enterContext(patch.object(module, name, self.root / (module.__name__ + name)))
        self.enterContext(patch.dict(app.sessions, {}))
        self.enterContext(patch.dict(profiles._running, {}, clear=True))
        with patch.object(server, 'generate_password_hash', lambda p: 'x'):
            server.add_user('alice', 'password-1')
            server.add_user('bob', 'password-2', False)
        self.alice, self.bob = self.client_for('alice'), self.client_for('bob')

    def client_for(self, name, **session):
        client = app.app.test_client()
        sid = secrets.token_urlsafe(16)
        app.sessions[sid] = dict(username=name, until=time.time() + 60, **session)
        client.set_cookie('sid', sid)
        return client

    def post(self, client, path, body=None):
        return client.post(path, json=body or {}, headers={'Origin': 'http://localhost'})

    def acting(self, name):
        token = profiles.current.set(name)
        self.addCleanup(profiles.current.reset, token)

    def save(self, client, values, path='/release-settings'):
        return self.post(client, path, dict(action='save', values=values))


class ReleaseSettings(Base):
    def test_schema_presets_and_defaults_are_consistent(self):
        for path, page in (('/release-settings', release_prefs.page), ('/metadata-settings', metadata_prefs.page)):
            data = self.post(self.alice, path).json
            for kind in data['schema']:
                self.assertEqual(set(data['values'][kind['kind']]), {f['id'] for f in kind['fields']})
                for spec in kind['fields']:
                    self.assertTrue(spec['group'] and spec['label'], spec['id'])
                    self.assertTrue(metadata_prefs.valid(page.fields[kind['kind']][spec['id']],
                                                         page.defaults[kind['kind']][spec['id']]), spec['id'])
            for preset in data['presets']:
                self.assertEqual(self.save(self.alice, preset['values'], path).status_code, 200, preset['id'])

    def test_save_is_validated_kept_per_profile_and_reset(self):
        for bad in ({'audio': {'maxSize': -1}}, {'audio': {'maxSize': True}}, {'audio': {'formats': ['EPUB']}},
                    {'ebook': {'excludedWords': ['x' * 61]}}, {'ebook': {'excludedWords': ['a'] * 31}},
                    {'ebook': {'minBitrate': 1}}, {'film': {}}, []):
            self.assertEqual(self.save(self.alice, bad).status_code, 400, bad)
        saved = self.save(self.alice, {'ebook': {'excludedWords': [' draft ', 'draft']}}).json
        self.assertEqual(saved['values']['ebook']['excludedWords'], ['draft'])
        self.assertEqual(self.post(self.bob, '/release-settings').json['values'], release_prefs.DEFAULTS)
        reset = self.post(self.alice, '/release-settings', dict(action='reset')).json
        self.assertEqual(reset['values'], release_prefs.DEFAULTS)
        self.assertEqual(release_prefs.page.read(), {})

    def test_defaults_rank_as_before(self):
        rows = [row('1', 'Story.pdf'), row('2', 'Story.epub'), row('3', 'Story abridged.epub'),
                row('4', 'Story.epub', source='TorBox Cache', size=9 << 20), row('5', 'Story.epub', lang='de', size=20 << 20),
                row('6', 'Story.epub', match=dict(status='possible', score=9), size=30 << 20)]
        self.acting('alice')
        chosen = release_prefs.Preferences()
        for prefer in ((), ('de',)):
            self.assertEqual([r['id'] for r in releases.present(rows, prefer=prefer, prefs=chosen)],
                             [r['id'] for r in releases.present(rows, prefer=prefer)])

    def test_comic_shortened_editions_still_rank_last(self):
        rows = [row('1', 'Story abridged.cbz', kind='comic'), row('2', 'Story.cbr', kind='comic', size=20 << 20)]
        self.acting('alice')
        chosen = release_prefs.Preferences()
        self.assertEqual([r['id'] for r in releases.present(rows, prefs=chosen)], ['2', '1'])

    def test_every_filter(self):
        old = time.time() - 40 * 86400
        cases = [
            (dict(formats=['EPUB']), row('a', 'Story.pdf'), 'format'),
            (dict(unknownFormat='hide'), row('a', 'Story'), 'format'),
            (dict(abridged='hide'), row('a', 'Story abridged.epub'), 'abridged'),
            (dict(minSize=10), row('a', 'Story.epub'), 'size'),
            (dict(maxSize=1), row('a', 'Story.epub'), 'size'),
            (dict(requiredWords=['retail']), row('a', 'Story.epub'), 'keywords'),
            (dict(excludedWords=['draft']), row('a', 'Story.draft.epub'), 'keywords'),
            (dict(myLanguagesOnly=True), row('a', 'Story.epub', lang='fr'), 'language'),
            (dict(unstated='hide'), row('a', 'Story.epub', lang='de', assumed=True), 'language not stated'),
            (dict(protocols=['torrent']), row('a', 'Story.epub'), 'source type'),
            (dict(maxAge=30), row('a', 'Story.epub', published=old), 'age'),
            (dict(minSeeders=2), row('a', 'Story.epub', source='Torrent · A', seeders=1), 'seeders'),
        ]
        self.save(self.alice, {'general': dict(language='de')}, '/metadata-settings')
        self.acting('alice')
        for values, release, reason in cases:
            self.assertIsNone(release_prefs.Preferences().hidden(release), values)
            self.assertEqual(self.save(self.alice, {'ebook': values}).status_code, 200)
            self.assertEqual(release_prefs.Preferences().hidden(release), reason, values)
            self.post(self.alice, '/release-settings', dict(action='reset'))
        self.save(self.alice, {'audio': dict(minBitrate=128)})
        self.assertEqual(release_prefs.Preferences().hidden(row('a', 'Story 64kbps', kind='audio')), 'bitrate')

    def test_sorting_dedup_and_limit(self):
        self.acting('alice')
        rows = [row('small', 'Story.epub', size=1 << 20), row('big', 'Story.pdf', size=50 << 20, seeders=1),
                row('word', 'Story retail.pdf', size=20 << 20), row('copy', 'Story.epub', size=9 << 20)]

        def order(**values):
            self.post(self.alice, '/release-settings', dict(action='reset'))
            self.assertEqual(self.save(self.alice, {'ebook': values}).status_code, 200)
            chosen = release_prefs.Preferences()
            return [r['id'] for r in chosen.limit(releases.present(rows, prefs=chosen))[0]]

        self.assertEqual(order(sort=['largest'])[:2], ['big', 'word'])
        self.assertEqual(order(sort=['smallest'])[0], 'small')
        self.assertEqual(order(preferredWords=['retail'])[0], 'word')
        self.assertEqual(order(formats=['PDF', 'EPUB'])[0], 'big')
        self.assertEqual(len(order(dedup='name')), 3)
        self.assertEqual(len(order(dedup='off', maxResults=2)), 2)

    def test_search_reports_what_was_hidden_and_play_follows(self):
        book = dict(id='b1', kind='ebook', title='Story Time', author='Jane Writer', cover='', metadata={})
        found = [row('r1', 'Jane Writer - Story Time.pdf'), row('r2', 'Jane Writer - Story Time.pdf', size=9 << 20)]
        self.save(self.alice, {'ebook': dict(formats=['EPUB'])})
        sid = self.alice.get_cookie('sid').value
        app.sessions[sid]['catalog'] = {'b1': book}
        with patch.object(app.searching, 'collect', return_value=(found, [], [])), \
                patch.object(app.catalog, 'detail', side_effect=lambda b: b), \
                patch.object(app.titles, 'localized', return_value=[]), \
                patch.object(app.p, 'prowlarr_ids', return_value={}), \
                patch.object(app.orbit, 'search', return_value=[]), \
                patch.object(app, 'owned_item', return_value=None):
            data = self.post(self.alice, '/search', dict(catalogId='b1', kind='ebook')).json
            played = self.post(self.alice, '/play', dict(catalogId='b1', kind='ebook')).json
        self.assertEqual(data['results'], [])
        self.assertIn('2 releases hidden by your filters (2 format).', data['warnings'])
        self.assertEqual(played['message'], 'No release passes your filters.')

    def test_newznab_dates_are_read(self):
        self.assertEqual(connections.posted('Thu, 01 Jan 2026 00:00:00 +0000'), 1767225600)
        self.assertEqual(connections.posted('2026-01-01T00:00:00Z'), 1767225600)
        self.assertEqual(connections.release_facts('nonsense', '4'), dict(seeders=4))


class Configuration(Base):
    def test_preview_is_private_and_reuses_unfiltered_results(self):
        path = '/release-preview'
        payload = dict(kind='ebook', values=dict(formats=['PDF']), q='Island')
        with patch.object(app, 'run_search', return_value=[row('secret', 'Island EPUB', _url='hidden')]) as search:
            result = self.post(self.alice, path, payload).json
            self.assertEqual((result['total'], result['count']), (1, 0))
            payload = dict(kind='ebook', values={}, token=result['token'])
            visible = self.post(self.alice, path, payload).json
            self.assertEqual(visible['count'], 1)
            self.assertEqual(set(visible['items'][0]), {'title', 'source', 'size'})
            self.assertEqual(self.post(self.bob, path, payload).status_code, 409)
            search.assert_called_once()
        self.assertEqual(self.post(self.alice, path, dict(kind='ebook', values=dict(maxSize=-1))).status_code, 400)
        for kind in release_prefs.KINDS:
            data = self.post(self.alice, path, dict(kind=kind, values=dict(maxResults=1))).json
            self.assertEqual((data['count'], data['total']), (1, 3))

    def test_templates_preserve_other_choices(self):
        self.save(self.alice, dict(general=dict(language='de')), '/metadata-settings')
        for key in ('listen', 'reader', 'illustrated'):
            data = self.post(self.alice, '/config', dict(action='template', id=key)).json
            self.assertEqual(data['metadata']['general']['language'], 'de')
        self.assertEqual(data['releases']['audio']['minBitrate'], 128)
        self.assertEqual(data['metadata']['manga']['covers'][0], 'MangaDex')
        self.assertEqual(data['metadata']['ebook']['descriptions'], 'language')
        self.assertEqual(self.post(self.bob, '/config').json['releases'], release_prefs.DEFAULTS)


    def test_export_import_reset(self):
        self.save(self.alice, {'general': dict(language='de')}, '/metadata-settings')
        self.save(self.alice, {'ebook': dict(maxSize=50)})
        exported = self.post(self.alice, '/config', dict(action='export')).json
        self.assertEqual(set(exported), {'version', 'metadata', 'releases'})
        self.assertEqual(self.post(self.bob, '/config', dict(action='import', config=exported)).status_code, 200)
        self.assertEqual(self.post(self.bob, '/config').json, exported)
        for bad in (None, {}, {'version': 2, 'metadata': {}}, {'version': 1}, {'version': 1, 'sources': []},
                    {'version': 1, 'metadata': {'general': {'language': 'de'}}, 'releases': {'ebook': {'maxSize': 'x'}}}):
            self.assertEqual(self.post(self.bob, '/config', dict(action='import', config=bad)).status_code, 400, bad)
        self.assertEqual(self.post(self.bob, '/config').json, exported)
        defaults = self.post(self.bob, '/config', dict(action='reset')).json
        self.assertEqual(defaults['metadata'], metadata_prefs.DEFAULTS)
        self.assertEqual(defaults['releases'], release_prefs.DEFAULTS)
        self.assertEqual(self.post(self.alice, '/config').json, exported)


class MetadataOptions(Base):
    def test_old_languages_are_migrated(self):
        same = {kind: {'language': 'de'} for kind in ('ebook', 'audio', 'comic', 'manga')}
        values = metadata_prefs.complete(same)
        self.assertEqual(values['general']['language'], 'de')
        self.assertEqual(values['audio']['language'], 'same')
        values = metadata_prefs.complete({'ebook': {'language': 'de', 'ratings': False}})
        self.assertEqual((values['general']['language'], values['ebook']['language'], values['audio']['language']),
                         ('', 'de', 'same'))
        self.assertFalse(values['ebook']['ratings'])

    def test_second_language_and_content_filters(self):
        def book(ident, **fields):
            return dict(dict(id=ident, kind='ebook', title='Story ' + ident, author='Jane', language=''), **fields)

        self.save(self.alice, {'general': dict(language='de', secondLanguage='es')}, '/metadata-settings')
        self.acting('alice')
        rows = [book('en', language='eng'), book('es', language='spa'), book('de', language='ger')]
        self.assertEqual([b['id'] for b in metadata_prefs.books('ebook', rows)], ['de', 'es', 'en'])
        self.save(self.alice, {'ebook': dict(language='', secondLanguage='', hideAdult=True, hideUnreleased=True,
                                             excludeWords=['secret'], excludeGenres=['horror'], minYear=2000,
                                             minRating=3, shelfSize=1, hiddenShelves=['trending'],
                                             sort='newest')}, '/metadata-settings')
        rows = [book('ok', year=2001), book('newer', year=2020), book('adult', subjects=['Erotica']),
                book('later', year=2999), book('word', title='The Secret'), book('genre', subjects=['Horror tales']),
                book('old', year=1990), book('bad', rating=dict(average=2))]
        self.assertEqual([b['id'] for b in metadata_prefs.books('ebook', rows, q='story')], ['newer', 'ok'])
        shelves = metadata_prefs.shelves('ebook', [('Trending', rows), ('Popular titles', rows)])
        self.assertEqual([(t, len(r)) for t, r in shelves], [('Popular titles', 1)])

    def test_description_in_my_language(self):
        answer = dict(items=[dict(volumeInfo=dict(title='Story', authors=['Jane Writer'], language='de',
                                                  description='Eine lange Geschichte. ' * 8))])
        self.save(self.alice, {'general': dict(language='de'), 'ebook': dict(descriptions='language')},
                  '/metadata-settings')
        book = dict(title='Story', author='Jane Writer', description='An English text.', kind='ebook')
        with patch.object(catalog, 'get', return_value=answer) as asked:
            self.acting('bob')
            self.assertEqual(metadata_prefs.described('ebook', book), book)
            asked.assert_not_called()
            self.acting('alice')
            self.assertTrue(metadata_prefs.described('ebook', book)['description'].startswith('Eine'))


class SettingsAlwaysLoad(Base):
    PATHS = (('/session', {}), ('/server', {}), ('/portal', {}), ('/metadata-settings', {}), ('/release-settings', {}),
             ('/connections', {'action': 'list'}), ('/sources', {'action': 'list'}))

    def all_load(self, client):
        answers = {}
        for path, body in self.PATHS:
            response = self.post(client, path, body)
            self.assertEqual(response.status_code, 200, (path, response.get_data(as_text=True)[:200]))
            answers[path] = response.json
        return answers

    def test_hanging_services_do_not_hold_the_connections(self):
        release = threading.Event()
        self.addCleanup(release.set)

        def hang():
            release.wait(10)
            return []

        connections.cfg.write_text(json.dumps(dict(nntp=[dict(name='n', host='h', priority=0)])))
        with patch.object(connections, 'sabservers', hang), patch.object(providers, 'indexers', hang), \
                patch.object(connections, 'LIST_WAIT', .2):
            started = time.monotonic()
            data = self.post(self.alice, '/connections', dict(action='list')).json
        self.assertLess(time.monotonic() - started, 3)
        self.assertEqual(data['warnings'], ['SABnzbd unavailable', 'Default Prowlarr unavailable'])
        self.assertEqual(data['active'][0]['host'], 'h')

    def test_old_broken_and_guest_files(self):
        connections.cfg.write_text(json.dumps(dict(torbox='k')))  # No "sources" key.
        self.all_load(self.alice)
        guest = self.all_load(self.bob)
        self.assertNotIn('status', guest['/server'])
        connections.cfg.write_text(json.dumps(dict(sources=[{}, 'x', dict(id='1')], aidoku=None)))
        self.assertIn('A stored indexer is incomplete and was left out.',
                      self.all_load(self.alice)['/connections']['warnings'])
        connections.cfg.write_text('{broken')
        for path in (server.SETTINGS, portal.store, metadata_prefs.store, release_prefs.store, server.pending_path()):
            path.write_text('[' if path != server.SETTINGS else '{broken')
        answers = self.all_load(self.alice)
        for path, data in answers.items():
            if path != '/session':
                self.assertTrue(data.get('warnings'), path)
        self.assertEqual(portal.store.read_text(), '[', 'an unreadable file is not overwritten')
        self.assertEqual(self.save(self.alice, {'ebook': {'maxSize': 1}}).status_code, 503)
        self.all_load(self.bob)

    def test_unwritable_settings(self):
        with patch.object(server, '_store', side_effect=PermissionError()), \
                patch.object(release_prefs.page, 'write', side_effect=PermissionError()):
            data = self.all_load(self.alice)
            self.assertEqual({p['appPassword'] for p in data['/portal']['profiles']}, {''})
            self.assertTrue(data['/portal']['warnings'])
            self.assertEqual(self.save(self.alice, {'ebook': {'maxSize': 1}}).status_code, 503)

    def test_legacy_sign_in_without_a_local_account(self):
        profiles.STATE.write_text(json.dumps(dict(admins=['carol'])))
        client = self.client_for('carol', external=True, account='carol')
        data = self.all_load(client)
        self.assertEqual([p['appPassword'] for p in data['/portal']['profiles'] if p['me']], [''])


if __name__ == '__main__':
    unittest.main()
