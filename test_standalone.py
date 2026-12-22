import base64
import tempfile
import unittest
import zlib
from pathlib import Path
from unittest.mock import patch

import downloader
import server
import streaming


class Update:
    def __call__(self, percent, detail):
        pass

    def check(self):
        pass


class AccountsTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        root = Path(self.dir.name)
        for name in ('SETTINGS', 'USERS'):
            patcher = patch.object(server, name, root / (name + '.json'))
            patcher.start()
            self.addCleanup(patcher.stop)
        self.addCleanup(self.dir.cleanup)

    def test_password_is_hashed_and_checked(self):
        server.add_user('admin', 'long enough')
        self.assertNotIn('long enough', server.USERS.read_text())
        self.assertTrue(server.check('admin', 'long enough'))
        self.assertFalse(server.check('admin', 'wrong password'))
        with self.assertRaises(ValueError):
            server.add_user('Admin', 'long enough')

    def test_reserved_download_folders_are_refused(self):
        for folder in ('relative', '/', '/local/x', '/settings', '/tmp/../local'):
            with self.assertRaises(ValueError):
                server._folder(folder)


class DownloaderTests(unittest.TestCase):
    def test_articles_are_joined_in_order(self):
        book = b'%PDF-' + bytes(range(256)) * 20
        parts = {'a@x': (book[:3000], 0), 'b@x': (book[3000:], 3000)}
        nzb = ('<nzb><file subject="book.pdf"><segments><segment number="1">a@x</segment>'
               '<segment number="2">b@x</segment></segments></file></nzb>').encode()
        fake = lambda m: (parts[m][0], parts[m][1], len(book), '../book.pdf')
        with tempfile.TemporaryDirectory() as work, tempfile.TemporaryDirectory() as dest, \
                patch.object(streaming, '_download', fake), patch.object(streaming, 'pools'), \
                patch.object(server, 'download_dir', lambda: Path(work)):
            downloader.download(nzb, Path(dest), {'.pdf'}, Update())
            files = list(Path(dest).iterdir())
            self.assertEqual([f.name for f in files], ['00000 book.pdf'])
            self.assertEqual(files[0].read_bytes(), book)
            self.assertEqual(list(Path(work).iterdir()), [])


if __name__ == '__main__':
    unittest.main()
