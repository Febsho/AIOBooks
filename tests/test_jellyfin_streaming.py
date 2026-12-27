"""Streamed and not yet added titles through the Jellyfin and OPDS facades."""
import base64
import json
import os
import unittest
from unittest.mock import patch

import app
import jellyfin
import library
import opdsserver
import streaming
from tests import test_jellyfin, test_streaming


class StreamedTitles(unittest.TestCase):
    login = test_jellyfin.JellyfinTests.login
    close_pools = test_streaming.StreamingTests.close_pools

    def setUp(self):
        test_streaming.StreamingTests.setUp(self)
        test_jellyfin.JellyfinTests.setUp(self)

    def add(self, folder, files):
        found = streaming.prepare(self.usenet.post(files), {'.mp3', '.epub'}, self.update)
        directory = self.books / folder
        directory.mkdir()
        (directory / streaming.MANIFEST).write_text(json.dumps(found))
        streaming._cache.clear()
        streaming._cached = 0
        self.usenet.fetched.clear()
        return library._item_id(directory)

    def test_listing_does_not_read_from_usenet(self):
        files = [(f'{n}.mp3', os.urandom(5000)) for n in (1, 2, 10)]
        album = self.add('Writer - Long', files)
        headers, uid, _ = self.login('host')
        with patch.object(jellyfin.library_tools, 'probe_file') as probe:
            rows = self.client.get('/Items', headers=headers, query_string={'parentId': album, 'sortBy': 'IndexNumber'}).json
            self.assertEqual([r['Name'] for r in rows['Items']], ['1', '2', '10'])
            self.assertEqual(self.client.get(f'/Users/{uid}/Items/Latest', headers=headers).status_code, 200)
            self.client.get('/Items', headers=headers, query_string={'Recursive': 'true'})
            progress = self.client.post('/Sessions/Playing/Progress', headers=headers,
                                        json={'ItemId': rows['Items'][1]['Id'], 'PositionTicks': 30000000})
            self.assertEqual(progress.status_code, 204)
            self.assertEqual(self.client.get('/UserItems/Resume', headers=headers).status_code, 200)
            probe.assert_not_called()
        self.assertEqual(self.usenet.fetched, [])
        track = self.client.get('/Items/' + rows['Items'][1]['Id'], headers=headers,).json
        self.assertEqual(track['UserData']['PlaybackPositionTicks'], 30000000)
        source = track['MediaSources'][0]
        self.assertEqual((source['Size'], source['Type'], source['IgnoreDts']), (5000, 'Default', False))
        for suffix in ('/File', '/Download'):
            response = self.client.get('/Items/' + track['Id'] + suffix, headers={**headers, 'Range': 'bytes=10-19'})
            self.assertEqual((response.status_code, response.data), (206, files[1][1][10:20]))
        self.assertEqual(self.client.get('/Audio/' + track['Id'] + '/universal', headers=headers).data, files[1][1])
        # Finamp streams with the token in the address only; nothing else accepts it there.
        token = headers['Authorization'].split('Token="')[1].split('"')[0]
        fresh = self.client.application.test_client()
        response = fresh.get('/Items/' + track['Id'] + '/File', query_string={'ApiKey': token})
        self.assertEqual((response.status_code, response.data), (200, files[1][1]))
        self.assertEqual(fresh.get('/Items', query_string={'ApiKey': token}).status_code, 401)

    def test_a_catalog_title_can_be_browsed_and_played(self):
        headers, uid, _ = self.login('host')
        book = {'id': 'catalog-1', 'title': 'Wanted', 'author': 'Writer', 'kind': 'audio'}
        data = os.urandom(6000)
        with patch.object(jellyfin.catalog, 'search', return_value=[book]):
            found = self.client.get('/Items', headers=headers, query_string={
                'searchTerm': 'Wanted', 'includeItemTypes': 'MusicAlbum'}).json['Items']
        album = found[0]
        self.assertTrue(album['IsFolder'])
        track, = self.client.get('/Items', headers=headers, query_string={'ParentId': album['Id']}).json['Items']
        self.assertEqual((track['Type'], track['AlbumId']), ('Audio', album['Id']))
        self.assertEqual(self.client.post('/Sessions/Playing', headers=headers,
                                          json={'ItemId': track['Id']}).status_code, 204)
        self.assertEqual(self.client.post(f'/Users/{uid}/FavoriteItems/{album["Id"]}', headers=headers).status_code, 200)

        def play(request_data, **options):
            self.add('Writer - Wanted', [('01.mp3', data)])
            return app.jsonify(ok=True, jobId='1')

        def owned(kind, wanted):
            folder = self.books / 'Writer - Wanted'
            return {'id': library._item_id(folder)} if folder.is_dir() else None

        with patch.object(app, 'play_catalog', side_effect=play), patch.object(app, 'owned_item', owned):
            response = self.client.get('/Items/' + track['Id'] + '/File', headers=headers)
            self.assertEqual((response.status_code, response.data), (200, data))
            real = self.client.get('/Items', headers=headers, query_string={'ParentId': album['Id']}).json['Items']
            self.assertEqual([r['Name'] for r in real], ['01'])

    def test_answers_a_strict_client_can_read(self):
        response = self.client.post('/Users/AuthenticateByName', json={'Username': 'host', 'Pw': 'password123'})
        data = response.json
        self.assertIs(data['User']['Policy']['IsAdministrator'], True)
        self.assertEqual(data['User']['Policy']['SyncPlayAccess'], 'None')
        self.assertIn('SubtitleMode', data['User']['Configuration'])
        self.assertIn('LastActivityDate', data['SessionInfo'])
        headers, uid, token = self.login('host')
        self.assertIn('EnableMediaPlayback', self.client.get('/Users/Me', headers=headers).json['Policy'])
        self.assertEqual(self.client.get('/UserViews', headers=headers).json['Items'][0]['CollectionType'], 'books')
        finamp = {'Authorization': headers['Authorization'].replace('"Test"', '"Finamp"')}
        self.assertEqual(self.client.get(f'/Users/{uid}/Views', headers=finamp).json['Items'][0]['CollectionType'], 'music')
        self.assertEqual(self.client.post('/Sessions/Capabilities/Full', headers=headers, json={}).status_code, 204)
        self.assertIs(self.client.get('/QuickConnect/Enabled').json, False)

    def test_a_streamed_book_downloads_over_opds(self):
        data = b'PK' + os.urandom(9000)
        item = self.add('Writer - Book [E-Book]', [('book.epub', data)])
        auth = {'Authorization': 'Basic ' + base64.b64encode(b'host:password123').decode()}
        opdsserver._known.clear()
        response = self.client.get(f'/opds/file/{item}/0', headers=auth)
        self.assertEqual((response.status_code, response.data), (200, data))
        self.assertIn('book.epub', response.headers['Content-Disposition'])


if __name__ == '__main__':
    unittest.main()
