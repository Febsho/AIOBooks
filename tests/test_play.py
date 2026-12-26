"""One tap plays: streaming, the download fallback, /play and reading comic pages by byte range."""
import io
import json
import os
import socket
import tempfile
import threading
import time
import unittest
from unittest.mock import MagicMock, patch
import zipfile
from pathlib import Path
from unittest.mock import patch

import app
import library
import library_tools
import streaming
from tests import test_profiles, test_streaming

BOOK = dict(id='c1', kind='audio', title='Story', author='Writer', year=2001)


class Now:
    """A worker that runs at once, or only notes what it was given."""
    def __init__(self, run=True):
        self.run, self.seen = run, []

    def submit(self, fn, *args, **kwargs):
        self.seen.append((fn, args))
        if self.run:
            fn(*args, **kwargs)


def release(ident, status='confirmed', source='Usenet · index', title='Writer - Story (2001)', **extra):
    return dict(dict(id=ident, kind='audio', title=title, source=source, size=100_000_000, lang='',
                     requested='', match=dict(status=status, score=90, sourceYears=['2001'], issues=[])), **extra)


class Case(unittest.TestCase):
    setUp_profiles = test_profiles.ProfileTests.setUp
    sign_in = test_profiles.ProfileTests.sign_in
    ask = test_profiles.ProfileTests.ask

    def use(self, *patchers):
        for patcher in patchers:
            patcher.start()
            self.addCleanup(patcher.stop)

    def setUp(self):
        self.setUp_profiles()
        self.usenet = test_streaming.Usenet()
        self.addCleanup(self.usenet.listener.close)
        news = dict(name='test', host='127.0.0.1', port=self.usenet.listener.getsockname()[1],
                    username='u', password='p', connections=4, priority=0)
        self.streams, self.downloads = Now(), Now(False)
        cache = tempfile.TemporaryDirectory()
        self.addCleanup(cache.cleanup)
        self.cache = Path(cache.name)
        self.nzbs = {}
        self.use(patch.object(streaming, 'servers', lambda: [news]),
                 patch.object(streaming, 'open_socket', lambda s: socket.create_connection((s['host'], s['port']), 5)),
                 patch.object(streaming, 'CACHE_DIR', self.cache),
                 patch.object(app, 'stream_worker', self.streams), patch.object(app, 'worker', self.downloads),
                 patch.object(app, 'pool', Now(False)), patch.object(app, 'add_cover'), patch.object(app, 'warm'),
                 patch.object(app, 'import_metadata', lambda book, language: {}),
                 patch.object(app.catalog, 'detail', lambda book: book),
                 patch.object(app.p, 'nzb', lambda ident: self.nzbs[ident]),
                 patch.object(app.shutil, 'disk_usage', return_value=type('Disk', (), {'free': 1 << 50})()))
        streaming._cache.clear()
        streaming._cached = 0
        self.addCleanup(self.close_pools)
        for session in app.sessions.values():
            session['catalog'] = {'c1': BOOK}

    def close_pools(self):
        with streaming._pool_lock:
            for pool in streaming._pools.values():
                pool.retire()
            streaming._pools.clear()

    def search(self, *rows):
        self.use(patch.object(app, 'run_search', lambda asked, private=False: list(rows)))

    def play(self, status=200, **data):
        return self.ask(self.host, '/play', status, **dict(dict(catalogId='c1', kind='audio', lang=''), **data))

    def job(self, ident):
        return next(j for j in self.ask(self.host, '/jobs')['jobs'] if j['id'] == ident)


