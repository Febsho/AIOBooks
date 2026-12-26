import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import app
import jellyfin
import library
import profiles
import server
import signins
import sync


class JellyfinTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.books = root / 'books'
        self.books.mkdir()
        for module, name, path in [(server, 'USERS', 'users.json'), (profiles, 'STATE', 'profiles.json'),
                                   (signins, 'store', 'signins.json'), (sync, 'store', 'progress.json'),
                                   (library, 'ROOT', 'books')]:
            self.enterContext(patch.object(module, name, root / path))
        self.enterContext(patch.dict(app.sessions, clear=True))
        server.add_user('host', 'password123')
        server.add_user('guest', 'password123')
        for name, owner in [('Host [E-Book]', None), ('Guest [E-Book]', 'guest')]:
            folder = self.books / name
            folder.mkdir()
            (folder / 'story.pdf').write_bytes(b'%PDF-example-file')
            if owner: profiles.set_owners(folder, [owner])
        self.client = app.app.test_client()

    def login(self, name):
        response = self.client.post('/Users/AuthenticateByName', json={'Username': name, 'Pw': 'password123'})
        self.assertEqual(response.status_code, 200, response.data)
        token = response.json['AccessToken']
        return {'Authorization': 'MediaBrowser Client="Test", DeviceId="d", Token="'+token+'"'}, response.json['User']['Id'], token

    def test_authentication_persistence_and_existing_api(self):
        headers, _, token = self.login('host')
        self.assertNotIn(token, signins.store.read_text())
        self.assertEqual(self.client.get('/Users/Me', headers=headers).status_code, 200)
        self.assertEqual(self.client.post('/library', json={}, headers=headers).status_code, 200)
        app.sessions.clear()
        self.assertEqual(self.client.get('/Users/Me', headers=headers).status_code, 200)
        self.assertEqual(self.client.post('/Sessions/Logout', headers=headers).status_code, 204)
        self.assertEqual(self.client.get('/Users/Me', headers=headers).status_code, 401)

    def test_visibility_and_favorites(self):
        host, host_id, _ = self.login('host')
        guest, guest_id, _ = self.login('guest')
        host_item = library._item_id(self.books / 'Host [E-Book]')
        self.assertEqual(len(self.client.get('/Items', headers=guest).json['Items']), 1)
        for path in [f'/Items/{host_item}', f'/Items/{host_item}/Images/Primary',
                     f'/Items/{host_item}/Download', f'/Items/{host_item}/PlaybackInfo']:
            self.assertEqual(self.client.get(path, headers=guest).status_code, 404, path)
        self.assertEqual(self.client.post(f'/Users/{host_id}/FavoriteItems/{host_item}', headers=guest).status_code, 404)
        self.assertEqual(self.client.post('/Sessions/Playing/Progress', json={'ItemId':host_item, 'PositionTicks':1}, headers=guest).status_code, 404)
        self.assertEqual(self.client.get(f'/Users/{host_id}/Items', headers=guest).status_code, 404)
        self.assertEqual(self.client.post(f'/Users/{host_id}/FavoriteItems/{host_item}', headers=host).status_code, 200)
        self.assertTrue(self.client.get(f'/Items/{host_item}', headers=host).json['UserData']['IsFavorite'])
        result = self.client.get(f'/Items/{host_item}/Download', headers={**host, 'Range': 'bytes=0-3'})
        self.assertEqual((result.status_code, result.data), (206, b'%PDF'))
        result.close()

    def test_cookie_origin_checks_and_password_revocation(self):
        headers, _, _ = self.login('host')
        self.assertEqual(self.client.post('/login', json={'username':'host', 'password':'password123'}).status_code, 200)
        response = self.client.post('/library', json={}, headers={**headers, 'Origin':'https://evil.example'})
        self.assertEqual(response.status_code, 403)
        response = self.client.post('/server', json={'action':'password', 'current':'password123', 'password':'different123'})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(self.client.get('/Users/Me', headers=headers).status_code, 401)

    def test_artists_genres_and_media_token_headers(self):
        folder = self.books / 'Writer - Novel'
        folder.mkdir()
        (folder / '01.mp3').write_bytes(b'audio')
        (folder / 'metadata.json').write_text(json.dumps({'genres': ['Fantasy']}))
        headers, _, token = self.login('host')
        artists = self.client.get('/Artists', headers=headers).json['Items']
        artist = next(x for x in artists if x['Name'] == 'Writer')
        genres = self.client.get('/MusicGenres', headers=headers).json['Items']
        genre = next(x for x in genres if x['Name'] == 'Fantasy')
        rows = self.client.get('/Items', headers=headers, query_string={'ArtistIds':artist['Id'], 'GenreIds':genre['Id']}).json['Items']
        self.assertEqual([x['Name'] for x in rows], ['Novel'])
        track = jellyfin.track_id({'id':library._item_id(folder)}, '01.mp3')
        for key in ('X-Emby-Token', 'X-MediaBrowser-Token'):
            response = self.client.get('/Audio/'+track+'/stream', headers={key:token})
            self.assertEqual(response.status_code, 200)
            response.close()
            self.assertEqual(self.client.get('/Items', headers={key:token}).status_code, 401)

    def test_catalog_search_does_not_start_download(self):
        headers, _, _ = self.login('host')
        book = {'id':'catalog-1', 'title':'Unowned Book', 'author':'Writer', 'kind':'audio'}
        with patch.object(jellyfin.catalog, 'search', return_value=[book]), patch.object(app, 'play_catalog') as play:
            result = self.client.get('/Items', headers=headers, query_string={'SearchTerm':'Unowned'}).json['Items']
            virtual = next(x for x in result if x.get('IsVirtualItem'))
            self.assertEqual(self.client.get('/Items/'+virtual['Id'], headers=headers).status_code, 200)
            self.assertEqual(self.client.get('/Items/'+virtual['Id']+'/Images/Primary', headers=headers).status_code, 404)
            self.assertEqual(self.client.head('/Items/'+virtual['Id']+'/Download', headers=headers).status_code, 503)
            play.assert_not_called()
            with app.app.app_context(): play.return_value = app.jsonify(ok=True, pick=True)
            self.assertEqual(self.client.get('/Items/'+virtual['Id']+'/PlaybackInfo', headers=headers).status_code, 409)
            self.assertTrue(play.call_args.kwargs['usenet_only'])

    def test_pending_and_failed_login(self):
        server.register('waiting', 'password123')
        response = self.client.post('/Users/AuthenticateByName', json={'Username':'waiting', 'Pw':'password123'})
        self.assertEqual(response.status_code, 403)
        response = self.client.post('/Users/AuthenticateByName', json={'Username':'host', 'Pw':'incorrect'})
        self.assertEqual(response.status_code, 401)

    def test_multifile_progress_and_chapters(self):
        folder = self.books / 'Author - Audio'
        folder.mkdir()
        (folder / '01.mp3').write_bytes(b'first audio')
        (folder / '02.mp3').write_bytes(b'second audio')
        headers, _, _ = self.login('host')
        def probe(path):
            return {'duration': 100, 'chapters': [{'start': 0, 'title': path.name}, {'start': 50, 'title': 'Middle'}]}
        with patch.object(jellyfin.library_tools, 'probe_file', side_effect=probe):
            album_id = library._item_id(folder)
            tracks = self.client.get('/Items', query_string={'ParentId':album_id}, headers=headers).json['Items']
            self.assertEqual(len(tracks), 2)
            self.assertEqual(len(tracks[0]['Chapters']), 2)
            response = self.client.post('/Sessions/Playing/Progress', json={'ItemId':tracks[1]['Id'], 'PositionTicks':30*10000000}, headers=headers)
            self.assertEqual(response.status_code, 204)
            record = sync.account('host')['items'][album_id]
            self.assertEqual((record['file'], record['value'], record['done']), (1, 30, .65))
            response = self.client.get('/Audio/'+tracks[1]['Id']+'/stream', headers={**headers, 'Range':'bytes=0-5'})
            self.assertEqual((response.status_code, response.data), (206, b'second'))
            response.close()

    def test_first_party_session(self):
        path = '/Users/AuthenticateByName?aio=1'
        body = dict(Username='guest', Pw='password123')
        self.assertEqual(self.client.post(path, json=body, headers={'Origin':'https://other.example'}).status_code, 403)
        response = self.client.post(path, json=body)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertIn('no-store', response.headers['Cache-Control'])
        self.assertIn('HttpOnly', response.headers['Set-Cookie'])
        self.assertEqual(response.json['User']['Name'], 'guest')
        self.assertEqual(self.client.post('/session', json={}).json['profileKey'], response.json['profileKey'])
        headers = {'Authorization':'MediaBrowser Token="'+response.json['AccessToken']+'"'}
        self.assertEqual(self.client.get('/Users/Me', headers=headers).status_code, 200)
        self.client.post('/logout', json={})
        self.assertEqual(self.client.get('/Users/Me', headers=headers).status_code, 401)
