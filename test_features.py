import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from flask import Flask
import catalog
import connections
import ratings


class Connections(unittest.TestCase):
    def setUp(self):
        app = Flask(__name__)
        connections.install(app)
        self.client = app.test_client()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        cfg = patch.object(connections, 'cfg', Path(folder.name)/'connections.json')
        cfg.start()
        self.addCleanup(cfg.stop)

    def test_hydra(self):
        with patch('connections.fetch', return_value=b'<rss><channel/></rss>') as fetch:
            result = self.client.post('/connections', json=dict(
                action='save', type='hydra', name='Hydra', url='https://example.org/hydra/', key='secret'))
            self.assertEqual(result.status_code, 200)
            self.assertIn('/hydra/api?', fetch.call_args.args[0])
        with patch('connections.sabservers', side_effect=ValueError), patch('providers.indexers', side_effect=ValueError):
            data = self.client.post('/connections', json={}).json
            self.assertEqual(len(data['warnings']), 2)
            self.assertNotIn('secret', str(data))
            self.assertEqual(data['sources'][0]['type'], 'hydra')

    def test_prowlarr(self):
        src = dict(type='prowlarr', name='P', url='https://example.org', key='secret')
        with patch('connections.fetch', side_effect=[
            b'[{"id":2,"enable":true,"protocol":"torrent"},{"id":5,"enable":true,"protocol":"usenet"}]',
            b'[{"title":"Test","downloadUrl":"/download","size":17}]'
        ]) as fetch:
            row, = connections.direct(src, 'Test', 'comic')
            self.assertEqual(row['size'], 17)
            url = fetch.call_args.args[0]
            self.assertIn('indexerIds=5', url)
            self.assertNotIn('indexerIds=2', url)
            self.assertIn('categories=7030', url)
            self.assertNotIn('secret', url)

    @patch.dict(os.environ, INDEXER_ORIGINS='http://hydra:5076')
    def test_local_scope(self):
        self.assertTrue(connections.trusted('http://hydra:5076/api'))
        self.assertFalse(connections.trusted('http://hydra:5077/api'))
        with self.assertRaises(ValueError):
            connections.download_link({'url':'https://example.org'}, 'http://hydra:5076/api')


class Discovery(unittest.TestCase):
    def test_cache(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(catalog, '_directory', Path(folder)), \
                patch.object(catalog, '_daily', {}), patch.object(catalog, '_pending', {}), \
                patch.object(catalog, '_shelves', return_value=[('Shelf',[{'id':'one'}])]) as build:
            catalog.shelves('comic','global')[0][1].clear()
            catalog._daily.clear()
            self.assertEqual(catalog.shelves('comic','global')[0][1][0]['id'], 'one')
            build.assert_called_once()
            catalog._daily['comic']=(-1,catalog._daily['comic'][1])
            catalog._pending.clear()
            build.return_value=[]
            self.assertTrue(catalog.shelves('comic','global'))
            self.assertIsInstance(catalog._pending['comic'][0].exception(),RuntimeError)

    def test_exact_title_first(self):
        with patch('catalog.apple',return_value=[dict(title=t,author='A') for t in ('Dune II','Dune')]):
            self.assertEqual(catalog.search('Dune','audio','global')[0]['title'],'Dune')

    def test_ambiguous_audio(self):
        product=dict(title='Dune',authors=[dict(name='Frank Herbert')],release_date='2020',asin='1234567890')
        with patch('ratings.request_json',return_value=dict(products=[product,product])):
            self.assertFalse(ratings._audible_cached('Dune','Frank Herbert','2020','com',-1,True))
        with patch('ratings.request_json',return_value=dict(products=[product])):
            self.assertEqual(ratings._audible_cached('Dune','Frank Herbert','2020','com',-2,True)['asin'],product['asin'])

    def test_import_metadata(self):
        import app
        book=dict(kind='audio',title='Dune',author='Frank Herbert',year=2020,subjects=['Science Fiction'])
        with patch.object(ratings,'audio_metadata',side_effect=TimeoutError):
            data=app.import_metadata(book,'de')
            self.assertEqual(data['publishedYear'],'2020')
            self.assertEqual(data['language'],'de')
            self.assertEqual(data['authors'],['Frank Herbert'])
            self.assertNotIn('asin',data)


class Manga(unittest.TestCase):
    def test_anilist(self):
        import manga
        row=manga.document(dict(id=1,title=dict(english='Monster',native='モンスター'),
            staff=dict(edges=[dict(role='Story & Art',node=dict(name=dict(full='Naoki Urasawa')))]),
            startDate=dict(year=1994),coverImage=dict(large='https://example.org/1.jpg'),
            stats=dict(scoreDistribution=[dict(amount=10)]),averageScore=90,volumes=18))
        self.assertEqual(row['rating']['average'],4.5)
        self.assertEqual(row['author'],'Naoki Urasawa')
        self.assertEqual(row['metadata']['Bände'],18)
        self.assertIn('モンスター',row['aliases'])

    def test_jikan_fallback(self):
        import manga
        sample=dict(mal_id=1,title='Monster',authors=[dict(name='Urasawa, Naoki')],
                    published={'prop':{'from':{'year':1994}}},images={'jpg':{}},score=9,scored_by=10)
        with patch.object(manga,'_cache',{}),patch.object(manga,'_retry',{}), \
                patch('manga.requests.post',side_effect=manga.requests.Timeout),patch('manga.requests.get') as get:
            get.return_value.json.return_value=dict(data=[sample])
            row,=catalog.search('Monster','manga','global')
            self.assertEqual(row['metadataSource'],'MyAnimeList')
            self.assertEqual(row['author'],'Naoki Urasawa')

    def test_volume(self):
        import app,manga,matching
        book=manga.starter('Naruto')[0]
        self.assertEqual(app.source_kind(book),'comic')
        release='Naruto Manga Vol. 02.cbz'
        self.assertEqual(matching.match({'title':release},book)['status'],'edition')
        self.assertEqual(app.manga_edition(book,release)['title'],'Naruto · Band 2')
