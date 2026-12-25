import tempfile
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

import connections
import qbt
import seeding


class QBittorrentTests(unittest.TestCase):
    def call(self, action, **data):
        session = MagicMock()
        session.post.return_value = MagicMock(ok=True, text='')
        with patch.object(qbt, '_session', return_value=(session, 'http://qbt')):
            qbt.request(action, **data)
        return session.post.call_args.args[0]

    def test_pause_and_resume_use_the_names_of_qbittorrent_5(self):
        self.assertTrue(self.call('pause', hash='a').endswith('/torrents/stop'))
        self.assertTrue(self.call('resume', hash='a').endswith('/torrents/start'))

    def test_unfinished_torrents_do_not_count_as_completed(self):
        row = dict(hash='a', name='n', state='downloading', progress=.1, size=1,
                   dlspeed=0, upspeed=0, uploaded=5, completion_on=-1)
        session = MagicMock()
        session.get.return_value.json.return_value = [row]
        with patch.object(qbt, '_session', return_value=(session, 'http://qbt')):
            self.assertEqual(qbt.request('list')[0]['completion_on'], 0)
        with tempfile.TemporaryDirectory() as folder, \
                patch.object(seeding, 'DB', Path(folder) / 'seeding.sqlite3'), \
                patch.object(qbt, 'request', return_value=[row]):
            seeding._poll()
            with patch.object(seeding, 'MINIMUM', 10):
                self.assertEqual(seeding.remaining('a'), 10)
            db = seeding._db()
            self.assertEqual(db.execute('SELECT COUNT(*) FROM torrents').fetchone()[0], 0)
            db.close()


class ProwlarrTests(unittest.TestCase):
    def test_a_missing_protocol_is_not_an_error(self):
        source = dict(type='prowlarr', name='P', url='http://prowlarr:9696', key='k')
        connections._enabled.clear()
        with patch.object(connections, 'prowlarr',
                          return_value=[dict(id=1, enable=True, protocol='torrent')]) as ask:
            self.assertEqual(list(connections.direct(source, 'Dune', 'audio')), [])
        # Only the indexer list was fetched; an empty list of ids would search every indexer.
        self.assertEqual(ask.call_count, 1)
        connections._enabled.clear()


if __name__ == '__main__':
    unittest.main()
