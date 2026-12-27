"""Short outages, full provider accounts and idle connections must not break playback."""
import os
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import streaming
import torrentstream
from tests import test_streaming, test_torrentstream
from tests.test_streaming import PART


class UsenetRecoveryTests(unittest.TestCase):
    def setUp(self):
        test_streaming.StreamingTests.setUp(self)

    close_pools = test_streaming.StreamingTests.close_pools
    whole = test_streaming.StreamingTests.whole
    _library = test_streaming.StreamingTests._library

    def post(self, size=PART * 30):
        data = os.urandom(size)
        found = streaming.prepare(self.usenet.post([('01.mp3', data)]), {'.mp3'}, self.update)
        self.forget()
        return data, found

    def forget(self):
        time.sleep(.3)
        streaming._cache.clear()
        streaming._cached = 0

    def test_a_full_account_is_asked_again(self):
        data, found = self.post(5000)
        self.close_pools()
        real, refused = streaming.Connection, []

        def connect(server):
            if len(refused) < 2:
                refused.append(1)
                raise streaming.Busy('full')
            return real(server)

        with patch.object(streaming, 'Connection', connect), patch.object(streaming, 'BUSY_WAITS', (0, 0, 0)):
            self.assertEqual(self.whole(found), data)

    def test_refusals_are_told_apart(self):
        for reply, error in ((b'502 too many connections\r\n', streaming.Busy),
                             (b'502 Too many connections\r\n', streaming.Busy)):
            class Socket:
                def __init__(self):
                    self.blocks = [reply]

                def recv(self, size):
                    return self.blocks.pop(0)

                def close(self):
                    pass

            with patch.object(streaming, 'open_socket', lambda s: Socket()), self.assertRaises(error):
                streaming.Connection({})

    def test_long_idle_connections_are_not_reused(self):
        data, found = self.post(5000)
        pool = streaming.pools()[0]
        self.assertEqual(self.whole(found), data)
        for connection in pool.idle:
            connection.used -= streaming.IDLE_LIMIT + 1
        old = list(pool.idle)
        self.assertIsNone(pool.take())
        self.assertTrue(all(c.sock.fileno() == -1 for c in old))

    def test_a_short_outage_does_not_cut_a_running_stream(self):
        data, found = self.post()
        real, failures = streaming._download, []

        def download(message_id, streamed=False):
            if message_id == found['volumes'][0]['ids'][12] and len(failures) < 2:
                failures.append(1)
                raise streaming.StreamError('Usenet server not reachable')
            return real(message_id, streamed)

        with patch.object(streaming, '_download', download), patch.object(streaming, 'STREAM_WAITS', (0, 0)), \
                patch.object(streaming, 'READ_AHEAD', 0):
            self.assertEqual(self.whole(found), data)
        self.assertEqual(len(failures), 2)

    def test_read_ahead_is_queued_once_and_never_waits(self):
        submitted = []
        with patch.object(streaming._ahead, 'submit', lambda fn, i: submitted.append(i)):
            streaming._read_ahead(['a@b', 'c@d'])
            streaming._read_ahead(['a@b', 'c@d'])
        self.assertEqual(submitted, ['a@b', 'c@d'])
        streaming._queued.clear()
        with patch.object(streaming, 'article') as fetch, patch.dict(streaming._inflight, {'a@b': None}):
            streaming._prefetch('a@b')
        fetch.assert_not_called()

    def test_a_waiting_player_goes_before_read_ahead(self):
        slots, order = streaming.Slots(1), []

        def take(name, behind):
            streaming._background.active = behind
            with slots:
                order.append(name)

        with slots:
            threads = [threading.Thread(target=take, args=a) for a in (('ahead', True), ('player', False))]
            for thread in threads:
                thread.start()
                time.sleep(.05)
        for thread in threads:
            thread.join(5)
        self.assertEqual(order, ['player', 'ahead'])

    def test_an_outage_does_not_rule_out_a_backup(self):
        data, found = self.post(5000)
        _, _, folder = self._library(found)
        backup = folder / (streaming.BACKUP % 1)
        backup.write_bytes(b'nzb')
        with patch.object(streaming, 'prepare', side_effect=[streaming.StreamError('down'), {'files': []}]):
            self.assertIsNone(streaming._candidate(backup))
            self.assertEqual(streaming._candidate(backup), {'files': []})

    def test_pages_of_a_streamed_pdf_share_one_copy(self):
        try:
            import pymupdf
        except ImportError:
            self.skipTest('PyMuPDF is not installed')
        document = pymupdf.open()
        for n in range(3):
            document.new_page().insert_text((72, 72), f'page {n}')
        found = streaming.prepare(self.usenet.post([('story.pdf', document.tobytes())]), {'.pdf'}, self.update)
        _, client, folder = self._library(found)
        with patch.object(streaming, 'CACHE_DIR', folder.parent / '.cache'):
            item = client.post('/library', json={}).json['items'][0]
            with patch.object(pymupdf, 'open', wraps=pymupdf.open) as opened:
                for n in (0, 1, 2, 1):
                    self.assertEqual(client.get(f"/reader/{item['id']}/0/{n}?ocr=0").status_code, 200)
        self.assertEqual(opened.call_count, 1)


class TorrentRecoveryTests(unittest.TestCase):
    setUp = test_torrentstream.TorrentStreamTests.setUp

    def test_a_failed_poll_does_not_end_playback(self):
        states, polls = [0, 2, 0, 0], []

        def fake(action, **kw):
            if action == 'info':
                return {'content_path': str(self.root / 'book')}
            if action != 'pieces':
                return [] if action == 'files' else {'ok': True}
            polls.append(1)
            if len(polls) == 2:
                raise RuntimeError('busy')
            if len(polls) > 2:
                states[2] = states[3] = 2
            return states

        torrentstream._preferred.clear()
        with patch.object(torrentstream.qbt, 'request', side_effect=fake), patch.object(torrentstream, 'POLL', 0), \
                self.app.test_request_context():
            response = torrentstream.respond(self.value, self.value['files'][1])
            self.assertEqual(b''.join(response.response), b'0123456789')
            response.close()


if __name__ == '__main__':
    unittest.main()
