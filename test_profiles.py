import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import profiles
import releasefmt
import server
import stats
import sync
import trackers


class ProfileTests(unittest.TestCase):
    def setUp(self):
        import app
        self.app = app
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        for module, name in ((profiles, 'store'), (sync, 'store'), (trackers, 'store'), (stats, 'store'),
                             (releasefmt, 'PATH'), (server, 'USERS'), (server, 'SETTINGS'), (app, 'picks_db')):
            patcher = patch.object(module, name, root / f'{module.__name__}-{name}.json')
            patcher.start()
            self.addCleanup(patcher.stop)
        for patcher in (patch.dict(app.sessions, clear=True), patch.object(app, 'failed', [])):
            patcher.start()
            self.addCleanup(patcher.stop)
        server.add_user('anna', 'long enough')
        self.client = app.app.test_client()
        self.first = self.client.post('/login', json=dict(username='anna', password='long enough'),
                                      headers={'Origin': 'http://localhost'}).json

    def post(self, path, data=None, **headers):
        return self.client.post(path, json=data or {}, headers=headers)

    def add(self, name='Ben'):
        return self.post('/profiles', dict(action='add', name=name)).json['profiles'][-1]['id']

    def test_the_first_profile_keeps_the_data_of_the_account(self):
        self.assertEqual((self.first['key'], self.first['name'], self.first['chosen']), ('anna', 'anna', True))
        self.add()
        again = self.post('/login', dict(username='anna', password='long enough')).json
        self.assertFalse(again['chosen'])

    def test_profiles_have_their_own_positions(self):
        item = 'a' * 32
        save = dict(action='save', item=item, record=dict(file=0, value=3, at=int(time.time() * 1000)))
        self.assertEqual(self.post('/progress', save).status_code, 200)
        ben = self.add()
        chosen = self.post('/profiles', dict(action='select', id=ben)).json
        self.assertNotEqual(chosen['key'], 'anna')
        self.assertEqual(self.post('/progress', dict(action='pull')).json['items'], {})
        self.post('/profiles', dict(action='select', id=''))
        self.assertIn(item, self.post('/progress', dict(action='pull')).json['items'])

    def test_a_page_of_another_profile_cannot_write(self):
        ben = self.add()
        self.post('/profiles', dict(action='select', id=ben))
        response = self.post('/progress', dict(action='status'), **{'X-Profile': 'anna'})
        self.assertEqual((response.status_code, response.json['switched']), (409, True))

    def test_removing_a_profile_drops_its_data(self):
        ben = self.add()
        key = profiles.key('anna', ben)
        self.post('/profiles', dict(action='select', id=ben))
        self.assertEqual(self.post('/profiles', dict(action='remove', id=ben)).status_code, 400)
        sync.change(key, lambda a: a.update(items={}))
        releasefmt.save(key, {})
        self.post('/profiles', dict(action='select', id=''))
        self.assertEqual(self.post('/profiles', dict(action='remove', id=ben)).status_code, 200)
        self.assertNotIn(key, sync.read())
        self.assertNotIn(key, releasefmt._all())
        self.assertEqual(self.post('/profiles', dict(action='remove', id='')).status_code, 400)

    def test_names_are_unique_and_the_number_is_limited(self):
        self.add()
        self.assertEqual(self.post('/profiles', dict(action='add', name='ben')).status_code, 400)
        for n in range(profiles.LIMIT - 2):
            self.add(f'p{n}')
        self.assertEqual(self.post('/profiles', dict(action='add', name='one more')).status_code, 400)

    def test_server_settings_know_the_account_behind_a_profile(self):
        self.post('/profiles', dict(action='select', id=self.add()))
        self.assertEqual(self.post('/server').json['me'], 'anna')
        changed = dict(action='password', current='long enough', password='another long one')
        self.assertEqual(self.post('/server', changed).status_code, 200)
        self.assertTrue(server.check('anna', 'another long one'))


if __name__ == '__main__':
    unittest.main()