class PlayTests(Case):
    def test_mobile_selection_streams_only_the_requested_range(self):
        audio = os.urandom(150000)
        self.nzbs['chosen'] = self.usenet.post([('01.mp3', audio)])
        for session in app.sessions.values():
            session.update(results={'chosen':release('chosen')}, matchedCatalog='c1')
        selection = dict(id='chosen', catalogId='c1', lang='')
        review = self.ask(self.host, '/download/review', **selection)
        self.assertFalse(self.streams.seen)
        job = self.job(self.ask(self.host, '/download', **selection,
                                reviewId=review['reviewId'], stream=True)['jobId'])
        self.assertTrue(job['committed'])
        self.assertIn(job['itemId'], [item['id'] for item in self.ask(self.host, '/library')['items']])
        with self.host.get('/media/'+job['itemId']+'/0', headers={'Range':'bytes=8192-12287'}) as response:
            self.assertEqual(response.status_code, 206)
            self.assertEqual(response.data, audio[8192:12288])
        self.assertFalse(self.downloads.seen)
        self.assertFalse(list(self.books.rglob('*.mp3')))
        again = self.ask(self.host, '/download/review', **selection)
        opened = self.ask(self.host, '/download', **selection, reviewId=again['reviewId'], stream=True)
        self.assertEqual(opened, {'ok': True, 'itemId': job['itemId']})
        self.assertEqual(len(self.ask(self.host, '/library')['items']), 1)
        with patch.object(app.catalog, 'search', return_value=[]):
            catalog = self.ask(self.host, '/library/catalog', id=job['itemId'])
        self.assertEqual(catalog['book']['title'], 'Story')

    def test_play_streams_the_best_release_then_names_the_copy(self):
        self.nzbs['a'] = self.usenet.post([('01.mp3', os.urandom(30000))])
        self.search(release('a'))
        job = self.job(self.play()['jobId'])
        self.assertEqual((job['status'], job['stream'], job['committed']), ('Ready to stream', True, True))
        self.assertEqual(self.play(), {'ok': True, 'itemId': job['itemId']})
        self.assertEqual(self.downloads.seen, [])

    def test_the_next_release_is_tried_when_the_first_cannot_be_streamed(self):
        self.nzbs['a'] = self.usenet.post(test_streaming.rar4('Story.m4b', os.urandom(5000), 9000, method=0x33))
        self.nzbs['b'] = self.usenet.post([('01.mp3', os.urandom(30000))])
        self.search(release('a'), release('b', title='Writer - Story (2001) retail MP3'))
        self.assertEqual(self.job(self.play()['jobId'])['status'], 'Ready to stream')
        self.assertEqual(self.downloads.seen, [])

    def test_compressed_release_is_downloaded_by_the_server(self):
        self.nzbs['a'] = self.usenet.post(test_streaming.rar4('Story.m4b', os.urandom(5000), 9000, method=0x33))
        self.search(release('a'))
        job = self.job(self.play()['jobId'])
        self.assertEqual((job['status'], job['stream'], job['active']), ('Downloading on the server', False, True))
        self.assertIn('Compressed', job['fallback'])
        self.assertEqual([fn for fn, _ in self.downloads.seen], [app.run])

    def test_nothing_safe_is_left_to_the_reader(self):
        self.search(release('a', 'possible'), release('b', 'edition'),
                    release('c', title='Writer - Story sample'), release('d', title='Writer - Story Box Set'))
        answer = self.play()
        self.assertTrue(answer['pick'])
        self.assertNotIn('jobId', answer)
        self.assertEqual(self.streams.seen, [])

    def test_usenet_goes_before_other_sources(self):
        self.streams.run = False
        self.search(release('g', source='Gutenberg'), release('a', 'title'))
        self.play()
        fn, args = self.streams.seen[0]
        self.assertEqual((fn, args[0]['id']), (app.stream_run, 'a'))

    def test_a_second_tap_joins_the_running_job(self):
        self.streams.run = False
        self.search(release('a'))
        self.assertEqual(self.play()['jobId'], self.play()['jobId'])
        self.assertEqual(len(self.streams.seen), 1)

    def test_unknown_title_is_refused(self):
        self.play(400, catalogId='nope')
        self.play(400, kind='ebook')

    def test_play_leaves_the_search_on_screen_alone(self):
        for session in app.sessions.values():
            session.update(searching='screen', results={'old': {}}, matchedCatalog='other')
        self.use(patch.object(app.searching, 'collect', lambda jobs, seconds: ([], [], [])),
                 patch.object(app.p, 'prowlarr_ids', lambda: {}), patch.object(app.titles, 'localized', lambda *a: []),
                 patch.object(app.orbit, 'search', lambda *a: []))
        self.assertTrue(self.play()['pick'])
        mine = [s for s in app.sessions.values() if s['username'] == 'host'][0]
        self.assertEqual((mine['searching'], mine['results'], mine['matchedCatalog']), ('screen', {'old': {}}, 'other'))


