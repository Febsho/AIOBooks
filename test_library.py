import json
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch

from flask import Flask

import library


class LocalLibraryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.old_root = library.ROOT
        library.ROOT = self.root
        self.sessions = {'ok': {'until': time.time()+60, 'username': 'reader'}}
        self.app = Flask(__name__)
        library.install(self.app, self.sessions)
        self.client = self.app.test_client()

    def tearDown(self):
        library.ROOT = self.old_root
        self.temp.cleanup()

    def _login(self):
        self.client.set_cookie('sid', 'ok')

    def _book(self, name='Writer - Story [E-Book]', media='story.pdf', data=b'%PDF'):
        folder = self.root/name
        folder.mkdir()
        (folder/media).write_bytes(data)
        (folder/'metadata.json').write_text(json.dumps({
            'title': 'The Story', 'authors': ['A Writer'], 'language': 'en',
            'publishedYear': '2024'
        }))
        (folder/'cover.jpg').write_bytes(b'cover')
        return folder

    def test_requires_valid_session_for_catalog_and_media(self):
        self._book()
        self.assertEqual(self.client.post('/library', json={}).status_code, 401)
        self._login()
        item = self.client.post('/library', json={}).json['items'][0]
        self.sessions['ok']['until'] = time.time()-1
        self.assertEqual(self.client.get(item['files'][0]['url']).status_code, 401)

    def test_catalog_metadata_safe_cover_and_natural_order(self):
        self._book('Writer - Story 10 [E-Book]', '10.txt', b'10')
        self._book('Writer - Story 2 [E-Book]', '2.txt', b'2')
        (self.root/'Writer - Outside [E-Book]').symlink_to(self.root/'Writer - Story 2 [E-Book]', target_is_directory=True)
        self._login()
        result = self.client.post('/library', json={'kind': 'ebook'}).json['items']
        self.assertEqual([x['title'] for x in result], ['The Story', 'The Story'])
        self.assertEqual(result[0]['language'], 'en')
        self.assertEqual(result[0]['folder'], 'Writer - Story 10 [E-Book]')
        self.assertEqual(result[0]['files'][0]['ext'], 'txt')
        cover_response = self.client.get(result[0]['cover'])
        self.assertEqual(cover_response.data, b'cover')
        cover_response.close()

    def test_m4b_range_and_mime(self):
        self._book('Author - Audiobook', 'book.m4b', b'0123456789')
        self._login()
        item = self.client.post('/library', json={'kind': 'audio'}).json['items'][0]
        response = self.client.get(item['files'][0]['url'], headers={'Range':'bytes=2-5'})
        self.assertEqual(response.status_code, 206)
        self.assertEqual(response.data, b'2345')
        response.close()
        self.assertTrue(response.content_type.startswith('audio/mp4'))
        self.assertIn('no-store', response.headers['Cache-Control'])

    def test_txt_reader_and_no_arbitrary_path(self):
        self._book('Author - Notes [E-Book]', 'notes.txt', ('line\n'*1000).encode())
        self._login()
        item = self.client.post('/library', json={}).json['items'][0]
        url = '/reader/'+item['id']+'/0/1'
        result = self.client.get(url).json
        self.assertEqual(result['count'], 24)
        self.assertEqual(result['text'].splitlines()[0], 'line')
        self.assertEqual(result['image'], '')
        self.assertEqual(self.client.get('/media/'+'../etc/passwd/0').status_code, 404)
        self.assertEqual(self.client.get('/reader/'+item['id']+'/0/100').status_code, 404)

    def test_pdf_page_and_ocr_language(self):
        try:
            import pymupdf
        except ImportError:
            self.skipTest('PyMuPDF is installed by the application image')
        document = pymupdf.open()
        page = document.new_page()
        page.insert_text((72,72), 'Readable book page')
        pdf = document.tobytes()
        document.close()
        self._book('Writer - Document [E-Book]', 'document.pdf', pdf)
        self._login()
        item = self.client.post('/library', json={}).json['items'][0]
        result = self.client.get('/reader/'+item['id']+'/0/0').json
        self.assertEqual(result['count'], 1)
        self.assertIn('Readable book page', result['text'])
        self.assertTrue(result['image'].endswith('/image'))
        self.assertEqual(self.client.get(result['image']).mimetype, 'image/png')
        with patch.object(library, '_ocr', return_value='Recognized') as ocr:
            result = self.client.get('/reader/'+item['id']+'/0/0?ocr=1&lang=ja').json
            self.assertEqual(result['text'], 'Recognized')
            ocr.assert_called_once()
            self.assertTrue(ocr.call_args.args[1] == 'ja')

    def test_file_index_ignores_metadata_and_cover(self):
        folder = self._book('Author - Album', 'track 10.mp3', b'10')
        (folder/'track 2.mp3').write_bytes(b'2')
        self._login()
        item = self.client.post('/library', json={}).json['items'][0]
        self.assertEqual([f['name'] for f in item['files']], ['track 2.mp3', 'track 10.mp3'])
        response = self.client.get(item['files'][0]['url'])
        self.assertEqual(response.data, b'2')
        response.close()


if __name__ == '__main__':
    unittest.main()
