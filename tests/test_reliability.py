"""Failures that lost files, mixed up profiles or stopped the server for everyone."""
import base64
import json
import os
import re
import tempfile
import threading
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

import app
import connections
import downloader
import library
import profiles
import providers
import searching
import series
import server
import signins
import streaming
import sync
from tests import test_profiles, test_streaming


def progress(*args):
    pass


progress.check = lambda: None


class Case(unittest.TestCase):
    setUp = test_profiles.ProfileTests.setUp
    sign_in = test_profiles.ProfileTests.sign_in
    ask = test_profiles.ProfileTests.ask
    book = test_profiles.ProfileTests.book

    def use(self, *patchers):
        for patcher in patchers:
            patcher.start()
            self.addCleanup(patcher.stop)

    def folder(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        return Path(temp.name)


class DownloaderTests(unittest.TestCase):
    def test_an_nzb_that_lacks_a_segment_is_not_complete(self):
        data = os.urandom(test_streaming.PART * 6)
        usenet = test_streaming.Usenet()
        self.addCleanup(usenet.listener.close)
        nzb = usenet.post([('01.mp3', data)])

        def fetch(message_id, streamed=False):
            return streaming.ydecode(usenet.articles[message_id])
        for number in (None, 1, 3, 6):
            broken = re.sub(rb'<segment number="%d".*?</segment>' % number, b'', nzb) if number else nzb
            with (self.subTest(missing=number), tempfile.TemporaryDirectory() as work, tempfile.TemporaryDirectory() as out,
                  patch.object(server, 'download_dir', lambda: Path(work)), patch.object(streaming, 'pools'),
                  patch.object(streaming, '_download', fetch)):
                if number:
                    with self.assertRaises(downloader.DownloadError):
                        downloader.download(broken, Path(out), {'.mp3'}, progress)
                    self.assertEqual(list(Path(out).iterdir()), [])
                else:
                    downloader.download(broken, Path(out), {'.mp3'}, progress)
                    self.assertEqual(next(Path(out).iterdir()).read_bytes(), data)

    def test_a_missing_article_is_retried_before_repair(self):
        data = os.urandom(test_streaming.PART * 3)
        usenet = test_streaming.Usenet()
        self.addCleanup(usenet.listener.close)
        nzb = usenet.post([('01.mp3', data)])
        seen = []

        def fetch(message_id, streamed=False):
            seen.append(message_id)
            if seen.count(message_id) == 1 and list(usenet.articles).index(message_id) == 1:
                raise streaming.Missing('Article missing on Usenet server')
            return streaming.ydecode(usenet.articles[message_id])

        with tempfile.TemporaryDirectory() as work, tempfile.TemporaryDirectory() as out, \
                patch.object(server, 'download_dir', lambda: Path(work)), patch.object(streaming, 'pools'), \
                patch.object(streaming, '_download', fetch):
            downloader.download(nzb, Path(out), {'.mp3'}, progress)
            self.assertEqual(next(Path(out).iterdir()).read_bytes(), data)
        self.assertGreaterEqual(max(seen.count(item) for item in set(seen)), 2)

    def test_missing_articles_are_handed_to_par2(self):
        data = os.urandom(test_streaming.PART * 3)
        usenet = test_streaming.Usenet()
        self.addCleanup(usenet.listener.close)
        nzb = usenet.post([('story.part01.rar', data), ('story.part02.rar', data), ('story.par2', b'PAR2'),
                           ('story.vol00+01.par2', b'PAR2-recovery')])
        gone = {key for key in usenet.articles if key.startswith('1-')}

        def fetch(message_id, streamed=False):
            if message_id in gone:
                raise streaming.Missing('Article missing on Usenet server')
            return streaming.ydecode(usenet.articles[message_id])

        repaired = []

        def repair(raw, update):
            names = sorted(p.name for p in Path(raw).iterdir())
            repaired.append(names)
            for path in Path(raw).iterdir():
                if path.name.endswith('part02.rar') or 'part02' in path.name:
                    path.write_bytes(data)
            return True, 'Repair complete'

        with tempfile.TemporaryDirectory() as work, tempfile.TemporaryDirectory() as out, \
                patch.object(server, 'download_dir', lambda: Path(work)), patch.object(streaming, 'pools'), \
                patch.object(streaming, '_download', fetch), patch.object(downloader, '_repair', repair), \
                patch.object(downloader, '_archives', lambda raw, ext: []):
            # The posted files are treated as the book so the test does not need unar.
            downloader.download(nzb, Path(out), {'.rar'}, progress)
        self.assertTrue(any(any(name.endswith('.par2') for name in names) for names in repaired))
        self.assertTrue(any('part02' in name or name.endswith('.rar') for names in repaired for name in names))


class SharingTests(Case):
    def test_torrents_need_the_shared_connections(self):
        asked = []

        def direct(source, q, kind, broad=False, protocol='usenet'):
            asked.append((source['name'], protocol))
            return []
        searching.forget()
        self.addCleanup(searching.forget)
        nothing = lambda *a, **k: []
        self.use(patch.dict(os.environ, NEWZNAB_URL='http://prowlarr:9696', NEWZNAB_API_KEY='host-key'),
                 patch.object(connections, 'direct', direct), patch.object(providers, 'indexers', nothing),
                 patch.object(providers, 'librivox', nothing), patch.object(providers, 'cached', nothing),
                 patch.object(app, 'metadata', nothing), patch.object(app.titles, 'localized', nothing))
        own = dict(id='o', name='Own', type='prowlarr', url='https://own.example', key='k')
        path = profiles.connections_file('guest')
        path.parent.mkdir(exist_ok=True)
        path.write_text(json.dumps(dict(sources=[own])))
        self.ask(self.guest, '/search', q='dune', kind='audio')
        self.assertEqual(set(asked), {('Own', 'usenet')})
        asked.clear()
        self.ask(self.kid, '/search', q='dune', kind='audio')
        self.assertIn(('Host Prowlarr', 'torrent'), asked)

    def test_an_old_torrent_result_stops_working_with_the_sharing(self):
        self.ask(self.guest, '/seed', 403, action='add', id='x')
        with patch.object(app.qbt, 'request') as client, patch.object(connections, 'fetch') as fetch:
            profiles.current.set('guest')
            for shared in (True, False):
                with self.assertRaises(RuntimeError):
                    providers.torrent_download('x', self.folder(), {'.mp3'}, progress, 'https://a.example/t', shared, 'a' * 40)
                with self.assertRaises(RuntimeError):
                    providers.torrent_payload('x', 'https://a.example/t', shared)
            client.assert_not_called()
            fetch.assert_not_called()

    def test_waiting_torrents_do_not_block_other_profiles(self):
        self.use(patch.object(app, 'torrent_workers', {}))
        done = threading.Event()
        self.addCleanup(lambda: [pool.shutdown() for pool in app.torrent_workers.values()])
        self.addCleanup(done.set)
        for _ in range(8):
            app.torrent_worker('kid').submit(done.wait)
        self.assertEqual(app.torrent_worker('guest').submit(lambda: 'ran').result(5), 'ran')


class StreamTests(Case):
    def test_the_whole_body_belongs_to_the_profile(self):
        count, part, seen = 40, 100, []
        folder = library.storage_root(owner='guest') / 'Story'
        folder.mkdir(parents=True)
        profiles.set_owners(folder, ['guest'])
        (folder / streaming.MANIFEST).write_text(json.dumps(dict(
            volumes=[dict(size=count * part, part=part, ids=[f'reliability-{i}' for i in range(count)])],
            files=[dict(name='01.mp3', size=count * part, parts=[[0, 0, count * part]])])))

        def fetch(message_id, streamed=False):
            seen.append(profiles.current.get())
            return b'x' * part, int(message_id.split('-')[1]) * part, count * part, '01.mp3'
        url = self.ask(self.guest, '/library')['items'][0]['files'][0]['url']
        with patch.object(streaming, '_download', fetch):
            response = self.guest.get(url, buffered=False)
            self.assertEqual(len(b''.join(response.response)), count * part)
        self.assertEqual((len(seen), set(seen)), (count, {'guest'}))

    def test_a_repair_never_loses_a_track(self):
        def attempt(new, old):
            title, work = self.folder(), self.folder()
            (title / streaming.MANIFEST).write_text('{}')
            (title / (streaming.BACKUP % 0)).write_text('nzb')
            for name, data in new.items():
                (work / name).write_bytes(data)
            virtual = dict(files=[dict(name=n, size=s) for n, s in old.items()])
            try:
                app.place(work, title, virtual)
            except RuntimeError:
                self.assertEqual({f.name for f in title.iterdir()}, {streaming.MANIFEST, streaming.BACKUP % 0})
                return None
            return {f.name: f.read_bytes() for f in title.iterdir()}
        two = {'0 a.mp3': b'A' * 20, '1 b.mp3': b'B' * 99}
        self.assertEqual(attempt(two, {'01.mp3': 10, '02.mp3': 20}), {'02.mp3': b'A' * 20, '01.mp3': b'B' * 99})
        self.assertIsNone(attempt({'0 a.mp3': b'A' * 20}, {'01.mp3': 20, '02.mp3': 30}))
        self.assertIsNone(attempt(two, {'01.mp3': 10, '01.m4b': 11}))


class SyncTests(Case):
    def connect(self, *users):
        for user in users:
            sync.change(user, lambda a: a.update(connections={'audiobookshelf': dict(url='https://x', token=user)}))

    def test_one_broken_profile_does_not_stop_the_others(self):
        self.connect('kid', 'guest')
        ran = []

        def run(user, *args):
            ran.append(user)
            raise AttributeError(user)

        class Stop(BaseException):
            pass
        clock = SimpleNamespace(time=lambda: 1e9, sleep=MagicMock(side_effect=[None, Stop]))
        with (patch.object(sync, 'run', run), patch.object(sync, 'time', clock), patch.object(sync, '_wake', MagicMock()),
              patch.object(sync, '_dirty', {}), patch.object(sync, '_session_tokens', {}), self.assertRaises(Stop)):
            sync._loop()
        self.assertEqual(set(ran), {'kid', 'guest'})

    def test_a_malformed_answer_is_shown_as_a_failed_service(self):
        self.connect('kid')
        with patch.object(sync, 'call', lambda s, c, m, path, **k: ['x'] if path == '/api/me' else {}):
            self.assertFalse(sync.run('kid')['audiobookshelf']['ok'])

    def test_a_pass_reads_the_progress_only_after_a_change(self):
        folders = [self.book(f'Story {i} [E-Book]', 'kid') for i in range(30)]
        ids = [library._item_id(f) for f in folders]
        self.connect('kid')
        sync.change('kid', lambda a: a.update(items={i: dict(at=1, done=.5, file=0, value=3) for i in ids}))
        with (patch.object(sync, 'call', lambda *a, **k: {}), patch.object(sync, 'read', side_effect=sync.read) as read):
            sync.run('kid')
        self.assertLess(read.call_count, 10)

    def test_a_save_during_the_pass_is_noticed(self):
        ids = sorted(library._item_id(self.book(f'Story {i} [E-Book]', 'kid')) for i in range(3))
        self.connect('kid')
        sync.change('kid', lambda a: a.update(items={i: dict(at=1, done=.1, file=0) for i in ids}))
        pushed = []

        def push(adapter, entry, item, record, current):
            pushed.append(record['at'])
            if len(pushed) == 1:
                sync.change('kid', lambda a: [a['items'][i].update(at=2) for i in ids if i != item['id']])
        with (patch.object(sync.Audiobookshelf, 'catalog', lambda s: [dict(id='r', folder=f'Story {i} [E-Book]') for i in range(3)]),
              patch.object(sync.Audiobookshelf, 'positions', lambda *a: {}), patch.object(sync.Audiobookshelf, 'push', push)):
            sync.run('kid', fresh=True)
        self.assertEqual(pushed, [1, 2, 2])

    def test_renewed_tokens_do_not_pile_up_catalogues(self):
        with patch.object(sync, '_catalogs', {}):
            adapter = SimpleNamespace(name='audiobookshelf', catalog=MagicMock(side_effect=lambda: [object()]))
            for token in 'aabc':
                adapter.connection = dict(url='https://x', token=token)
                sync.catalog('kid', adapter)
            self.assertEqual((len(sync._catalogs), adapter.catalog.call_count), (1, 3))
            sync.forget_signin('kid')
            self.assertEqual(sync._catalogs, {})


class AudiobookshelfTests(Case):
    def test_slow_answers_do_not_hold_the_lock(self):
        for n in range(3):
            self.book(f'A - S Chapter {n + 1} [Manga]')
        single = self.book('Gone [E-Book]')
        shown = self.ask(self.host, '/library')
        sync.change('host', lambda a: a.update(items={i['id']: dict(at=1, done=1) for i in shown['items'] if i.get('chapter')}))
        held, removed = [], []

        def free():
            # Another thread can only get the lock when no request holds it.
            result = []
            thread = threading.Thread(target=lambda: result.append(app.gate.acquire(timeout=.2) and (app.gate.release() or True)))
            thread.start()
            thread.join()
            return bool(result[0])

        def listing(url, **kwargs):
            held.append(not free())
            rows = [dict(path=str(p), id=p.name) for p in self.books.iterdir()]
            return SimpleNamespace(raise_for_status=lambda: None, json=lambda: dict(results=rows))

        def delete(url, **kwargs):
            held.append(not free())
            removed.append(url)
            return SimpleNamespace(raise_for_status=lambda: None)
        self.use(patch.object(server, 'audiobookshelf', lambda: ('http://abs', {}, 'l')),
                 patch.object(app.requests, 'get', side_effect=listing), patch.object(app.requests, 'delete', side_effect=delete))
        done = self.ask(self.host, '/library/series/' + shown['series'][0]['id'], action='delete-read')
        self.assertEqual((len(done['deleted']), done['failed'], app.requests.get.call_count), (3, {}, 1))
        self.ask(self.host, '/library/' + library._item_id(single) + '/delete')
        self.assertEqual((len(removed), any(held), list(self.books.iterdir())), (4, False, []))

    def test_nothing_is_deleted_when_audiobookshelf_refuses(self):
        title = self.book('Kept [E-Book]')
        url = '/library/' + library._item_id(title) + '/delete'
        rows = dict(results=[dict(path=str(title), id='1')])
        self.use(patch.object(server, 'audiobookshelf', lambda: ('http://abs', {}, 'l')))
        with patch.object(app.requests, 'get', side_effect=OSError):
            self.ask(self.host, url, 409)
        with (patch.object(app.requests, 'get', return_value=SimpleNamespace(raise_for_status=lambda: None, json=lambda: rows)),
              patch.object(app.requests, 'delete', side_effect=OSError)):
            self.ask(self.host, url, 409)
        self.assertEqual([p.name for p in self.books.iterdir()], [title.name])
        self.assertTrue((title / 'story.pdf').is_file())


class CoverTests(Case):
    def test_covers_share_a_scan_until_the_library_changes(self):
        for story in range(3):
            for n in range(5):
                path = self.book(f'A - S{story} Chapter {n + 1} [Manga]')
                (path / 'cover.jpg').write_bytes(b'\xff\xd8\xff')
        rows = self.ask(self.host, '/library')['series']
        cover = lambda ident, status=200: self.assertEqual(self.host.get(f'/library/series/{ident}/cover').status_code, status)
        with patch.object(series, '_found', {}), patch.object(library, '_library_items', side_effect=library._library_items) as scan:
            with patch.object(server, '_load', side_effect=server._load) as load:
                for row in rows:
                    cover(row['id'])
                reads = sum(call.args[0] == server.USERS for call in load.call_args_list)
            self.assertEqual(scan.call_count, 1)
            self.assertLess(reads, 20)
            self.assertEqual(self.guest.get(f"/library/series/{rows[0]['id']}/cover").status_code, 404)
            for item in rows[0]['chapters']:
                self.ask(self.host, f'/library/{item}/delete')
            cover(rows[0]['id'], 404)
            cover(rows[1]['id'])

    def test_account_changes_are_seen_at_once(self):
        self.assertFalse(profiles.uses_host('guest'))
        self.ask(self.host, '/server', action='share', username='guest', share=True)
        self.assertTrue(profiles.uses_host('guest'))
        self.ask(self.host, '/server', action='removeuser', username='guest')
        self.assertFalse(profiles.uses_host('guest'))


class RestartTests(Case):
    def test_unfinished_jobs_are_kept_as_interrupted(self):
        app.jobs.update(a=dict(id='a', active=True, title='A', status='Downloading', progress=5),
                        b=dict(id='b', active=True, committed=True, ino=1, title='B', status='Downloading'),
                        c=dict(id='c', active=True, cancel=True, title='C'), d=dict(id='d', active=False, status='Error'))
        app.persist()
        stored = json.loads(app.history.read_text())
        self.assertEqual({k: v['status'] for k, v in stored.items()}, dict(a='Error', b='Saved', c='Canceled', d='Error'))
        self.assertFalse(any(v['active'] for v in stored.values()))
        self.assertIn('Interrupted', stored['a']['detail'])
        self.assertTrue(app.jobs['a']['active'])

    def test_a_running_download_is_already_noted(self):
        title = library.storage_root(owner='kid') / 'Streamed'
        title.mkdir(parents=True)
        profiles.set_owners(title, ['kid'])
        profiles.current.set('kid')
        with patch.object(app.worker, 'submit'), patch.object(app, '_repaired', {}):
            app.repair(title)
        self.assertEqual([v['status'] for v in json.loads(app.history.read_text()).values()], ['Error'])

    def test_only_folders_of_cut_off_work_are_removed(self):
        downloads, outside = self.folder(), self.folder()
        guest = library.storage_root(owner='guest')
        guest.mkdir()
        gone = [downloads / '.aio-job-abcd_123', downloads / '.aio-work-abcd1234',
                self.books / ('.import-' + 'a' * 16), guest / ('.deleted-' + 'b' * 24)]
        kept = [downloads / 'complete', downloads / 'tmpabcd1234', downloads / '.aio-job-abcd1234-mine',
                self.books / ('.delete-' + 'a' * 24), self.books / '.import-notes', self.books / 'Title']
        for path in gone + kept:
            path.mkdir()
        (self.books / ('.import-' + 'c' * 16)).symlink_to(outside)
        (downloads / '.aio-job-afile123').write_text('')
        with patch.object(server, 'download_dir', lambda: downloads):
            self.assertEqual(sorted(app.leftovers()), sorted(gone))


class AccountTests(Case):
    def test_a_renewal_cannot_undo_a_sign_out(self):
        sid = self.guest.get_cookie('sid').value
        held, lock, threads = app.sessions.get(sid), threading.RLock(), []
        original = signins.Sessions._write

        class Lock:
            """Lets the waiting renewal finish as soon as the sign-out gives the lock back."""
            def __enter__(self):
                lock.acquire()

            def __exit__(self, *error):
                lock.release()
                if threads and threading.current_thread() is threading.main_thread():
                    threads[0].join(1)

        def write(store, data):
            original(store, data)
            if signins.digest(sid) not in data and not threads:
                threads.append(threading.Thread(target=store.remember, args=(sid,)))
                threads[0].start()
        for leave in (lambda: app.sessions.pop(sid, None), lambda: app.sessions.forget_user('guest')):
            app.sessions[sid] = held
            app.sessions.remember(sid)
            threads.clear()
            with (self.subTest(), patch.object(app.sessions, 'lock', Lock()),
                  patch.object(signins.Sessions, '_write', write)):
                leave()
                self.assertEqual(len(threads), 1)
                self.assertFalse(threads[0].is_alive())
                self.assertIsNone(app.sessions.get(sid))

    def test_the_picture_goes_with_the_account(self):
        image = base64.b64encode(b'\xff\xd8\xff' + b'0' * 50).decode()
        self.ask(self.kid, '/profile/avatar', action='set', image=image)
        self.assertTrue(app.avatar_file('kid').exists())
        self.ask(self.host, '/server', action='removeuser', username='kid')
        self.assertFalse(app.avatar_file('kid').exists())


if __name__ == '__main__':
    unittest.main()
