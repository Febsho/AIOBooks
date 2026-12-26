import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import threading
import time
import unittest
from unittest.mock import patch
import zlib

from flask import Flask
from werkzeug.exceptions import BadGateway

import library
import library_tools
import streaming

PART = 4000


def yenc(data, name, size, begin):
    out = bytearray()
    for byte in data:
        value = (byte + 42) % 256
        if value in (0, 10, 13, 61) or value == 46 and not out:
            out += bytes((61, (value + 64) % 256))
        else:
            out.append(value)
    lines, i = [], 0
    while i < len(out):
        end = i + 128
        if out[end - 1:end] == b'=':
            end += 1
        lines.append(bytes(out[i:end]))
        i = end
    head = (f'=ybegin line=128 size={size} name={name}\r\n'
            f'=ypart begin={begin + 1} end={begin + len(data)}\r\n').encode()
    tail = f'=yend size={len(data)} pcrc32={zlib.crc32(data):08x}'.encode()
    return head + b'\r\n'.join(lines) + b'\r\n' + tail


class Usenet:
    """A news server holding the articles of the posted files."""
    def __init__(self):
        self.articles = {}
        self.fetched = []
        self.listener = socket.create_server(('127.0.0.1', 0))
        threading.Thread(target=self.accept, daemon=True).start()

    def accept(self):
        while True:
            try:
                sock, _ = self.listener.accept()
            except OSError:
                return
            threading.Thread(target=self.serve, args=(sock,), daemon=True).start()

    def serve(self, sock):
        with sock, sock.makefile('rb') as lines:
            sock.sendall(b'200 ready\r\n')
            for line in lines:
                words = line.decode().split()
                if words[:2] == ['AUTHINFO', 'USER']:
                    sock.sendall(b'381 password\r\n')
                elif words[:2] == ['AUTHINFO', 'PASS']:
                    sock.sendall(b'281 ok\r\n')
                else:
                    key = words[1][1:-1]
                    if key not in self.articles:
                        sock.sendall(b'430 missing\r\n')
                    elif words[0] == 'STAT':
                        sock.sendall(b'223 0\r\n')
                    else:
                        self.fetched.append(key)
                        body = self.articles[key].replace(b'\r\n.', b'\r\n..')
                        sock.sendall(b'222 body\r\n' + body + b'\r\n.\r\n')

    def post(self, files):
        nzb = ['<?xml version="1.0"?><nzb xmlns="http://www.newzbin.com/DTD/2003/nzb">']
        for n, (name, data) in enumerate(files):
            nzb.append(f'<file subject="&quot;{name}&quot; yEnc"><segments>')
            for i, begin in enumerate(range(0, len(data), PART)):
                key = f'{n}-{i}-{os.urandom(4).hex()}@test'
                self.articles[key] = yenc(data[begin:begin + PART], name, len(data), begin)
                nzb.append(f'<segment number="{i + 1}" bytes="1">{key}</segment>')
            nzb.append('</segments></file>')
        return (''.join(nzb) + '</nzb>').encode()


def rar4(name, data, volume_size, method=0x30):
    """Minimal RAR4 volume set holding one file."""
    def block(kind, flags, body):
        head = bytes((kind,)) + flags.to_bytes(2, 'little') + (7 + len(body)).to_bytes(2, 'little') + body
        return (zlib.crc32(head) & 0xffff).to_bytes(2, 'little') + head
    pieces = [data[i:i + volume_size] for i in range(0, len(data), volume_size)]
    volumes = []
    for n, piece in enumerate(pieces):
        flags = 0x8000 | (1 if n else 0) | (2 if n < len(pieces) - 1 else 0)
        body = (len(piece).to_bytes(4, 'little') + len(data).to_bytes(4, 'little') + bytes(9)
                + bytes((29, method)) + len(name).to_bytes(2, 'little') + bytes(4) + name.encode())
        volumes.append((f'book.part{n + 1}.rar', b'Rar!\x1a\x07\x00' + block(0x73, 1, bytes(6))
                        + block(0x74, flags, body) + piece + block(0x7b, 0x4000, b'')))
    return volumes