class ComicTests(Case):
    def comic(self):
        pages = [b'\x89PNG\r\n\x1a\n' + os.urandom(40000) for _ in range(30)]
        data = io.BytesIO()
        with zipfile.ZipFile(data, 'w', zipfile.ZIP_STORED) as archive:
            for number, page in enumerate(pages):
                archive.writestr(f'{number:03}.png', page)
        data = data.getvalue()
        found = streaming.prepare(self.usenet.post([('comic.cbz', data)]), {'.cbz'}, lambda *a: None)
        folder = self.books / 'Writer - Story [Comic]'
        folder.mkdir()
        (folder / streaming.MANIFEST).write_text(json.dumps(found))
        streaming._cache.clear()
        streaming._cached = 0
        self.usenet.fetched.clear()
        return pages, found

    def test_one_page_is_read_without_copying_the_comic(self):
        pages, found = self.comic()
        item = self.ask(self.host, '/library')['items'][0]
        response = self.host.get(f"/reader/{item['id']}/0/17/image")
        self.assertEqual((response.status_code, response.data), (200, pages[17]))
        self.assertEqual(self.host.get(f"/reader/{item['id']}/0/contents").status_code, 200)
        time.sleep(.3)
        self.assertLess(len(set(self.usenet.fetched)), len(found['volumes'][0]['ids']) // 2)
        self.assertEqual(list(self.cache.iterdir()), [])

    def test_missing_articles_are_reported(self):
        self.comic()
        item = self.ask(self.host, '/library')['items'][0]
        self.usenet.articles.clear()
        with patch.object(streaming, 'on_broken', None):
            self.assertEqual(self.host.get(f"/reader/{item['id']}/0/3/image").status_code, 502)


class LockTests(unittest.TestCase):
    def test_copying_one_book_does_not_hold_back_another(self):
        started, release_slow = threading.Event(), threading.Event()

        def chunks(value, record, start, stop):
            if record['name'] == 'slow':
                started.set()
                release_slow.wait(10)
            yield b'x' * record['size']

        with tempfile.TemporaryDirectory() as root, patch.object(streaming, 'CACHE_DIR', Path(root)), \
                patch.object(streaming, 'chunks', chunks), patch.object(streaming, 'BOOK_LIMIT', 10):
            slow = threading.Thread(target=streaming.local_copy, args=({'volumes': []}, {'name': 'slow', 'size': 6}))
            slow.start()
            self.assertTrue(started.wait(5))
            # Over the limit together: the one being copied must survive the clean-up.
            path = streaming.local_copy({'volumes': []}, {'name': 'fast', 'size': 6})
            self.assertEqual(path.read_bytes(), b'x' * 6)
            release_slow.set()
            slow.join(5)
            self.assertEqual(sorted(p.name for p in Path(root).rglob('*') if p.is_file()), ['fast', 'slow'])
            self.assertEqual(streaming._copying, {})



class TorrentDispatchTests(unittest.TestCase):
    def test_only_torrent_audiobooks_take_the_torrent_stream(self):
        import app
        for kind, expected in (('audio', app.run_torrent_stream), ('ebook', app.run_torrent_stream),
                               ('comic', app.run_torrent_stream), ('manga', app.run_torrent_stream)):
            job = dict(user='')
            release = dict(source='Torrent · own', kind=kind, _torrentUrl='https://example.test/x.torrent')
            pool = MagicMock()
            with patch.object(app, 'torrent_worker', return_value=pool):
                app.start_job(release, None, job, [], True)
            self.assertIs(pool.submit.call_args.args[0], expected)
            self.assertTrue(job.get('stream'))


class TorrentStreamJobTests(Case):
    def test_a_torrent_stream_is_not_copied_into_the_library(self):
        import torrentstream
        from tests.test_torrentstream import enc
        audio = os.urandom(12000)
        raw = enc({b'info': {b'name': b'book.mp3', b'piece length': 16384, b'pieces': b'x' * 20,
                             b'length': len(audio)}})
        digest = 'a' * 40
        seed = tempfile.TemporaryDirectory()
        self.addCleanup(seed.cleanup)
        root = Path(seed.name)
        (root / 'book.mp3').write_bytes(audio)
        info = dict(seq_dl=True, f_l_piece_prio=True, content_path=str(root / 'book.mp3'), progress=0.2)
        rows = [dict(name='book.mp3', size=len(audio), index=0, progress=0.2)]

        def request(action, **kw):
            if action == 'info':
                return info
            if action == 'files':
                return rows
            if action == 'export':
                return raw
            return {'ok': True}

        self.use(patch.object(app.profiles, 'uses_host', return_value=True),
                 patch.object(torrentstream, 'SEED', root),
                 patch.object(app.qbt, 'request', side_effect=request),
                 patch.object(app.qbt, 'info_hash', return_value=digest),
                 patch.object(app.p, 'torrent_download', side_effect=AssertionError('torrent was downloaded')),
                 patch.object(app, 'warm'))
        job = dict(id='job', user='', title='Writer - Story', kind='audio', cancel=False)
        release = dict(id='t1', kind='audio', source='Torrent · own', title='Writer - Story', requested='',
                       _torrentUrl='https://example.test/x.torrent', _torrentHash=digest)
        app.run_torrent_stream(release, None, job)
        dest = self.books / 'Writer - Story'
        self.assertEqual(job['status'], 'Ready to stream')
        self.assertTrue((dest / streaming.MANIFEST).is_file())
        self.assertEqual(list(dest.glob('*.mp3')), [])
        item = next(row for row in self.ask(self.host, '/library')['items'] if row['folder'] == dest.name)
        self.assertTrue(item['stream'])
        with patch.object(torrentstream.qbt, 'request', side_effect=lambda action, **kw: (
                info if action == 'info' else [2] if action == 'pieces' else rows if action == 'files' else {'ok': True})):
            with self.host.get('/media/' + item['id'] + '/0', headers={'Range': 'bytes=0-15'}) as response:
                self.assertEqual(response.status_code, 206)
                self.assertEqual(response.data, audio[:16])

if __name__ == '__main__':
    unittest.main()
