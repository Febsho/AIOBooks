"""The NNTP reader keeps what arrived after a status line."""
import unittest

import streaming


class Socket:
    def __init__(self, *blocks):
        self.blocks = list(blocks)
        self.sent = b''

    def sendall(self, data):
        self.sent += data

    def recv(self, size):
        return self.blocks.pop(0) if self.blocks else b''


def connection(*blocks):
    conn = object.__new__(streaming.Connection)
    conn.sock, conn.buffer = Socket(*blocks), bytearray()
    return conn


class NntpTests(unittest.TestCase):
    def test_article_arriving_with_its_status_line(self):
        conn = connection(b'222 0 <a@b>\r\nfirst\r\n..dot\r\n.\r\n')
        self.assertEqual(conn.body('a@b'), b'first\r\n.dot')

    def test_article_in_pieces(self):
        conn = connection(b'222 0 <a@b>\r', b'\nfir', b'st\r\n.\r', b'\n')
        self.assertEqual(conn.body('a@b'), b'first')

    def test_closed_connection(self):
        with self.assertRaises(OSError):
            connection(b'222 half').body('a@b')


class FailoverTests(unittest.TestCase):
    def test_a_server_that_was_down_is_asked_last(self):
        asked = []

        class Pool:
            def __init__(self, name, down_until):
                self.server, self.down_until = dict(name=name), down_until

            def run(self, action):
                asked.append(self.server['name'])
                raise streaming.Missing('gone')

        original = streaming.pools
        streaming.pools = lambda: [Pool('primary', float('inf')), Pool('backup', 0)]
        try:
            with self.assertRaises(streaming.Missing):
                streaming._download('a@b')
        finally:
            streaming.pools = original
        self.assertEqual(asked, ['backup', 'primary'])


if __name__ == '__main__':
    unittest.main()
