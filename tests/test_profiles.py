import json
import tempfile
import time
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

import app
import connections
import covers
import library
import profiles
import releasefmt
import saved
import signins
import series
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
                    (connections, 'cfg', 'connections.json'), (signins, 'store', 'signins.json'), (sync, 'store', 'progress.json'),
                    (stats, 'store', 'stats.json'), (trackers, 'store', 'tracking.json'),
                    (releasefmt, 'PATH', 'rules.json'), (saved, 'store', 'saved.json'), (app, 'history', 'jobs.json')]
        for module, name, value in replaced:
            patcher = patch.object(module, name, root / value)
            patcher.start()
            self.addCleanup(patcher.stop)
        for patcher in (patch.object(library, 'ROOT', self.books), patch.dict(app.sessions, clear=True),
                        patch.object(app, 'jobs', {}), patch.object(app, 'auth_limits', app.AuthLimits())):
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

    def test_switching_to_guest_does_not_leave_a_host_sign_in_available(self):
        client = self.sign_in('kid')
        self.ask(client, '/login', username='host', password=PASSWORD)
        self.ask(client, '/switch', 409, username='unknown')
        self.ask(client, '/switch', username='kid')
        self.assertEqual(self.ask(client, '/session')['username'], 'kid')
        self.ask(client, '/switch', 403, username='host')
        self.assertEqual(self.ask(client, '/server')['users'], [])

    def test_pending_approval_requires_host_and_never_grants_sharing(self):
        applicant = app.app.test_client()
        self.ask(applicant, '/session', 401)
        self.ask(applicant, '/register', 202, username='New Reader', password=PASSWORD)
        self.ask(applicant, '/register', 202, username='new reader', password='different password')
        stored = server.pending()['New Reader']['password']
        self.assertTrue(server.password_matches(stored, PASSWORD))
        self.assertNotEqual(stored, PASSWORD)
        wrong = self.ask(applicant, '/login', 401, username='New Reader', password='different password')
        self.assertEqual(wrong, self.ask(applicant, '/login', 401, username='Missing', password=PASSWORD))
        self.assertEqual(self.ask(applicant, '/login', 403, username='new reader', password=PASSWORD)['status'], 'pending')
        self.assertIsNone(applicant.get_cookie('sid'))
        self.assertEqual(self.ask(self.host, '/server')['pendingCount'], 1)
        self.assertEqual(self.ask(self.kid, '/session')['profiles'], [])
        self.assertEqual(self.ask(self.kid, '/server')['pending'], [])
        self.ask(self.kid, '/server', 403, action='approve', username='New Reader')
        self.ask(self.host, '/server', action='approve', username='NEW READER', share=True)
        self.ask(applicant, '/login', username='new reader', password=PASSWORD)
        self.assertEqual(self.ask(applicant, '/connections')['sources'], [])
        self.ask(self.host, '/server', action='share', username='New Reader', share=True)
        self.assertTrue(self.ask(applicant, '/connections')['shared'])
        self.assertEqual(self.ask(self.host, '/session')['pendingCount'], 0)

    def test_rejection_queue_bounds_and_rate_limits(self):
        applicant = app.app.test_client()
        with patch.object(server, 'PENDING_LIMIT', 1):
            self.ask(applicant, '/register', 400, username='../private', password=PASSWORD)
            self.ask(applicant, '/register', 202, username='Reader', password=PASSWORD)
            self.ask(applicant, '/register', 503, username='Another Reader', password=PASSWORD)
            self.ask(applicant, '/register', 503, username='READER', password=PASSWORD)
            self.ask(self.host, '/server', action='reject', username='reader')
            self.ask(applicant, '/login', 401, username='Reader', password=PASSWORD)
            self.ask(applicant, '/register', 202, username='Another Reader', password=PASSWORD)
            self.ask(applicant, '/register', 429, username='Third Reader', password=PASSWORD)
        for _ in range(10):
            self.ask(applicant, '/login', 401, username='Someone', password=PASSWORD)
        self.ask(applicant, '/login', 429, username='SOMEONE', password=PASSWORD)

    def test_rename_keeps_identity_and_old_name_does_not_grant_access(self):
        directory = self.book('Kid [E-Book]', 'kid')
        item_id = library._item_id(directory)
        previous = profiles.connections_file('kid')
        previous.parent.mkdir(exist_ok=True)
        previous.write_text(json.dumps({'sources': [], 'torbox': 'own-key'}))
        sync.change('kid', lambda data: data.update(items={item_id: {'done': .4}}))
        trackers.change('kid', lambda data: data.update(services={'anilist': {'name':'Reader', 'token':'own-token'}}))
        self.ask(self.kid, '/saved', action='goal', books=12)
        self.ask(self.kid, '/server', 400, action='rename', username='HOST', current=PASSWORD)
        self.ask(self.kid, '/server', 400, action='rename', username='Reader', current='wrong credential')
        other = self.sign_in('kid')
        changed = self.ask(self.kid, '/server', action='rename', username='Reader', current=PASSWORD)
        self.assertEqual(changed['me'], 'Reader')
        self.assertEqual(self.ask(other, '/session')['username'], 'Reader')
        self.assertEqual(self.titles(other), ['Kid [E-Book]'])
        self.assertEqual(self.ask(other, '/progress', action='pull')['items'][item_id]['done'], .4)
        self.assertEqual(self.ask(other, '/tracking', action='status')['accounts'], {'anilist':'Reader'})
        self.assertTrue(self.ask(other, '/connections')['shared'])
        self.assertTrue(self.ask(other, '/connections')['custom'])
        self.assertEqual(profiles.owners(directory), ['kid'])
        self.ask(self.host, '/server', action='adduser', username='kid', password=PASSWORD)
        fresh = self.sign_in('kid')
        self.assertEqual(self.titles(fresh), [])
        self.assertFalse(self.ask(fresh, '/connections')['shared'])
        self.assertEqual(self.ask(fresh, '/progress', action='pull')['items'], {})
        self.assertEqual(self.ask(fresh, '/tracking', action='status')['accounts'], {})

    def test_password_change_ends_other_persistent_sessions(self):
        other = self.sign_in('kid')
        self.ask(self.kid, '/server', 400, action='password', current='wrong', password='a new password')
        self.assertEqual(self.ask(other, '/session')['username'], 'kid')
        self.ask(self.kid, '/server', action='password', current=PASSWORD, password='a new password')
        with patch.object(app, 'sessions', signins.Sessions()):
            self.ask(other, '/session', 401)
            self.assertEqual(self.ask(self.kid, '/session')['username'], 'kid')
            self.assertEqual(self.ask(self.guest, '/session')['username'], 'guest')
        applicant = app.app.test_client()
        self.ask(applicant, '/login', 401, username='kid', password=PASSWORD)
        self.ask(applicant, '/login', username='kid', password='a new password')

    def test_host_can_rename_legacy_account_without_changing_host_order(self):
        accounts = server.users()
        accounts['host'] = accounts['host']['password']
        server._store(server.USERS, accounts)
        self.book('Legacy [E-Book]')
        changed = self.ask(self.host, '/server', action='rename', username='New Host', current=PASSWORD)
        self.assertTrue(changed['host'])
        self.assertEqual(self.titles(self.host), ['Legacy [E-Book]'])
        self.assertEqual(profiles.host_name(), 'New Host')
        self.assertEqual(self.ask(self.kid, '/server')['users'], [])

    def test_shared_library_edits_and_remote_requests_stay_scoped(self):
        private = self.book('Private [E-Book]')
        shared = self.book('Shared [E-Book]', profiles.HOST, 'kid')
        private_id, shared_id = library._item_id(private), library._item_id(shared)
        self.ask(self.kid, '/library/'+private_id+'/metadata', 404, action='save', changes={'title':'Guest edit'})
        self.assertEqual(self.kid.get('/timeline/'+private_id).status_code, 404)
        self.assertEqual(self.kid.get('/reader/'+private_id+'/0/0').status_code, 404)
        self.ask(self.kid, '/progress', 404, action='save', item=private_id, record={'done':1})
        self.ask(self.kid, '/library/'+shared_id+'/metadata', action='save', changes={'title':'Guest edit'})
        kid_titles = [item['title'] for item in self.ask(self.kid, '/library')['items']]
        host_titles = [item['title'] for item in self.ask(self.host, '/library')['items']]
        self.assertIn('Guest edit', kid_titles)
        self.assertIn('Shared', host_titles)
        self.assertNotIn('Guest edit', host_titles)
        with patch.object(connections, 'public', side_effect=ValueError), patch('requests.request') as raw:
            self.ask(self.kid, '/progress', 400, action='connect', service='bookorbit',
                     url='https://private.example', token='known-to-guest')
            raw.assert_not_called()

    def chapter(self, number, owner='kid'):
        path = self.books / f'Mira - Trail · Chapter {number} [Manga]'
        path.mkdir()
        (path / 'metadata.json').write_text(json.dumps({
            'title': f'Trail · Chapter {number}', 'authors': ['Mira'],
            'chapterSeries': {'id':'AniList:1','kind':'manga','title':'Trail','author':'Mira'},
            'chapterNumber': str(number)
        }))
        with zipfile.ZipFile(path/'chapter.cbz','w') as archive:
            archive.write(Path('static/icon-192.png'), '01.png')
            archive.write(Path('static/icon-512.png'), '02.png')
        profiles.set_owners(path, [owner])
        return library._item_id(path)

    def test_series_chapters_are_grouped_and_have_profile_scoped_covers(self):
        third = self.chapter(3)
        first = self.chapter(1)
        data = self.ask(self.kid, '/library')
        folder, = data['series']
        self.assertEqual(folder['chapters'], [first, third])
        route = '/library/series/'+folder['id']
        status = self.ask(self.kid, route)
        self.assertEqual(status['gaps'], ['2'])
        self.assertEqual(status['series']['continueId'], first)
        self.ask(self.guest, route, 404)
        self.assertEqual(self.guest.get(folder['cover']).status_code, 404)
        self.assertEqual(self.ask(self.kid, route, action='find-chapter', number='2')['book']['id'], 'AniList:1')
        self.assertEqual(self.kid.get(f'/media/{first}/cover').data, Path('static/icon-192.png').read_bytes())
        self.ask(self.guest, f'/library/{first}/chapter-cover', 404, page=1)
        self.ask(self.kid, f'/library/{first}/chapter-cover', page=1)
        self.assertEqual(self.kid.get(f'/media/{first}/cover').data, Path('static/icon-512.png').read_bytes())
        second = self.chapter(2)
        self.assertEqual(self.ask(self.kid, '/library')['series'][0]['chapters'], [first,second,third])
        with patch.object(series, 'track_finished') as track:
            self.ask(self.kid, '/progress', action='save', item=first, record={'done':.9,'fileDone':True,'at':1})
            track.assert_not_called()
            self.ask(self.kid, '/progress', action='save', item=first, record={'done':1,'fileDone':True,'at':2})
            track.assert_called_once()
        read = self.ask(self.kid, route)['series']
        self.assertEqual((read['readCount'], read['continueId']), (1,second))
        self.assertEqual(self.ask(self.kid, route, action='delete-read')['deleted'], [first])
        self.assertEqual(self.kid.get(f'/media/{first}/cover').status_code, 404)

    def test_series_cover_override_is_private_and_wins(self):
        item = self.chapter(1)
        folder = self.ask(self.kid, '/library')['series'][0]
        path = '/library/series/'+folder['id']+'/covers'
        image = Path('static/icon-512.png').read_bytes()
        found = [(dict(provider='AniList',width=512,height=512,url='https://s4.anilist.co/art.png'),image)]
        with patch.object(covers,'ranked',return_value=found), patch.object(covers,'image',return_value=image):
            self.ask(self.guest,path,404)
            candidates = self.ask(self.kid,path)['candidates']
            choice, = candidates
            self.assertEqual(self.kid.get(choice['cover']).data,image)
            self.ask(self.kid,path,404,action='choose',candidate='unknown')
            self.ask(self.kid,path,action='choose',candidate=choice['id'])
        with self.kid.get(folder['cover']) as response:
            self.assertEqual(response.data,image)
        self.assertEqual(self.kid.get('/media/'+item+'/cover').data,Path('static/icon-192.png').read_bytes())
        self.ask(self.kid,path,action='reset')
        self.assertEqual(self.kid.get(folder['cover']).data,Path('static/icon-192.png').read_bytes())


if __name__ == '__main__':
    unittest.main()