class ReaderCacheTests(unittest.TestCase):
    def test_invalid_file_records_are_ignored_with_the_manifest(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / streaming.MANIFEST
            for record in [None, {}, {'name': 'book.txt', 'size': -1},
                           {'name': 'book.txt', 'size': True},
                           {'name': 'folder/book.txt', 'size': 1}]:
                with self.subTest(record=record):
                    path.write_text(json.dumps({'files': [record], 'volumes': []}))
                    self.assertIsNone(streaming.manifest(root))

    def test_incomplete_copy_is_discarded_and_bad_cache_is_rebuilt(self):
        value = {'volumes': []}
        record = {'name': 'story.txt', 'size': 4}
        with tempfile.TemporaryDirectory() as root, patch.object(streaming, 'CACHE_DIR', Path(root)):
            for blocks in ([b'ab'], [b'ab', b'cde']):
                with self.subTest(blocks=blocks), patch.object(streaming, 'chunks', return_value=blocks):
                    with self.assertRaises(BadGateway):
                        streaming.local_copy(value, record)
                    self.assertEqual(list(Path(root).iterdir()), [])
            with patch.object(streaming, 'chunks', return_value=[b'ab', b'cd']) as fetch:
                path = streaming.local_copy(value, record)
                path.write_bytes(b'a')
                self.assertEqual(streaming.local_copy(value, record).read_bytes(), b'abcd')
                self.assertEqual(streaming.local_copy(value, record), path)
                self.assertEqual(fetch.call_count, 2)


class StreamingTests(unittest.TestCase):
    def setUp(self):
        self.usenet = Usenet()
        server = dict(name='test', host='127.0.0.1', port=self.usenet.listener.getsockname()[1],
                      username='u', password='p', connections=4, priority=0)
        patches = [patch.object(streaming, 'servers', lambda: [server]),
                   patch.object(streaming, 'open_socket', lambda s: socket.create_connection((s['host'], s['port']), 5))]
        for p in patches:
            p.start()
            self.addCleanup(p.stop)
        self.addCleanup(self.usenet.listener.close)
        streaming._cache.clear()
        streaming._cached = 0
        self.addCleanup(self.close_pools)
        self.update = lambda *a: None

    def close_pools(self):
        with streaming._pool_lock:
            for pool in streaming._pools.values():
                pool.retire()
            streaming._pools.clear()

    def whole(self, found, record=0, start=0, stop=None):
        file = found['files'][record]
        return b''.join(streaming.chunks(found, file, start, file['size'] if stop is None else stop))

    def test_plain_files_and_ranges(self):
        first, second = os.urandom(30000), bytes(range(256)) * 40
        nzb = self.usenet.post([('01.mp3', first), ('02.mp3', second), ('book.par2', b'x' * 10)])
        found = streaming.prepare(nzb, {'.mp3'}, self.update)
        self.assertEqual([f['name'] for f in found['files']], ['01.mp3', '02.mp3'])
        self.assertEqual(self.whole(found), first)
        self.assertEqual(self.whole(found, 1), second)
        for start, stop in ((0, 1), (3999, 4001), (12345, 23456), (29999, 30000)):
            self.assertEqual(self.whole(found, 0, start, stop), first[start:stop])

    def test_seek_fetches_only_what_it_needs(self):
        data = os.urandom(PART * 60)
        found = streaming.prepare(self.usenet.post([('long.m4b', data)]), {'.m4b'}, self.update)
        streaming._cache.clear()
        streaming._cached = 0
        self.usenet.fetched.clear()
        self.assertEqual(self.whole(found, 0, PART * 50, PART * 50 + 10), data[PART * 50:PART * 50 + 10])
        time.sleep(.5)
        self.assertLess(len(set(self.usenet.fetched)), 2 + streaming.READ_AHEAD)

    def test_obfuscated_name_is_recognised(self):
        data = b'\0\0\0\x20ftypM4B ' + os.urandom(9000)
        found = streaming.prepare(self.usenet.post([('a8f3k2', data)]), {'.m4b'}, self.update)
        self.assertEqual(found['files'][0]['name'], 'a8f3k2.m4b')

    def test_rar4_stored_volumes(self):
        data = os.urandom(50000)
        volumes = rar4('Story.m4b', data, 17000)
        found = streaming.prepare(self.usenet.post(volumes[::-1]), {'.m4b'}, self.update)
        self.assertEqual(found['files'][0]['name'], 'Story.m4b')
        self.assertEqual(self.whole(found), data)
        self.assertEqual(self.whole(found, 0, 16990, 34010), data[16990:34010])

    def test_connections_closed_during_a_pause_are_replaced(self):
        class Stale:
            def body(self, message_id):
                raise OSError('closed')

            def close(self):
                pass

        data = os.urandom(3000)
        found = streaming.prepare(self.usenet.post([('01.mp3', data)]), {'.mp3'}, self.update)
        pool = streaming.pools()[0]
        with pool.lock:
            for connection in pool.idle:
                connection.close()
            pool.idle[:] = [Stale(), Stale(), Stale()]
        streaming._cache.clear()
        self.assertEqual(self.whole(found), data)

    def test_an_unreachable_server_is_not_a_missing_article(self):
        def pool(error):
            class Pool:
                def run(self, action):
                    raise error('x')
            return Pool()

        both = [pool(streaming.StreamError), pool(streaming.Missing)]
        for order in (both, both[::-1]):
            with patch.object(streaming, 'pools', lambda: order):
                with self.assertRaises(streaming.StreamError) as raised:
                    streaming._download('a@b')
                self.assertNotIsInstance(raised.exception, streaming.Missing)

    def test_compressed_rar_is_rejected(self):
        nzb = self.usenet.post(rar4('Story.m4b', os.urandom(5000), 9000, method=0x33))
        with self.assertRaisesRegex(streaming.StreamError, 'Compressed'):
            streaming.prepare(nzb, {'.m4b'}, self.update)

    def test_missing_volume_and_missing_article_fail(self):
        volumes = rar4('Story.m4b', os.urandom(50000), 17000)
        with self.assertRaisesRegex(streaming.StreamError, 'volume'):
            streaming.prepare(self.usenet.post(volumes[:2]), {'.m4b'}, self.update)
        nzb = self.usenet.post([('01.mp3', os.urandom(30000))])
        del self.usenet.articles[[k for k in self.usenet.articles if k.startswith('0-3-')][-1]]
        streaming._cache.clear()
        with self.assertRaises(streaming.Missing):
            streaming.prepare(nzb, {'.mp3'}, self.update)

    @unittest.skipUnless(shutil.which('rar'), 'rar is not installed')
    def test_real_rar_archives(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            contents = {'01.mp3': os.urandom(70000), '02.mp3': os.urandom(45000)}
            for name, data in contents.items():
                (tmp / name).write_bytes(data)

            def pack(*options):
                for old in tmp.glob('*.rar'):
                    old.unlink()
                subprocess.run(['rar', 'a', '-idq', *options, 'set.rar', *contents], cwd=tmp, check=True)
                return [(p.name, p.read_bytes()) for p in sorted(tmp.glob('*.rar'))]

            volumes = pack('-m0', '-v30k')
            self.assertGreater(len(volumes), 2)
            found = streaming.prepare(self.usenet.post(volumes), {'.mp3'}, self.update)
            self.assertEqual({f['name']: self.whole(found, i) for i, f in enumerate(found['files'])}, contents)
            # Random names: the volume number inside the archive gives the order.
            renamed = [(os.urandom(6).hex(), data) for _, data in volumes]
            found = streaming.prepare(self.usenet.post(renamed[::-1]), {'.mp3'}, self.update)
            self.assertEqual(self.whole(found, 0), contents['01.mp3'])
            for options, message in ((('-m0', '-psecret'), 'Password'), (('-m0', '-hpsecret'), 'Password')):
                with self.assertRaisesRegex(streaming.StreamError, message):
                    streaming.prepare(self.usenet.post(pack(*options)), {'.mp3'}, self.update)

    def _library(self, found, folder='Writer - Story'):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.addCleanup(setattr, library, 'ROOT', library.ROOT)
        library.ROOT = root
        (root / folder).mkdir()
        (root / folder / streaming.MANIFEST).write_text(json.dumps(found))
        app = Flask(__name__)
        library.install(app, {'ok': {'until': time.time() + 60, 'username': 'reader'}})
        client = app.test_client()
        client.set_cookie('sid', 'ok')
        return app, client, root / folder

    def test_library_serves_streamed_audio_with_ranges(self):
        data = os.urandom(30000)
        found = streaming.prepare(self.usenet.post([('01.mp3', data)]), {'.mp3'}, self.update)
        _, client, _ = self._library(found)
        item = client.post('/library', json={}).json['items'][0]
        self.assertEqual((item['kind'], item['stream']), ('audio', True))
        url = item['files'][0]['url']
        response = client.get(url)
        self.assertEqual((response.status_code, response.data), (200, data))
        response = client.get(url, headers={'Range': 'bytes=5000-9999'})
        self.assertEqual((response.status_code, response.data), (206, data[5000:10000]))
        self.assertEqual(response.headers['Content-Range'], 'bytes 5000-9999/30000')
        self.assertEqual(client.get(url, headers={'Range': 'bytes=40000-'}).status_code, 416)
        self.usenet.articles.clear()
        streaming._cache.clear()
        self.assertEqual(client.get(url).status_code, 502)

    def test_streamed_book_opens_in_reader(self):
        found = streaming.prepare(self.usenet.post([('story.txt', b'Once upon a time. ' * 500)]), {'.txt'}, self.update)
        _, client, folder = self._library(found)
        with patch.object(streaming, 'CACHE_DIR', folder.parent / '.cache'):
            item = client.post('/library', json={}).json['items'][0]
            page = client.get(f"/reader/{item['id']}/0/0")
        self.assertEqual(page.status_code, 200)
        self.assertIn('Once upon a time', page.json['text'])
        self.assertEqual(sorted(p.name for p in folder.iterdir()), [streaming.MANIFEST])

    def test_switches_to_an_identical_release_when_articles_vanish(self):
        data = os.urandom(PART * 40)
        first, second = self.usenet.post([('01.mp3', data)]), self.usenet.post([('copy.mp3', data)])
        found = streaming.prepare(first, {'.mp3'}, self.update)
        _, client, folder = self._library(found)
        (folder / (streaming.BACKUP % 1)).write_bytes(second)
        for key in [k for k in self.usenet.articles if k.startswith('0-2') and k.encode() in first]:
            del self.usenet.articles[key]
        streaming._cache.clear()
        url = client.post('/library', json={}).json['items'][0]['files'][0]['url']
        with patch.object(streaming, 'on_broken', lambda d: self.fail('should not repair')):
            self.assertEqual(client.get(url).data, data)
        self.usenet.fetched.clear()
        streaming._cache.clear()
        self.assertEqual(client.get(url).data, data)
        self.assertFalse([k for k in self.usenet.fetched if k.encode() in first])

    def test_reports_a_title_it_cannot_play_anymore(self):
        data = os.urandom(PART * 30)
        found = streaming.prepare(self.usenet.post([('01.mp3', data)]), {'.mp3'}, self.update)
        _, client, folder = self._library(found)
        # Same size, other content: must not be spliced into the running file.
        (folder / (streaming.BACKUP % 1)).write_bytes(self.usenet.post([('01.mp3', os.urandom(PART * 30))]))
        self.usenet.articles = {k: v for k, v in self.usenet.articles.items() if k.encode() not in
                                [x.encode() for x in found['volumes'][0]['ids']]}
        streaming._cache.clear()
        broken = []
        url = client.post('/library', json={}).json['items'][0]['files'][0]['url']
        with patch.object(streaming, 'on_broken', broken.append):
            self.assertEqual(client.get(url).status_code, 502)
        self.assertEqual(broken, [folder])

    @unittest.skipUnless(shutil.which('ffmpeg') and shutil.which('ffprobe'), 'ffmpeg is not installed')
    def test_chapters_of_a_streamed_audiobook(self):
        from werkzeug.serving import make_server
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            (tmp / 'meta.txt').write_text(';FFMETADATA1\n' + ''.join(
                f'[CHAPTER]\nTIMEBASE=1/1\nSTART={s}\nEND={s + 10}\ntitle=Part {s}\n' for s in (0, 10, 20)))
            subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', 'sine=duration=30', '-i', str(tmp / 'meta.txt'),
                            '-map_metadata', '1', '-c:a', 'aac', str(tmp / 'book.m4b')], check=True)
            data = (tmp / 'book.m4b').read_bytes()
        found = streaming.prepare(self.usenet.post([('book.m4b', data)]), {'.m4b'}, self.update)
        app, client, _ = self._library(found)
        server = make_server('127.0.0.1', 0, app, threaded=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        with patch.object(streaming, 'PROBE_BASE', f'http://127.0.0.1:{server.server_port}/stream-probe/'):
            item = client.post('/library', json={}).json['items'][0]
            track = client.get('/timeline/' + item['id']).json['tracks'][0]
        self.assertAlmostEqual(track['duration'], 30, delta=1)
        self.assertEqual([c['title'] for c in track['chapters']], ['Part 0', 'Part 10', 'Part 20'])
        # Kept with the title: a restart reads nothing from Usenet again.
        self.usenet.articles.clear()
        streaming._cache.clear()
        self.assertEqual(client.get('/timeline/' + item['id']).json['tracks'][0], track)


if __name__ == '__main__':
    unittest.main()
