import base64
import json
import re
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import app
import library
import opdsserver
import portal
import profiles
import server
import signins
import sync

PASSWORD = 'password123'


class PortalTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.books = root / 'books'
        self.books.mkdir()
        for module, name, path in [(server, 'USERS', 'users.json'), (server, 'SETTINGS', 'server.json'),
                                   (profiles, 'STATE', 'profiles.json'), (profiles, 'FOLDER', 'profiles'),
                                   (signins, 'store', 'signins.json'), (sync, 'store', 'progress.json'),
                                   (portal, 'store', 'portal.json'), (library, 'ROOT', 'books'),
                                   (app, 'history', 'jobs.json')]:
            self.enterContext(patch.object(module, name, root / path))
        self.enterContext(patch.dict(app.sessions, clear=True))
        self.enterContext(patch.object(app.auth_limits, 'windows', {}))
        self.enterContext(patch.dict(opdsserver._known, clear=True))
        self.addCleanup(profiles.current.set, None)
        for name in ('host', 'guest', 'kid'):
            server.add_user(name, PASSWORD)
        folder = self.books / 'Story [E-Book]'
        folder.mkdir()
        (folder / 'story.pdf').write_bytes(b'%PDF-example-file')
        profiles.set_owners(folder, ['', 'guest'])
        self.item = library._item_id(folder)
        self.host, self.guest = self.sign_in('host'), self.sign_in('guest')

    def sign_in(self, name):
        client = app.app.test_client()
        self.assertEqual(client.post('/login', json=dict(username=name, password=PASSWORD)).status_code, 200)
        return client

    def overview(self, client, **body):
        response = client.post('/portal', json=body)
        self.assertEqual(response.status_code, 200, response.data)
        return response.json

    def password(self, name='guest'):
        return next(p['appPassword'] for p in self.overview(self.host)['profiles'] if p['name'] == name)

    def jellyfin(self, name, password, query=''):
        return app.app.test_client().post('/Users/AuthenticateByName' + query, json={'Username': name, 'Pw': password})

    def token(self, name, password):
        response = self.jellyfin(name, password)
        self.assertEqual(response.status_code, 200, response.data)
        token = response.json['AccessToken']
        return token, {'Authorization': 'MediaBrowser Token="' + token + '"'}, response.json['User']

    def opds(self, name, password, path='/opds'):
        value = base64.b64encode(f'{name}:{password}'.encode()).decode()
        response = app.app.test_client().get(path, headers={'Authorization': 'Basic ' + value})
        status = response.status_code
        response.close()
        return status

    def test_overview_shows_only_what_each_profile_may_see(self):
        own = self.overview(self.guest)
        self.assertFalse(own['owner'])
        self.assertEqual([p['name'] for p in own['profiles']], ['guest'])
        everything = self.overview(self.host)
        self.assertTrue(everything['owner'])
        rows = {p['name']: p for p in everything['profiles']}
        self.assertEqual(list(rows), ['host', 'guest', 'kid'])
        self.assertEqual((rows['host']['host'], rows['host']['me'], rows['host']['signedIn']), (True, True, True))
        self.assertEqual((rows['guest']['host'], rows['guest']['signedIn']), (False, False))
        self.assertRegex(rows['kid']['appPassword'], r'^[a-z2-9]{5}(-[a-z2-9]{5}){3}$')
        self.assertEqual(rows['guest']['appPassword'], own['profiles'][0]['appPassword'])
        self.assertEqual(portal.store.stat().st_mode & 0o777, 0o600)
        self.assertEqual(everything['links'], dict(web='http://localhost/app', jellyfin='http://localhost',
                                                   opds='http://localhost/opds'))
        secure = self.host.post('/portal', json={}, headers={'Origin': 'https://localhost'}).json
        self.assertEqual(secure['links']['web'], 'https://localhost/app')

    def test_a_manager_is_not_the_owner(self):
        profiles.set_manager('guest', True)
        self.assertEqual([p['name'] for p in self.overview(self.guest)['profiles']], ['guest'])
        self.assertEqual(self.guest.post('/portal', json=dict(action='rotate', name='host')).status_code, 403)

    def test_route_protection_and_rotation_rights(self):
        self.assertEqual(app.app.test_client().post('/portal', json={}).status_code, 401)
        self.assertEqual(self.host.post('/portal', json={}, headers={'Origin': 'https://evil.example'}).status_code, 403)
        self.assertEqual(self.host.post('/portal', data='x').status_code, 403)
        self.assertEqual(self.host.post('/portal', json=dict(action='nope')).status_code, 400)
        for name in ('host', 'kid', 'nobody', None):
            self.assertEqual(self.guest.post('/portal', json=dict(action='rotate', name=name)).status_code, 403)
        self.assertEqual(self.host.post('/portal', json=dict(action='rotate', name='nobody')).status_code, 400)
        old = self.password()
        new = self.overview(self.guest, action='rotate', name='guest')['profiles'][0]['appPassword']
        self.assertNotEqual(old, new)
        for secret in (PASSWORD, new):
            _, headers, _ = self.token('host' if secret == PASSWORD else 'guest', secret)
            self.assertEqual(app.app.test_client().post('/portal', json={}, headers=headers).status_code,
                             403 if secret == PASSWORD else 401)

    def test_app_password_session_only_reaches_jellyfin_routes(self):
        token, headers, user = self.token('host', self.password('host'))
        self.assertFalse(user['Policy']['IsAdministrator'])
        client = app.app.test_client()
        self.assertFalse(client.get('/Users/Me', headers=headers).json['Policy']['IsAdministrator'])
        self.assertEqual(len(client.get('/Items', headers=headers).json['Items']), 1)
        response = client.get(f'/Items/{self.item}/Download', headers=headers)
        self.assertEqual(response.status_code, 200)
        response.close()
        cookie = app.app.test_client()
        cookie.set_cookie('sid', token)
        other = app.app.test_client()
        other.set_cookie('sids', token)
        for rule in app.app.url_map.iter_rules():
            if rule.endpoint.startswith(('jellyfin.', 'opds_')) or rule.endpoint in ('static', 'login', 'setup', 'register'):
                continue
            path = re.sub(r'<int:[^>]+>', '0', rule.rule)
            path = re.sub(r'<[^>]+>', self.item, path)
            if 'POST' in rule.methods:
                for sent in (client.post(path, json={}, headers=headers), cookie.post(path, json={}),
                             cookie.post(path, json={}, headers=headers)):
                    self.assertEqual(sent.status_code, 401, path)
            elif rule.endpoint not in ('home', 'web_app', 'pwa_asset', 'stream_probe'):
                for sent in (client.get(path, headers=headers), cookie.get(path)):
                    self.assertIn(sent.status_code, (401, 403, 404), path)
        self.assertEqual(client.get(f'/media/{self.item}/0', headers=headers).status_code, 401)
        self.assertEqual(cookie.get(f'/media/{self.item}/0').status_code, 401)
        # A cookie holding this token must not become a browser session of any kind.
        self.assertEqual(other.post('/switch', json=dict(username='host')).status_code, 401)
        self.assertEqual(client.post('/Sessions/Logout', headers=headers).status_code, 204)
        self.assertEqual(client.get('/Users/Me', headers=headers).status_code, 401)

    def test_app_password_is_no_account_password(self):
        secret = self.password('host')
        client = app.app.test_client()
        self.assertEqual(client.post('/login', json=dict(username='host', password=secret)).status_code, 401)
        self.assertEqual(self.jellyfin('host', secret, '?aio=1').status_code, 401)
        self.assertEqual(self.jellyfin('guest', secret).status_code, 401)
        self.assertEqual(self.host.post('/server', json=dict(action='password', current=secret,
                                                             password='another-password')).status_code, 400)

    def test_account_password_keeps_full_access(self):
        _, headers, user = self.token('host', PASSWORD)
        self.assertTrue(user['Policy']['IsAdministrator'])
        self.assertEqual(app.app.test_client().post('/library', json={}, headers=headers).status_code, 200)
        self.assertEqual(self.opds('host', PASSWORD), 200)

    def test_app_session_survives_a_restart_as_restricted(self):
        token, headers, _ = self.token('guest', self.password())
        self.assertNotIn(token, signins.store.read_text())
        app.sessions.clear()
        client = app.app.test_client()
        self.assertEqual(client.get('/Users/Me', headers=headers).status_code, 200)
        self.assertEqual(client.post('/library', json={}, headers=headers).status_code, 401)
        self.assertTrue(json.loads(signins.store.read_text())[signins.digest(token)]['app'])

    def test_rotation_ends_app_sessions_and_opds(self):
        old = self.password()
        _, app_headers, _ = self.token('guest', old)
        _, full_headers, _ = self.token('guest', PASSWORD)
        self.assertEqual(self.opds('guest', old), 200)
        self.assertEqual(self.opds('GUEST', old, f'/opds/file/{self.item}/0'), 200)
        self.overview(self.host, action='rotate', name='guest')
        client = app.app.test_client()
        self.assertEqual(client.get('/Users/Me', headers=app_headers).status_code, 401)
        self.assertEqual(client.get('/Users/Me', headers=full_headers).status_code, 200)
        self.assertEqual(self.opds('guest', old), 401)
        self.assertEqual(self.jellyfin('guest', old).status_code, 401)
        self.assertEqual(self.opds('guest', self.password()), 200)
        self.assertEqual(self.guest.post('/session', json={}).status_code, 200)

    def test_password_change_and_removal_end_app_sessions(self):
        secret = self.password()
        _, headers, _ = self.token('guest', secret)
        self.assertEqual(self.guest.post('/server', json=dict(action='password', current=PASSWORD,
                                                              password='another-password')).status_code, 200)
        client = app.app.test_client()
        self.assertEqual(client.get('/Users/Me', headers=headers).status_code, 401)
        _, headers, _ = self.token('guest', secret)
        self.assertEqual(self.host.post('/server', json=dict(action='removeuser', username='guest')).status_code, 200)
        self.assertEqual(client.get('/Users/Me', headers=headers).status_code, 401)
        self.assertEqual(self.opds('guest', secret), 401)
        self.assertNotIn(secret, portal.store.read_text())

    def test_pages_and_old_shortcuts(self):
        client = app.app.test_client()
        for path, file in (('/', 'portal.html'), ('/app', 'index.html')):
            response = client.get(path)
            self.assertEqual((response.status_code, response.headers['Cache-Control']), (200, 'no-store'))
            self.assertEqual(response.data, (Path(app.__file__).parent / file).read_bytes())
            response.close()
        response = client.get('/?action=continue')
        self.assertEqual((response.status_code, response.headers['Location']), (302, '/app?action=continue'))


if __name__ == '__main__':
    unittest.main()
