import base64
import io
import json
import os
import tempfile
import threading
import time
import unittest
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest.mock import patch

import app
import chapters
import connections
import opds

ATOM = 'xmlns="http://www.w3.org/2005/Atom"'
NAV = 'application/atom+xml;profile=opds-catalog;kind=acquisition'
GET = 'http://opds-spec.org/acquisition/open-access'
LOGIN = 'Basic ' + base64.b64encode(b'reader:secret').decode()
CBZ = b'PK\x03\x04' + b'x' * 100


def feed(*entries, links=''):
    return f'<feed {ATOM}><title>Home Komga</title>{links}{"".join(entries)}</feed>'.encode()


def entry(title, href, kind=NAV, rel='subsection'):
    return f'<entry><title>{title}</title><link rel="{rel}" type="{kind}" href="{href}"/></entry>'


def book(title, number):
    return entry(title, f'http://wrong-host.invalid/file/{number}', 'application/vnd.comicbook+zip', GET)


PAGES = {
    '/opds/v1.2/catalog': feed(links='<link rel="search" type="application/opensearchdescription+xml" href="search"/>'),
    '/opds/v1.2/search': (b'<OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/">'
                          b'<Url type="application/atom+xml" template="/opds/v1.2/series?search={searchTerms}"/></OpenSearchDescription>'),
    '/opds/v1.2/series?search=Berserk': feed(entry('Berserk', 'series/1'), entry('Berserk of Gluttony', 'series/2')),
    '/opds/v1.2/series/1': feed(book('Berserk v02', 2), links='<link rel="next" href="/opds/v1.2/series/1?page=1"/>'),
    '/opds/v1.2/series/1?page=1': feed(book('Berserk - Chapter 10', 10), book('Berserk v01', 1)),
}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get('Authorization') != LOGIN:
            self.send_response(401)
            self.end_headers()
            return
        body = CBZ if self.path.startswith('/file/') else PAGES.get(self.path)
        self.send_response(200 if body else 404)
        self.send_header('Content-Length', str(len(body or b'')))
        self.end_headers()
        self.wfile.write(body or b'')

    def log_message(self, *args):
        pass


class CatalogTests(unittest.TestCase):
    def setUp(self):
        server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.origin = f'http://127.0.0.1:{server.server_port}'
        self.url = self.origin + '/opds/v1.2/catalog'
        for patcher in (patch.dict(os.environ, SOURCE_ORIGINS=self.origin), patch.object(chapters, '_cache', {})):
            patcher.start()
            self.addCleanup(patcher.stop)

    def test_home_server_must_be_allowed_first(self):
        with patch.dict(os.environ, SOURCE_ORIGINS=''):
            with self.assertRaisesRegex(ValueError, 'SOURCE_ORIGINS'):
                chapters.link(self.url, 'reader', 'secret')

    def test_sign_in_is_asked_for(self):
        with self.assertRaises(connections.Unauthorized):
            chapters.link(self.url)

    def test_books_of_the_series_are_listed_and_downloaded(self):
        kind, source = chapters.link(self.url, 'reader', 'secret')
        self.assertEqual((kind, source['name']), ('entry', 'OPDS · Home Komga'))
        source['id'] = 'abc'
        rows, more = chapters.feed(source, dict(id='m', kind='manga', title='Berserk'), 'en', 0)
        self.assertEqual([(r[0], r[1]) for r in rows],
                         [('10', 'Berserk - Chapter 10'), ('Special', 'Vol. 01 · Berserk v01'),
                          ('Special', 'Vol. 02 · Berserk v02')])
        self.assertFalse(more)
        with tempfile.TemporaryDirectory() as folder, patch('connections.read', lambda: dict(aidoku=[source])):
            chapters.download(rows[0][-1], Path(folder), lambda *a: None)
            self.assertEqual((Path(folder) / 'chapter.cbz').read_bytes(), CBZ)

    def test_sign_in_never_reaches_the_browser(self):
        client = app.app.test_client()
        client.set_cookie('sid', 'demo')
        saved = {}
        user = dict(until=time.time() + 50, username='a', token='')
        with patch.dict(app.sessions, demo=user), patch('connections.read', lambda: dict(saved)), \
                patch('connections.save', saved.update):
            asked = client.post('/sources', json=dict(action='link', url=self.url)).json
            self.assertTrue(asked['login'])
            reply = client.post('/sources', json=dict(action='link', url=self.url, username='reader', password='secret'))
        self.assertEqual(reply.json['added'], 'OPDS · Home Komga')
        self.assertNotIn(LOGIN.split()[1], reply.get_data(as_text=True))
        self.assertNotIn('/opds/', reply.get_data(as_text=True))
        self.assertEqual(saved['aidoku'][0]['auth'], LOGIN)


def package(key):
    out = io.BytesIO()
    with zipfile.ZipFile(out, 'w') as archive:
        archive.writestr('Payload/source.json', json.dumps(dict(info=dict(id=key, name='Demo', languages=['en']))))
    return out.getvalue()


class NumberTests(unittest.TestCase):
    def test_number_is_taken_from_the_file_name(self):
        root = opds.ET.fromstring(feed(entry('Berserk', '/download/Berserk%20c010.cbz', 'application/x-cbz', GET)))
        self.assertEqual([x[0] for x in opds._entries('https://example.org/opds', root)], ['Berserk c010'])


class PackageTests(unittest.TestCase):
    def test_a_package_is_installed_only_after_confirmation(self):
        client = app.app.test_client()
        client.set_cookie('sid', 'demo')
        saved = {}
        user = dict(until=time.time() + 50, username='a', token='')
        url = 'https://example.org/en.demo.aix'
        with patch.dict(app.sessions, demo=user), patch('connections.read', lambda: dict(saved)), \
                patch('connections.save', saved.update), patch('chapters.public_bytes', return_value=package('en.demo')), \
                patch('aidoku_runtime.install_data') as install:
            asked = client.post('/sources', json=dict(action='link', url=url)).json['confirm']
            install.assert_not_called()
            self.assertEqual((asked['id'], asked['host']), ('en.demo', 'example.org'))
            wrong = client.post('/sources', json=dict(action='link', url=url, confirm='other')).json
            self.assertIn('confirm', wrong)
            done = client.post('/sources', json=dict(action='link', url=url, confirm=asked['token'])).json
            self.assertEqual((done['added'], done['index']), ('Demo · en.demo', ''))
            install.assert_called_once()

    def test_a_broken_package_is_refused(self):
        with patch('chapters.public_bytes', return_value=b'not a zip'), self.assertRaises(ValueError):
            chapters.link('https://example.org/en.demo.aix')


if __name__ == '__main__':
    unittest.main()
