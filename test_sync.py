import json
import tempfile
import time
import unittest
from datetime import datetime
from pathlib import Path
from unittest.mock import patch

from flask import Flask, request

import library
import sync

real_call = sync.call


class Remotes:
    """In-memory stand-ins that answer like Audiobookshelf and BookOrbit."""

    def __init__(self):
        self.abs = {}
        self.orbit = {}
        self.writes = []

    def __call__(self, service, connection, method, path, json=None):
        now = int(time.time() * 1000)
        if method in ('PATCH', 'PUT', 'DELETE'):
            self.writes.append((service, method, path, json))
        if service == 'audiobookshelf':
            if path == '/api/libraries':
                return {'libraries': [{'id': 'lib', 'mediaType': 'book'}]}
            if path.startswith('/api/libraries/lib/items'):
                return {'results': [{'id': 'a1', 'path': '/local/Writer - Story [E-Book]',
                                     'media': {'ebookFormat': 'pdf', 'metadata': {'title': 'Story', 'authorName': 'Writer'}}}]}
            if path == '/api/me':
                return {'username': 'reader', 'mediaProgress': [dict(v, libraryItemId=k) for k, v in self.abs.items()]}
            row = self.abs.setdefault(path.rsplit('/', 1)[1], {})
            row.update(json)
            row['lastUpdate'] = json.get('lastUpdate', now)
            return None
        if path == '/api/v1/libraries':
            return [{'id': 1}]
        if path == '/api/v1/libraries/1/books':
            return {'items': [{'id': 7, 'title': 'Story', 'authors': ['Writer'], 'files': [{'id': 70, 'format': 'pdf'}],
                               'readingProgress': self.orbit.get('percentage')}]}
        if path == '/api/v1/books/7':
            return {'files': [{'id': 70, 'format': 'pdf', 'role': 'content', 'filename': 'story.pdf'}]}
        if path.startswith('/api/v1/reading-progress'):
            if method == 'GET':
                return {'items': [dict(self.orbit, fileId=70)] if self.orbit else []}
            write = json['writes'][0]
            self.orbit = {'percentage': write['percentage'], 'text': write.get('text', {}), 'updatedAt': write['editedAt']}
            return None
        raise AssertionError(path)


class SyncTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        folder = root/'library'/'Writer - Story [E-Book]'
        folder.mkdir(parents=True)
        (folder/'story.pdf').write_bytes(b'%PDF')
        self.remotes = Remotes()
        for patcher in (patch.object(library, 'ROOT', root/'library'), patch.object(sync, 'store', root/'progress.json'),
                        patch.object(sync, 'call', self.remotes), patch.object(sync, 'wake', lambda *a: None)):
            patcher.start()
            self.addCleanup(patcher.stop)
        self.addCleanup(self.temp.cleanup)
        sync._catalogs.clear()
        sync._session_tokens.clear()
        sync.change('reader', lambda a: a.update(connections={
            name: {'url': 'http://x', 'token': 't'} for name in sync.SERVICES}))
        app = Flask(__name__)

        @app.before_request
        def signed_in():
            request.user = {'username': 'reader'}
        sync.install(app)
        self.client = app.test_client()
        self.id = next(iter(sync.titles()))

    def post(self, **body):
        response = self.client.post('/progress', json=body)
        self.assertEqual(response.status_code, 200, response.json)
        return response.json

    def save(self, page, at):
        return self.post(action='save', item=self.id, record={'at': at, 'file': 0, 'value': page, 'count': 100, 'done': (page+1)/100})

    def test_local_position_reaches_both_services_once(self):
        self.save(9, int(time.time()*1000))
        sync.run('reader')
        self.assertEqual(self.remotes.abs['a1']['ebookProgress'], .1)
        self.assertEqual(self.remotes.abs['a1']['ebookLocation'], '10')
        self.assertEqual(self.remotes.orbit['percentage'], 10)
        self.assertEqual(self.remotes.orbit['text'], {'page': 10})
        self.remotes.writes.clear()
        sync.run('reader')
        sync.run('reader')
        self.assertEqual(self.remotes.writes, [])

    def test_newer_remote_position_wins_and_reaches_the_third(self):
        start = int(time.time()*1000) - 60_000
        self.save(9, start)
        sync.run('reader')
        later = datetime.fromtimestamp((start+30_000)/1000).astimezone().isoformat()
        self.remotes.orbit = {'percentage': 42, 'text': {'page': 42}, 'updatedAt': later}
        items = self.post(action='pull', item=self.id)['items']
        self.assertEqual(items[self.id]['value'], 41)
        self.assertEqual(items[self.id]['source'], 'bookorbit')
        self.assertEqual(self.remotes.abs['a1']['ebookLocation'], '42')

    def test_older_remote_position_is_overwritten(self):
        self.remotes.abs['a1'] = {'ebookProgress': .8, 'ebookLocation': '80', 'lastUpdate': 1000}
        self.save(9, int(time.time()*1000))
        sync.run('reader')
        self.assertEqual(self.remotes.abs['a1']['ebookLocation'], '10')

    def test_remote_position_is_adopted_without_local_one(self):
        self.remotes.abs['a1'] = {'ebookProgress': .5, 'ebookLocation': '50', 'lastUpdate': int(time.time()*1000)}
        items = self.post(action='pull')['items']
        self.assertEqual(items[self.id]['value'], 49)
        self.assertEqual(self.remotes.orbit['percentage'], 50)

    def test_stale_device_cannot_overwrite_and_reset_clears_services(self):
        now = int(time.time()*1000)
        self.save(20, now - 1000)
        self.assertEqual(self.save(2, now - 5000)['newer']['value'], 20)
        sync.run('reader')
        self.post(action='reset', item=self.id, at=now)
        sync.run('reader')
        self.assertEqual(self.remotes.abs['a1']['ebookProgress'], 0)
        self.assertEqual(self.remotes.orbit['percentage'], 0)

    def test_expired_sign_in_is_renewed(self):
        class Reply:
            def __init__(self, status, data):
                self.status_code, self.ok, self.content, self.data = status, status < 300, b'x', data

            def json(self):
                return self.data
        connection = dict(url='http://abs', token='old', refresh='r1', signed='1')
        sync.change('reader', lambda a: a.setdefault('connections', {}).__setitem__('audiobookshelf', dict(connection)))

        def request(method, url, headers, **kwargs):
            return Reply(200, {'ok': 1}) if headers['Authorization'] == 'Bearer new' else Reply(401, {})
        renewed = Reply(200, {'user': {'accessToken': 'new', 'refreshToken': 'r2'}})
        with patch.object(sync.requests, 'request', request), \
                patch.object(sync.requests, 'post', return_value=renewed), \
                patch.object(sync, 'call', real_call):
            self.assertEqual(real_call('audiobookshelf', connection, 'GET', '/api/me'), {'ok': 1})
        self.assertEqual(sync.account('reader')['connections']['audiobookshelf']['refresh'], 'r2')

    def test_connect_rejects_unusable_addresses(self):
        response = self.client.post('/progress', json={'action': 'connect', 'service': 'bookorbit', 'url': 'file:///etc', 'token': 'x'})
        self.assertEqual(response.status_code, 400)


if __name__ == '__main__':
    unittest.main()
