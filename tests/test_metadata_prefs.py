import secrets
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import app
import catalog
import covers
import library_tools
import manga
import metadata_prefs
import profiles
import releases


def book(key, title, **fields):
    return dict(dict(id=key, kind='ebook', title=title, author='Jane Writer', cover='', language='en'), **fields)


class MetadataSettings(unittest.TestCase):
    def test_custom_catalogs_respect_order_filters_and_profile(self):
        rules = [dict(name='Fantasy', query='fantasy'), dict(name='My author', query='writer')]
        self.assertEqual(self.save(self.alice, dict(ebook=dict(catalogs=rules * 2))).status_code, 400)
        self.assertEqual(self.save(self.alice, dict(ebook=dict(catalogs=rules, excludeWords=['Skip']))).status_code, 200)
        self.acting('alice')
        a = book('a', 'One', subjects=['Fantasy'])
        groups = [('First', [a, book('b', 'Skip')]), ('Second', [a])]
        result = metadata_prefs.shelves('ebook', groups)
        self.assertEqual(result[:2], [('Fantasy', [a]), ('My author', [a])])
        self.assertEqual(len(metadata_prefs.shelves('ebook', groups, personal=True)), 2)
        self.assertEqual(self.post(self.bob, '/metadata-settings', {}).json['values']['ebook']['catalogs'], [])

    def test_explicit_catalog_source(self):
        self.save(self.alice, dict(ebook=dict(catalogSource='charts')))
        self.acting('alice')
        with patch.object(catalog.storecharts, 'cached', return_value=[[book('one', 'Island')]]), \
                patch.object(catalog, '_search') as remote:
            self.assertEqual(catalog.search('Island', 'ebook', 'global')[0]['id'], 'one')
            remote.assert_not_called()


    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.enterContext(patch.object(metadata_prefs, 'store', Path(folder.name) / 'metadata.json'))
        self.enterContext(patch.dict(app.sessions, {}))
        self.alice, self.bob = self.client_for('alice'), self.client_for('bob')

    def client_for(self, name):
        client = app.app.test_client()
        sid = secrets.token_urlsafe(16)
        app.sessions[sid] = dict(username=name, until=time.time() + 60)
        client.set_cookie('sid', sid)
        return client

    def post(self, client, path, body):
        return client.post(path, json=body, headers={'Origin': 'http://localhost'})

    def save(self, client, values):
        return self.post(client, '/metadata-settings', dict(action='save', values=values))

    def acting(self, name):
        token = profiles.current.set(name)
        self.addCleanup(profiles.current.reset, token)

    def test_load_gives_schema_presets_and_complete_defaults(self):
        data = self.post(self.alice, '/metadata-settings', {}).json
        self.assertEqual([row['kind'] for row in data['schema']], ['general', 'ebook', 'audio', 'comic', 'manga'])
        for row in data['schema']:
            self.assertEqual(set(data['values'][row['kind']]), {f['id'] for f in row['fields']})
        for preset in data['presets']:
            for kind, values in preset['values'].items():
                for ident, value in values.items():
                    self.assertTrue(metadata_prefs.valid(metadata_prefs.FIELDS[kind][ident], value), (preset['id'], ident))
            self.assertEqual(self.save(self.alice, preset['values']).status_code, 200)

    def test_save_is_per_profile_and_validated(self):
        self.assertEqual(self.save(self.alice, {'ebook': {'language': 'de'}}).json['values']['ebook']['language'], 'de')
        self.assertEqual(self.post(self.bob, '/metadata-settings', {}).json['values'], metadata_prefs.DEFAULTS)
        for bad in ({'ebook': {'language': 'xx'}}, {'ebook': {'covers': ['AniList']}}, {'ebook': {'ratings': 'no'}},
                    {'manga': {'providers': ['anilist', 'anilist']}}, {'film': {}}, {'ebook': {'nope': 1}}):
            self.assertEqual(self.save(self.alice, bad).status_code, 400, bad)
        self.save(self.alice, {'ebook': {'language': 'same'}})
        self.assertEqual(metadata_prefs.read(), {})

    def test_catalog_and_detail_follow_only_their_profile(self):
        rows = [book('a', 'Story', rating=dict(average=4, count=2)),
                book('b', 'Geschichte', language='de', rating=dict(average=4, count=2))]
        shelves = [('Trending', rows), ('Apple Books · US', rows[:1]), ('Apple Books · Germany', rows[1:])]
        self.save(self.alice, {'ebook': dict(language='de', sections=['charts', 'catalog'], ratings=False)})
        with patch.object(catalog, 'shelves', return_value=shelves), patch.object(app.library, '_library_items', return_value=[]), \
                patch.object(catalog, 'detail', side_effect=lambda b: b):
            mine = self.post(self.alice, '/catalog', dict(kind='ebook')).json['groups']
            other = self.post(self.bob, '/catalog', dict(kind='ebook')).json['groups']
            detail = self.post(self.alice, '/detail', dict(id='a')).json['book']
        self.assertEqual([g['title'] for g in mine], ['Apple Books · Germany', 'Apple Books · US', 'Trending'])
        self.assertEqual([b['id'] for b in mine[2]['items']], ['b', 'a'])
        self.assertIsNone(mine[2]['items'][0]['rating'])
        self.assertIsNone(detail['rating'])
        self.assertEqual([g['title'] for g in other], [g for g, _ in shelves])
        self.assertEqual([b['id'] for b in other[0]['items']], ['a', 'b'])
        self.assertTrue(other[0]['items'][0]['rating'])
        self.assertTrue(rows[0]['rating'], 'shared rows stay untouched')

    def test_personal_shelves_respect_hiding_and_size_without_changing_position(self):
        rows = [book(str(i), f'Story {i}') for i in range(5)]
        shelves = [('Chart one', rows), ('Chart two', rows), ('Trending', rows)]
        with patch.object(catalog, 'shelves', return_value=shelves), patch.object(app.library, '_library_items', return_value=[]), \
                patch.object(app.sync, 'positions', return_value={}), \
                patch('related.personal', return_value=[('Because you read a book', rows)]):
            self.assertEqual(self.save(self.alice, {'ebook': {'shelfSize': 2}}).status_code, 200)
            groups = self.post(self.alice, '/catalog', dict(kind='ebook')).json['groups']
            self.assertEqual([g['title'] for g in groups], ['Chart one', 'Chart two', 'Because you read a book', 'Trending'])
            self.assertEqual([len(g['items']) for g in groups], [2, 2, 2, 2])
            self.assertEqual(self.save(self.alice, {'ebook': {'hiddenShelves': ['Because you']}}).status_code, 200)
            groups = self.post(self.alice, '/catalog', dict(kind='ebook')).json['groups']
            self.assertEqual([g['title'] for g in groups], ['Chart one', 'Chart two', 'Trending'])
            other = self.post(self.bob, '/catalog', dict(kind='ebook')).json['groups']
            self.assertEqual(len(other[2]['items']), 5)

    def test_hiding_other_languages_and_the_romaji_title(self):
        self.save(self.alice, {'ebook': dict(language='de', otherLanguages='hide'), 'manga': dict(title='romaji')})
        self.acting('alice')
        rows = [book('a', 'Story'), book('b', 'Geschichte', language='de'), book('c', 'Unknown', language='')]
        self.assertEqual([b['id'] for b in metadata_prefs.books('ebook', rows)], ['b', 'c'])
        row = dict(id='m', kind='manga', title='Attack on Titan', aliases=['進撃の巨人'], metadata={'Rōmaji': 'Shingeki no Kyojin'})
        shown = metadata_prefs.book('manga', row)
        self.assertEqual(shown['title'], 'Shingeki no Kyojin')
        self.assertIn('Attack on Titan', shown['aliases'])
        self.assertEqual(row['title'], 'Attack on Titan')

    def test_background_work_without_a_profile_gets_the_defaults(self):
        self.save(self.alice, {'ebook': dict(language='de')})
        self.acting(None)
        self.assertEqual(metadata_prefs.value('ebook', 'language'), '')

    def test_manga_provider_order_is_part_of_the_cache_key(self):
        self.save(self.alice, {'manga': dict(providers=['jikan'])})
        asked = []

        def fail(provider):
            def call(*args, **kwargs):
                asked.append(provider)
                raise app.requests.RequestException()
            return call

        with patch.object(manga, '_cache', {}), patch.object(manga, '_retry', {}), \
                patch.object(manga.requests, 'post', fail('anilist')), patch.object(manga.requests, 'get', fail('jikan')):
            manga._cache[('x', 'SEARCH_MATCH', None, ('anilist', 'jikan'))] = (time.monotonic() + 60, ['shared'])
            self.acting('bob')
            self.assertEqual(manga.lookup('x'), ['shared'])
            self.acting('alice')
            self.assertRaises(RuntimeError, manga.lookup, 'x')
        self.assertEqual(asked, ['jikan'])

    def test_empty_audio_store_list_does_not_contact_default_stores(self):
        self.assertEqual(self.save(self.alice, {'audio': {'stores': []}}).status_code, 200)
        self.assertEqual(self.post(self.alice, '/metadata-settings', {}).json['values']['audio']['stores'], [])
        with patch.object(catalog, 'get', return_value={'results': []}) as provider, \
                patch.object(catalog, '_daily', {}), patch.object(catalog.storecharts, 'cached', return_value=[]):
            response = self.post(self.alice, '/catalog', dict(kind='audio', q='ZZZ Example'))
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.json['groups'][0]['items'], [])
            provider.assert_not_called()
            self.assertEqual(self.post(self.bob, '/catalog', dict(kind='audio', q='ZZZ Example')).status_code, 200)
            self.assertTrue(provider.called, 'an unchanged profile still uses the default stores')

    def test_empty_manga_provider_list_does_not_contact_default_providers(self):
        self.assertEqual(self.save(self.alice, {'manga': {'providers': []}}).status_code, 200)
        self.assertEqual(self.post(self.alice, '/metadata-settings', {}).json['values']['manga']['providers'], [])
        with patch.object(manga.requests, 'post') as anilist, patch.object(manga.requests, 'get') as jikan, \
                patch.object(manga, '_cache', {}), patch.object(manga, '_retry', {}), patch.object(catalog, '_daily', {}):
            anilist.return_value.json.return_value = {'data': {'Page': {'media': []}}}
            jikan.return_value.json.return_value = {'data': []}
            response = self.post(self.alice, '/catalog', dict(kind='manga', q='ZZZ Example'))
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.json['groups'][0]['items'], [])
            offline = self.post(self.alice, '/catalog', dict(kind='manga', q='Naruto'))
            self.assertEqual(offline.status_code, 200)
            self.assertEqual([row['title'] for row in offline.json['groups'][0]['items']], ['Naruto'])
            anilist.assert_not_called()
            jikan.assert_not_called()
            self.assertEqual(self.post(self.bob, '/catalog', dict(kind='manga', q='ZZZ Example')).status_code, 200)
            self.assertTrue(anilist.called and jikan.called, 'an unchanged profile still uses default providers')

    def test_cover_and_detail_sources_follow_the_chosen_order(self):
        self.save(self.alice, {'ebook': dict(covers=['Google Books'], lookup=['Open Library'])})
        searched, looked = [], []

        def search(book, order=None):
            searched.append(order)
            return []

        def lookup(provider, query, author=''):
            looked.append(provider)
            return iter(())

        with patch.object(covers, 'search_book', search), patch.object(covers, '_search_results', {}), \
                patch.object(library_tools, 'lookup', lookup):
            for name in ('bob', 'alice'):
                self.acting(name)
                covers.ranked(dict(kind='ebook', title='Story', author='A'))
                library_tools.search_auto('Story', 'A', 'ebook', 'en')
        self.assertEqual(searched, [None, ('Google Books',)])
        self.assertEqual(looked, ['Audible', 'Audible DE', 'Open Library', 'Open Library'])

    def test_preferred_language_leads_releases_without_a_chosen_one(self):
        rows = [dict(id=key, title='Story ' + key + '.epub', source='Usenet', kind='ebook', size=5 << 20, lang=key)
                for key in ('en', 'de')]
        with patch.object(releases, 'usable', return_value=True), patch.object(releases, 'unique', side_effect=list):
            self.assertEqual([r['id'] for r in releases.present(rows)], ['en', 'de'])
            self.assertEqual([r['id'] for r in releases.present(rows, prefer='de')], ['de', 'en'])
        self.save(self.alice, {'ebook': dict(language='de')})
        self.acting('alice')
        self.assertEqual(metadata_prefs.release_languages('ebook', ''), ('de',))
        self.assertEqual(metadata_prefs.release_languages('ebook', 'en'), ())


if __name__ == '__main__':
    unittest.main()
