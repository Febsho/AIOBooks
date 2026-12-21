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
        inline=self.client.get('/reader/'+item['id']+'/0/0?inline=1').json
        self.assertTrue(inline['image'].startswith('data:image/jpeg;base64,/9j/'))
        self.assertIn('Readable book page', result['text'])
        self.assertTrue(result['image'].endswith('/image'))
        self.assertEqual(self.client.get(result['image']).mimetype, 'image/png')
        with patch.object(library, '_ocr', return_value='Recognized') as ocr:
            result = self.client.get('/reader/'+item['id']+'/0/0?ocr=1&lang=ja').json
            self.assertEqual(result['text'], 'Recognized')
            ocr.assert_called_once()
            self.assertTrue(ocr.call_args.args[1] == 'ja')

    def test_server_voice_requires_login_and_returns_audio(self):
        self.assertEqual(self.client.post('/speech', json={'text': 'Hallo'}).status_code, 401)
        self._login()
        with patch('subprocess.run') as run:
            run.return_value.stdout = b'RIFFwave'
            response = self.client.post('/speech', json={'text': 'Hallo', 'lang': 'de', 'rate': 1})
        self.assertEqual((response.status_code, response.mimetype), (200, 'audio/wav'))
        self.assertIn('de', run.call_args.args[0])
        self.assertEqual(self.client.post('/speech', json={'text': ''}).status_code, 400)

    def test_file_index_ignores_metadata_and_cover(self):
        folder = self._book('Author - Album', 'track 10.mp3', b'10')
        (folder/'track 2.mp3').write_bytes(b'2')
        self._login()
        item = self.client.post('/library', json={}).json['items'][0]
        self.assertEqual([f['name'] for f in item['files']], ['track 2.mp3', 'track 10.mp3'])
        response = self.client.get(item['files'][0]['url'])
        self.assertEqual(response.data, b'2')
        response.close()


    def test_metadata_patch_preserves_unedited_fields_and_rejects_unknowns(self):
        folder=self._book()
        self._login()
        item=self.client.post('/library',json={}).json['items'][0]
        path='/library/'+item['id']+'/metadata'
        result=self.client.post(path,json={'action':'save','changes':{'genres':'Mystery, Fantasy','series':'Series A','pages':'116'}})
        self.assertEqual(result.status_code,200)
        saved=json.loads((folder/'metadata.json').read_text())
        self.assertEqual(saved['authors'],['A Writer'])
        self.assertEqual(saved['genres'],['Mystery','Fantasy'])
        self.assertEqual(self.client.post('/library',json={}).json['items'][0]['facets']['series'],'Series A')
        self.assertEqual(self.client.post(path,json={'action':'save','changes':{'path':'test'}}).status_code,400)
        self.assertEqual(self.client.post(path,json={'action':'save','changes':{},'cover':'https://example.org/x'}).status_code,400)
        self.sessions['ok']['until']=0
        self.assertEqual(self.client.post(path,json={'action':'read'}).status_code,401)

    def test_audible_metadata_and_cover(self):
        folder=self._book()
        self._login()
        item=self.client.post('/library',json={}).json['items'][0]
        path='/library/'+item['id']+'/metadata'
        url='https://example.org/cover.jpg'
        source={'title':'Story','authors':[{'name':'A Writer'}],'product_images':{'500':url},
                'category_ladders':[{'ladder':[{'name':'Fantasy'},{'name':'Fantasy'},{'name':'Mystery'}]}]}
        with patch('ratings.request_json',return_value={'products':[source]}):
            match=self.client.post(path,json={'action':'lookup','provider':'Audible','query':'Story'}).json['rows'][0]
            self.assertEqual(match['values']['genres'],'Fantasy, Mystery')
        with patch('connections.fetch',return_value=b'\xff\xd8\xffnew'):
            self.assertEqual(self.client.post(path,json={'action':'save','changes':{},'cover':match['cover']}).status_code,200)
        self.assertEqual((folder/'cover.jpg').read_bytes(),b'\xff\xd8\xffnew')

    def test_audio_timeline_embedded_chapters_and_cache(self):
        self._book('A - Story','file.m4b',b'media')
        self._login()
        item=self.client.post('/library',json={}).json['items'][0]
        path='/timeline/'+item['id']
        with patch('subprocess.check_output',return_value=b'{"format":{"duration":"30"},"chapters":[{"start_time":"10","tags":{"title":"Two"}}]}') as probe:
            track=self.client.get(path).json['tracks'][0]
            self.assertEqual([x['start'] for x in track['chapters']],[0,10])
            self.assertEqual(track['duration'],30)
            self.client.get(path)
            probe.assert_called_once()
        self.sessions['ok']['until']=0
        self.assertEqual(self.client.get(path).status_code,401)


if __name__ == '__main__':
    unittest.main()
