import json
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import app
import connections
import library
import profiles
import releasefmt
import saved
import server
import stats
import sync
import trackers

PASSWORD = 'long enough'


class ProfileTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.books = root / 'books'
        self.books.mkdir()
        replaced = [(server, 'SETTINGS', 'server.json'), (server, 'USERS', 'users.json'),
                    (profiles, 'STATE', 'profiles.json'), (profiles, 'FOLDER', 'profiles'),
                    (connections, 'cfg', 'connections.json'), (sync, 'store', 'progress.json'),
                    (stats, 'store', 'stats.json'), (trackers, 'store', 'tracking.json'),
                    (releasefmt, 'PATH', 'rules.json'), (saved, 'store', 'saved.json'), (app, 'history', 'jobs.json')]
        for module, name, value in replaced:
            patcher = patch.object(module, name, root / value)
            patcher.start()
            self.addCleanup(patcher.stop)
        for patcher in (patch.object(library, 'ROOT', self.books), patch.dict(app.sessions, clear=True),
                        patch.object(app, 'jobs', {})):
            patcher.start()
            self.addCleanup(patcher.stop)
        self.addCleanup(profiles.current.set, None)
        server.add_user('host', PASSWORD)
        self.host = self.sign_in('host')
        for name, share in (('kid', True), ('guest', False)):
            self.ask(self.host, '/server', action='adduser', username=name, password=PASSWORD, share=share)
        self.kid, self.guest = self.sign_in('kid'), self.sign_in('guest')
        connections.cfg.write_text(json.dumps(dict(
            sources=[dict(id='h', name='Host index', url='https://index.example/api', key='host-key')],
            nntp=[dict(name='news.example', host='news.example', port=563, username='login',
                       password='host-secret', connections=4, priority=0)])))

    def sign_in(self, name):
        client = app.app.test_client()
        self.assertEqual(client.post('/login', json=dict(username=name, password=PASSWORD)).status_code, 200)
        return client

    def ask(self, client, path, status=200, **data):
        response = client.post(path, json=data)
        self.assertEqual(response.status_code, status, response.get_data(as_text=True))
        return response.json

    def book(self, folder, *owners):
        path = self.books / folder
        path.mkdir()
        (path / 'story.pdf').write_bytes(b'%PDF')
        if owners:
            profiles.set_owners(path, list(owners))
        return path

    def titles(self, client):
        return sorted(x['folder'] for x in self.ask(client, '/library')['items'])

    def test_each_profile_sees_only_its_own_titles(self):
        self.book('Old [E-Book]')
        mine = self.book('Kid [E-Book]', 'kid')
        self.assertEqual(self.titles(self.host), ['Old [E-Book]'])
        self.assertEqual(self.titles(self.kid), ['Kid [E-Book]'])
        self.assertEqual(self.titles(self.guest), [])
        url = self.ask(self.kid, '/library')['items'][0]['files'][0]['url']
        self.assertEqual(self.guest.get(url).status_code, 404)
        self.ask(self.guest, '/library/' + library._item_id(mine) + '/delete', 404)
        self.assertTrue(mine.is_dir())

    def test_shared_files_go_with_the_last_owner(self):
        path = self.book('Both [E-Book]', profiles.HOST, 'kid')
        item = library._item_id(path)
        self.ask(self.kid, '/library/' + item + '/delete')
        self.assertTrue(path.is_dir())
        self.assertEqual(self.titles(self.kid), [])
        self.ask(self.host, '/library/' + item + '/delete')
        self.assertFalse(path.exists())

    def test_host_connections_are_shared_only_when_allowed_and_keep_their_secrets(self):
        shown = self.ask(self.kid, '/connections')
        self.assertEqual([x['name'] for x in shown['sources']], ['Host index'])
        self.assertTrue(shown['sources'][0]['shared'] and shown['active'][0]['shared'])
        text = json.dumps(shown)
        for secret in ('host-key', 'host-secret', 'login'):
            self.assertNotIn(secret, text)
        empty = self.ask(self.guest, '/connections')
        self.assertEqual((empty['sources'], empty['active']), ([], []))
        profiles.current.set('guest')
        self.assertEqual(connections.read().get('nntp', []), [])

    def test_changes_stay_in_the_own_file(self):
        before = connections.cfg.read_text()
        with patch('connections.query', return_value=[]):
            self.ask(self.kid, '/connections', action='save', type='indexer', name='Mine',
                     url='https://mine.example', key='kid-key')
        self.ask(self.kid, '/connections', action='remove', id='h')
        self.assertEqual(connections.cfg.read_text(), before)
        profiles.current.set('kid')
        self.assertEqual([x['name'] for x in connections.read()['sources']], ['Mine', 'Host index'])
        profiles.current.set(None)
        self.assertEqual([x['name'] for x in connections.read()['sources']], ['Host index'])
        # The host's key is not handed to a profile that edits the host's entry.
        self.ask(self.kid, '/connections', 400, action='save', type='indexer', id='h', name='Copy',
                 url='https://index.example', key='')

    def test_only_the_host_manages_the_server(self):
        for data in (dict(action='adduser', username='x', password=PASSWORD), dict(action='save'),
                     dict(action='removeuser', username='guest'), dict(action='share', username='guest', share=True)):
            self.ask(self.kid, '/server', 403, **data)
        self.assertFalse(self.ask(self.kid, '/server')['host'])
        self.ask(self.kid, '/sources', 403, action='update', id='x')

    def test_jobs_belong_to_their_profile(self):
        app.jobs['a'] = dict(id='a', user='kid', active=False, title='T')
        self.assertEqual([j['id'] for j in self.ask(self.kid, '/jobs')['jobs']], ['a'])
        self.assertEqual(self.ask(self.host, '/jobs')['jobs'], [])
        self.ask(self.guest, '/job', 404, id='a', action='dismiss')

    def test_a_removed_profile_leaves_nothing_behind(self):
        path = self.book('Kid [E-Book]', 'kid')
        sync.change('kid', lambda a: a.update(items={}))
        self.ask(self.kid, '/saved', action='goal', books=12)
        self.ask(self.host, '/server', action='removeuser', username='kid')
        self.assertNotIn('kid', sync.read())
        self.assertNotIn('kid', saved.read())
        self.assertEqual(profiles.owners(path), [profiles.HOST])
        self.ask(self.kid, '/library', 401)

    def test_a_browser_switches_back_without_the_password(self):
        client = self.sign_in('host')
        self.ask(client, '/login', username='kid', password=PASSWORD)
        self.ask(client, '/switch', username='host')
        self.assertEqual(self.ask(client, '/session')['username'], 'host')
        self.ask(client, '/switch', 409, username='guest')


if __name__ == '__main__':
    unittest.main()
