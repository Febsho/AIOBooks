import gzip
import json
import secrets
import tempfile
import time
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import patch

import app
import catalog
import saved


def book(key, **fields):
    return dict(dict(id=key, kind='audio', title='Story', author='Jane Writer', cover=''), **fields)


class Saved(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.store = self.folder / 'saved.json'
        self.enterContext(patch.object(saved, 'store', self.store))
        self.enterContext(patch.object(saved, '_news_cache', {}))
        self.enterContext(patch.dict(app.sessions, {}))
        self.client = self.profile('alice')
        self.other = self.profile('bob')

    def profile(self, name):
        client = app.app.test_client()
        sid = secrets.token_urlsafe(16)
        app.sessions[sid] = dict(username=name, until=time.time()+60)
        client.set_cookie('sid', sid)
        return client

    def send(self, action, **data):
        response = self.client.post('/saved', json=dict(action=action, **data))
        self.assertEqual(response.status_code, 200, response.get_data(as_text=True))
        return response.json

    def test_auth_and_profile_isolation(self):
        anonymous = app.app.test_client()
        self.assertEqual(anonymous.post('/saved', json={'action':'get'}).status_code, 401)
        self.assertEqual(self.client.post('/saved', json={'action':'get'},
                                         headers={'Origin':'https://elsewhere.test'}).status_code, 403)
        self.assertEqual(self.send('get'), saved.state())
        self.send('goal', books=42)
        self.assertEqual(self.other.post('/saved', json={'action':'get'}).json, saved.state())
        self.assertEqual(self.profile('alice').post('/saved', json={'action':'get'}).json['yearGoal'], 42)

    def test_wishlist_and_hidden(self):
        first = book('one', description='x'*7000, custom={'nested':[1, 'kept']})
        added = self.send('wish', book=first)['wishlist'][0]
        self.assertEqual(added['custom'], first['custom'])
        self.assertEqual(len(added['description']), 6000)
        self.assertIsInstance(added['added'], int)
        self.send('wish', book=book('two'))
        rows = self.send('wish', book=first)['wishlist']
        self.assertEqual([row['id'] for row in rows], ['two', 'one'])
        self.assertEqual(rows[1], added)
        self.assertEqual(self.send('unwish', id='one')['wishlist'][0]['id'], 'two')
        self.assertEqual(self.send('hide', book=first)['hidden'],
                         [{'id':'one', 'title':'Story', 'author':'Jane Writer'}])
        self.assertEqual(self.send('unhide', id='one')['hidden'], [])

    def test_follow_and_finish_are_idempotent(self):
        authors = self.send('follow', author='  Straße Writer ')['authors']
        self.assertGreater(authors[0]['since'], 0)
        self.assertEqual(self.send('follow', author='STRASSE WRITER')['authors'], authors)
        self.assertEqual(self.send('unfollow', author='strasse writer')['authors'], [])
        finished = self.send('finish', key=' The  Book | Straße Writer ', title='The Book',
                             author='Straße Writer', kind='ebook', at=42)['finished']
        self.assertEqual(finished[0]['key'], 'the book|strasse writer')
        self.assertEqual(self.send('finish', key='THE BOOK|STRASSE WRITER', title='The Book',
                                   author='Straße Writer', kind='ebook', at=99)['finished'], finished)
        self.assertEqual(self.send('unfinish', key='THE BOOK | STRASSE WRITER')['finished'], [])

    def test_limits_and_invalid_input(self):
        state = saved.state()
        for i in range(1001):
            item = book(str(i))
            saved.change(state, 'hide', {'book':item})
            if i <= 500:
                saved.change(state, 'wish', {'book':item})
            if i <= 100:
                saved.change(state, 'follow', {'author':str(i)})
        for name, count in (('hidden', 1000), ('wishlist', 500), ('authors', 100)):
            self.assertEqual(len(state[name]), count)
        self.assertEqual(state['wishlist'][0]['id'], '500')
        for action, data in (
            ('goal', {'books':True}), ('goal', {'books':1001}), ('wish', {'book':[]}),
            ('finish', {'key':'bad'}), ('unknown', {}),
        ):
            self.assertEqual(self.client.post('/saved', json=dict(action=action, **data)).status_code, 400)
        large = book('large', extra=['x'*6000]*6)
        self.assertEqual(self.client.post('/saved', json=dict(action='wish', book=large)).status_code, 413)
        self.assertFalse(self.store.exists())

    def test_concurrent_updates(self):
        def add(i):
            client = self.profile('alice')
            return client.post('/saved', json=dict(action='wish', book=book(str(i)))).status_code

        with ThreadPoolExecutor(4) as pool:
            self.assertEqual(list(pool.map(add, range(16))), [200]*16)
        self.assertEqual(len(json.loads(self.store.read_text())['alice']['wishlist']), 16)
        self.assertEqual(list(self.folder.iterdir()), [self.store])

    def test_news_dates_authors_cache_and_isolation(self):
        today = datetime.now(timezone.utc).date()
        def release(key, days, **fields):
            return book(key, metadata={'Published':(today + timedelta(days=days)).isoformat()}, **fields)
        rows = [release(str(i), -i, title=f'Story {i}') for i in range(41)]
        rows += [release('future', 20, title='Future (Unabridged)'), release('old', -181), release('wrong', 40, author='Jane Writer Jr.')]
        rows += [release('joint', 19, title='Joint', author='Jane Writer, Co Author', authorNames=['Jane Writer', 'Co Author'])]
        def search(author, kind, lang):
            if author == 'Unavailable' or kind == 'comic':
                raise RuntimeError('provider unavailable')
            return rows if kind == 'audio' else []
        self.send('follow', author='Jane Writer')
        self.send('follow', author='Unavailable')
        with patch.object(catalog, 'search', side_effect=search) as lookup:
            result = self.send('news')['books']
            self.assertEqual(len(result), 40)
            self.assertEqual([row['id'] for row in result[:2]], ['future', 'joint'])
            self.assertNotIn('wrong', {row['id'] for row in result})
            self.assertEqual(result[0]['short'], 'Future')
            self.assertEqual(self.client.post('/detail', json={'id':'future'}).status_code, 200)
            self.assertEqual(self.other.post('/saved', json={'action':'news'}).json, {'books':[]})
            self.send('unfollow', author='Unavailable')
            calls = lookup.call_count
            self.assertEqual(self.send('news')['books'], result)
            self.assertEqual(lookup.call_count, calls)
            with saved._news_lock:
                saved._news_cache['jane writer'] = (time.monotonic() - 1, [])
            self.assertEqual(self.send('news')['books'], result)
            self.assertEqual(lookup.call_count, calls + 4)

    def test_catalog_enrichment_leaves_cached_book_alone(self):
        cached = book('one', title='Story: A Novel (Unabridged)',
                      market='gb', subjects=['Science fiction', 'Mystery', 'Horror', 'History'])
        with patch.object(catalog, 'search', return_value=[cached]):
            result = self.client.post('/catalog', json={'q':'Story'}).json['groups'][0]['items'][0]
        self.assertEqual(result['title'], cached['title'])
        self.assertEqual(result['short'], 'Story')
        self.assertEqual(result['lang'], 'en')
        self.assertEqual(result['genres'], ['Science Fiction', 'Mystery', 'Horror'])
        self.assertNotIn('short', cached)
        self.assertNotIn('catalogLang', cached)
        for title, short, lang in (
            ('Titel [German Edition]', 'Titel', 'de'),
            ('Titel (German Edition)', 'Titel', 'de'),
            ('Titel Ungekürzt', 'Titel', 'de'),
            ('Titre (French Edition)', 'Titre', 'fr'),
            ('(Unabridged)', '(Unabridged)', ''),
        ):
            row = catalog.present(book('a', title=title))
            self.assertEqual((row['short'], row['lang']), (short, lang))

    def test_reopening_saved_title_after_sign_in(self):
        item = book('saved', cover='https://unverified.example/cover', custom='kept')
        self.send('wish', book=item)
        self.send('wish', book=book('invalid-cover', cover='https://covers.openlibrary.org:invalid/x'))
        fresh = self.profile('alice')
        self.assertEqual(fresh.post('/saved', json={'action':'get'}).json['wishlist'][1]['custom'], 'kept')
        detail = fresh.post('/detail', json={'id':'saved'})
        self.assertEqual(detail.status_code, 200)
        self.assertEqual(detail.json['book']['title'], item['title'])
        self.assertEqual(detail.json['book']['cover'], '')
        self.assertEqual(self.other.post('/detail', json={'id':'saved'}).status_code, 404)

    def test_noop_updates_and_storage_failure(self):
        self.send('wish', book=book('one'))
        with patch.object(saved, 'write', side_effect=PermissionError) as write:
            self.send('wish', book=book('one'))
            self.send('unwish', id='missing')
            self.send('goal', books=0)
            write.assert_not_called()
            with patch.object(app.app.logger, 'exception'):
                response = self.client.post('/saved', json={'action':'goal', 'books':5})
            self.assertEqual(response.status_code, 503)
            self.assertIn('error', response.json)
        self.assertEqual(self.send('get')['yearGoal'], 0)

    def test_invalid_request_fields_return_json_errors(self):
        for route, data in (
            ('/catalog', {'q':4}), ('/detail', {'id':[]}), ('/search', {'q':{}}),
            ('/job', {'id':[]}), ('/chapterlist', {'id':[]}), ('/chapters', {'id':[]}),
            ('/download', {'id':[]}), ('/progress', {'service':[]}),
            ('/tracking', {'service':{}}), ('/sources', {'action':'unknown'}),
        ):
            with self.subTest(route=route):
                response = self.client.post(route, json=data)
                self.assertEqual(response.status_code, 400)
                self.assertIn('error', response.json)

    def test_catalog_compression_and_shared_presentation(self):
        cached = book('same', description='A' * 4500)
        shelves = [('First', [cached]), ('Second', [cached])]
        with patch.object(catalog, 'shelves', return_value=shelves), \
             patch.object(catalog, 'present', wraps=catalog.present) as present:
            plain = self.client.post('/catalog', json={}, headers={'Accept-Encoding':'gzip;q=0'})
            self.assertEqual(present.call_count, 1)
            zipped = self.client.post('/catalog', json={}, headers={'Accept-Encoding':'gzip'})
        self.assertIn('Accept-Encoding', plain.vary)
        self.assertNotIn('Content-Encoding', plain.headers)
        self.assertEqual(zipped.headers['Content-Encoding'], 'gzip')
        self.assertEqual(gzip.decompress(zipped.data), plain.data)

    def test_catalog_coalesces_concurrent_provider_calls(self):
        entered = threading.Event()
        finish = threading.Event()

        def fetch(url, params):
            entered.set()
            self.assertTrue(finish.wait(5))
            return {'doc': 1}

        with patch.object(catalog, '_cache', {}), patch.object(catalog, '_fetch', side_effect=fetch) as load:
            with ThreadPoolExecutor(2) as pool:
                first = pool.submit(catalog.get, 'https://example.test')
                self.assertTrue(entered.wait(5))
                second = pool.submit(catalog.get, 'https://example.test')
                finish.set()
                self.assertIs(first.result(timeout=5), second.result(timeout=5))
            load.assert_called_once()

    def test_public_pwa_assets(self):
        anonymous = app.app.test_client()
        with patch.object(app.app, '_static_folder', str(self.folder)):
            for name in app._PWA_FILES:
                (self.folder / name).write_bytes(b'test asset')
                response = anonymous.get('/'+name)
                self.assertEqual(response.data, b'test asset')
                response.close()
                with anonymous.head('/'+name) as response:
                    self.assertEqual(response.status_code, 200)
