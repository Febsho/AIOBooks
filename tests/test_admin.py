import json
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import admin
import app
import connections
import library
import profiles
import searching
import server
import signins
import stats
import telemetry

PASSWORD = 'long enough'


class TelemetryTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.store = Path(folder.name) / 'telemetry.sqlite3'
        patcher = patch.object(telemetry, 'store', self.store)
        patcher.start()
        self.addCleanup(patcher.stop)
        telemetry._ready = False
        telemetry._live.clear()

    def test_records_and_never_keeps_search_terms_or_urls(self):
        telemetry.record('query', source='Usenet · Index', outcome='ok', results=3,
                         detail='https://index.example/api?q=secret-title&apikey=abcd')
        rows = telemetry.export()
        self.assertEqual(len(rows), 1)
        dumped = json.dumps(rows)
        self.assertNotIn('secret-title', dumped)
        self.assertNotIn('https://', dumped)
        self.assertNotIn('abcd', dumped)
        self.assertEqual(rows[0]['source'], 'Usenet · Index')
        self.assertEqual(rows[0]['results'], 3)

    def test_a_broken_database_does_not_raise(self):
        with patch.object(telemetry, '_connect', side_effect=OSError('disk')):
            telemetry.record('query', source='Broken')
            self.assertEqual(telemetry.rows('SELECT 1'), [])
            self.assertFalse(telemetry.clear())

    def test_query_records_failures_and_reraises(self):
        def boom():
            raise RuntimeError('nope')
        with self.assertRaises(RuntimeError):
            telemetry.query('Broken', boom)
        self.assertEqual(telemetry.export()[0]['outcome'], 'error')

    def test_collect_records_a_real_lookup_once(self):
        searching.forget()
        calls = []
        def work():
            calls.append(1)
            return [{'title': 'Dune'}]
        jobs = [('LibriVox', ('librivox', 'term'), work)]
        searching.collect(jobs, 1)
        searching.collect(jobs, 1)
        events = [row for row in telemetry.export() if row['event'] == 'query']
        self.assertEqual(len(calls), 1)
        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]['results'], 1)
        self.assertNotIn('term', json.dumps(events))

    def test_forget_removes_a_profile(self):
        telemetry.record('signin', profile='kid', outcome='ok')
        telemetry.record('signin', profile='host', outcome='ok')
        telemetry.forget('kid')
        left = {row['profile'] for row in telemetry.export()}
        self.assertEqual(left, {'host'})

    def test_old_events_are_dropped(self):
        telemetry.record('signin', profile='host', outcome='ok')
        db = telemetry._connect()
        db.execute('UPDATE events SET ts=?', (int(time.time()) - (telemetry.KEEP_DAYS + 2) * 86400,))
        db.commit()
        db.close()
        telemetry._writes = 49
        telemetry.record('signin', profile='host', outcome='ok')
        self.assertEqual(len(telemetry.export()), 1)


class AdminPermissionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.books = root / 'books'
        self.books.mkdir()
        replaced = [(server, 'SETTINGS', 'server.json'), (server, 'USERS', 'users.json'),
                    (profiles, 'STATE', 'profiles.json'), (profiles, 'FOLDER', 'profiles'),
                    (connections, 'cfg', 'connections.json'), (signins, 'store', 'signins.json'),
                    (stats, 'store', 'stats.json'), (telemetry, 'store', 'telemetry.sqlite3'),
                    (app, 'history', 'jobs.json')]
        for module, name, value in replaced:
            patcher = patch.object(module, name, root / value)
            patcher.start()
            self.addCleanup(patcher.stop)
        for patcher in (patch.object(library, 'ROOT', self.books), patch.dict(app.sessions, clear=True),
                        patch.object(app, 'jobs', {}), patch.object(app, 'auth_limits', app.AuthLimits())):
            patcher.start()
            self.addCleanup(patcher.stop)
        telemetry._ready = False
        telemetry._live.clear()
        import streaming
        streaming._servers.clear()
        self.addCleanup(profiles.current.set, None)
        server.add_user('host', PASSWORD)
        self.host = self.sign_in('host')
        self.ask(self.host, '/server', action='adduser', username='kid', password=PASSWORD, share=True)
        self.kid = self.sign_in('kid')

    def sign_in(self, name):
        client = app.app.test_client()
        self.assertEqual(client.post('/login', json=dict(username=name, password=PASSWORD)).status_code, 200)
        return client

    def ask(self, client, path, status=200, **data):
        response = client.post(path, json=data)
        self.assertEqual(response.status_code, status, response.get_data(as_text=True))
        return response.json

    def test_host_can_open_every_admin_endpoint(self):
        for path in ('/admin/overview', '/admin/users', '/admin/analytics', '/admin/sources', '/admin/errors'):
            data = self.ask(self.host, path)
            self.assertIsInstance(data, dict)
        exported = self.ask(self.host, '/admin/export')
        self.assertIn('events', exported)
        self.assertTrue(any(row['event'] == 'signin' for row in exported['events']))
        self.assertEqual(self.ask(self.host, '/admin/clear')['ok'], True)

    def test_other_profiles_cannot_open_admin(self):
        for path in ('/admin/overview', '/admin/users', '/admin/analytics', '/admin/sources',
                     '/admin/errors', '/admin/clear', '/admin/export'):
            response = self.kid.post(path, json={})
            self.assertEqual(response.status_code, 403, path)
            self.assertIn('host', response.json['error'].lower())

    def test_signed_out_admin_requests_are_rejected(self):
        guest = app.app.test_client()
        response = guest.post('/admin/overview', json={})
        self.assertEqual(response.status_code, 401)

    def test_overview_counts_library_and_users(self):
        folder = self.books / 'Dune [E-Book]'
        folder.mkdir()
        (folder / 'dune.pdf').write_bytes(b'%PDF')
        data = self.ask(self.host, '/admin/overview')
        self.assertGreaterEqual(data['library']['ebook'], 1)
        self.assertGreaterEqual(data['users'], 2)
        names = {row['name'] for row in self.ask(self.host, '/admin/users')['users']}
        self.assertEqual(names, {'host', 'kid'})

    def test_deleting_a_profile_removes_its_events(self):
        telemetry.record('stream', profile='kid', title='Kid book', outcome='ok')
        self.ask(self.host, '/server', action='removeuser', username='kid')
        left = [row for row in telemetry.export() if row.get('profile') == 'kid']
        self.assertEqual(left, [])

    def test_engine_controls_and_stream_accounting(self):
        import streaming
        from flask import Response
        self.addCleanup(streaming.tune, streaming.CACHE_LIMIT >> 20, streaming.READ_AHEAD)
        self.ask(self.kid, '/admin/engine', 403, cacheMB=32, ahead=0)
        self.ask(self.host, '/admin/engine', 400, cacheMB=999, ahead=0)
        data = self.ask(self.host, '/admin/engine', cacheMB=32, ahead=2, userAgent='IndexerBot/2')
        self.assertEqual(data['engine']['limit'], 32 << 20)
        self.assertEqual(data['userAgent'], 'IndexerBot/2')
        self.assertIn('streamedBytes', data['engine'])
        self.assertIn('downloadedBytes', data['engine'])
        self.assertIn('available', data['torrent'])
        self.assertIsInstance(data['engine'].get('servers'), list)
        self.assertEqual(server._load(server.SETTINGS.with_name('stream-engine.json'))['ahead'], 2)
        with patch.object(telemetry, '_profile', return_value='kid'):
            response = telemetry.transfer(Response(iter([b'ab', b'c'])), 'id', 'Dune', 'Usenet')
            self.assertEqual(next(response.response), b'ab')
            row = self.ask(self.host, '/admin/overview')['streams'][0]
            self.assertEqual((row['active'],row['sent'],row['name']), (1,2,'kid'))
            response.close()
            self.assertEqual(telemetry.streams()[0]['active'], 0)

    def test_overview_lists_configured_download_servers_without_secrets(self):
        connections.cfg.write_text(json.dumps({'nntp': [
            dict(name='Easynews', host='news.easynews.com', port=563, username='easy-user',
                 password='easy-secret', connections=8, priority=0),
            dict(name='Eweka', host='news.eweka.nl', port=563, username='eweka-user',
                 password='eweka-secret', connections=20, priority=1)
        ]}))
        data = self.ask(self.host, '/admin/overview')
        servers = data['engine']['servers']
        self.assertEqual([row['name'] for row in servers], ['Easynews', 'Eweka'])
        self.assertEqual(servers[0]['host'], 'news.easynews.com')
        self.assertEqual(servers[0]['connections'], 8)
        self.assertEqual(servers[0]['priority'], 0)
        self.assertEqual(servers[1]['host'], 'news.eweka.nl')
        self.assertEqual(servers[1]['priority'], 1)
        self.assertEqual(servers[0]['articles'], 0)
        dumped = json.dumps(servers)
        self.assertNotIn('easy-secret', dumped)
        self.assertNotIn('eweka-secret', dumped)
        self.assertNotIn('easy-user', dumped)
        self.assertNotIn('password', dumped)
        self.assertNotIn('username', dumped)
