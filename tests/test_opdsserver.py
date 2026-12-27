"""Outside readers open the library over OPDS with the account's password."""
import base64
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch

from flask import Flask

import library
import opdsserver
import server


class Limits:
    def allow(self, *args):
        return True

    def passed(self, *args):
        pass


def basic(password):
    return {'Authorization': 'Basic ' + base64.b64encode(b'reader:' + password.encode()).decode()}


class OpdsServerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        folder = Path(self.temp.name, 'Ada - Engines [E-Book]')
        folder.mkdir()
        (folder / 'engines.epub').write_bytes(b'book')
        app = Flask(__name__)
        library.install(app, {})
        opdsserver.install(app, Limits())
        self.client = app.test_client()
        opdsserver._known.clear()
        users = {'reader': {'password': 'x', 'id': 'reader'}}
        for target, value in ((library, ('ROOT', Path(self.temp.name))),
                              (server, ('users', lambda: users)),
                              (server, ('password_matches', lambda row, password: password == 'secret')),
                              (opdsserver.profiles, ('visible', lambda directory, *a: True))):
            patcher = patch.object(target, *value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def test_password_is_required(self):
        for headers in ({}, basic('wrong')):
            response = self.client.get('/opds', headers=headers)
            self.assertEqual(response.status_code, 401)
            self.assertIn('Basic', response.headers['WWW-Authenticate'])

    def test_books_are_listed_and_downloaded(self):
        feed = ET.fromstring(self.client.get('/opds/kind/ebook', headers=basic('secret')).data)
        ns = {'a': opdsserver.ATOM}
        self.assertEqual([e.findtext('a:title', namespaces=ns) for e in feed.findall('a:entry', ns)], ['Engines'])
        link = next(x for x in feed.find('a:entry', ns).findall('a:link', ns) if x.get('type') == 'application/epub+zip')
        with self.client.get(link.get('href'), headers=basic('secret')) as response:
            self.assertEqual(response.data, b'book')
            self.assertIn('engines.epub', response.headers['Content-Disposition'])

    def test_search(self):
        for query, count in (('engi', 1), ('nothing', 0)):
            feed = ET.fromstring(self.client.get('/opds/search?q=' + query, headers=basic('secret')).data)
            self.assertEqual(len(feed.findall('{%s}entry' % opdsserver.ATOM)), count)


if __name__ == '__main__':
    unittest.main()
