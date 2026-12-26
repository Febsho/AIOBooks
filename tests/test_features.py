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
    @patch('storecharts.snapshot',return_value={})
    def test_cache(self,charts):
        with tempfile.TemporaryDirectory() as folder, patch.object(catalog, '_directory', Path(folder)), \
                patch.object(catalog, '_daily', {}), patch.object(catalog, '_pending', {}), \
                patch.object(catalog, '_shelves', return_value=[('Shelf',[{'id':'one'}])]) as build:
            catalog.shelves('comic','global')[0][1].clear()
            catalog._pending['comic'][0].result(timeout=3)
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
        self.assertEqual(row['metadata']['Volumes'],18)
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
        self.assertEqual(app.manga_edition(book,release)['title'],'Naruto · Volume 2')


class Chapters(unittest.TestCase):
    def test_comic_filter(self):
        for subjects in (['Fiction'],['Graphic novels','Literary criticism'],['Manga','Comics']):
            self.assertFalse(catalog.comic_subject(dict(subject=subjects)))
        self.assertTrue(catalog.comic_subject(dict(subject=['Comic books, strips, etc.'])))
        self.assertFalse(catalog.comic_subject(dict(title='How to draw Batman',subject=['Graphic novels'])))

    def test_aidoku_index(self):
        import chapters
        raw=b'{"sources":[{"id":"multi.mangadex","name":"MangaDex","downloadURL":"sources/multi.mangadex-v1.aix"},{"id":"unknown","name":"Unknown","downloadURL":"sources/unknown-v1.aix"},{"id":"multi.cubari","name":"Cubari","downloadURL":"sources/multi.cubari-v1.aix"}]}'
        with patch.object(chapters,'_cache',{}), patch('chapters.public_bytes',return_value=raw):
            self.assertEqual(set(chapters.SUPPORTED).issubset(chapters.index('https://example.org/index.json')),True)
            self.assertIn('unknown',chapters.index('https://example.org/index.json'))

    def test_pasted_links_are_recognised(self):
        import chapters,json
        series=dict(title='Story',chapters={'1':dict(groups={'A':['https://x/1.jpg']})})
        with patch.object(chapters,'_cache',{}),patch('chapters.public_bytes',return_value=json.dumps(series).encode()) as fetch:
            kind,entry=chapters.link('https://github.com/me/repo/blob/main/story.json')
            self.assertEqual((kind,entry['adapter'],entry['name']),('entry','multi.cubari','Cubari · Story'))
            self.assertEqual(fetch.call_args.args[0],'https://raw.githubusercontent.com/me/repo/main/story.json')
            # "raw/me/repo/main/other.json" behind a reader link
            kind,entry=chapters.link('https://cubari.moe/read/gist/cmF3L21lL3JlcG8vbWFpbi9vdGhlci5qc29u/')
            self.assertEqual(entry['series'],'https://raw.githubusercontent.com/me/repo/main/other.json')
        with patch('chapters.public_bytes',return_value=b'{"sources":[]}'):
            self.assertEqual(chapters.link('example.org/index.json'),('list','https://example.org/index.json'))
        self.assertEqual(chapters.link('example.org/sources'),('list','https://example.org/sources/index.min.json'))
        self.assertEqual(chapters.link('aidoku://addSourceList?url=https://example.org/a.json')[0],'list')
        with patch('chapters.public_bytes',return_value=b'[{"pkg":"x"}]'),self.assertRaisesRegex(ValueError,'Mihon'):
            chapters.link('https://example.org/index.min.json')
        for bad in ('http://example.org/a.json','https://mangadex.org/user/x',''):
            with self.assertRaises(ValueError):chapters.link(bad)

    def test_mangadex_title_link_serves_only_that_series(self):
        import chapters
        series='11111111-2222-3333-4444-555555555555'
        manga=dict(data=dict(attributes=dict(title={'en':'Story'},altTitles=[{'ja':'物語'}])))
        with patch('chapters.dex',return_value=manga):
            kind,entry=chapters.link('https://mangadex.org/title/'+series+'/story')
        self.assertEqual((kind,entry['series'],entry['name']),('entry',series,'MangaDex · Story'))
        with patch.object(chapters,'_cache',{}),patch('chapters.dex',return_value=dict(data=[],total=0)) as dex:
            self.assertEqual(chapters.feed(entry,dict(id='x',title='Other'),'en',0),([],False))
            dex.assert_not_called()
            chapters.feed(entry,dict(id='x',title='Story'),'en',0)
            self.assertEqual(dex.call_args.args[0],'/manga/'+series+'/feed')

    def test_adding_a_link_over_the_api(self):
        import app,time
        client=app.app.test_client()
        client.set_cookie('sid','demo')
        saved={}
        user=dict(until=time.time()+50,username='a',token='')
        entry=dict(adapter='multi.mangadex',index='',name='MangaDex')
        with patch.dict(app.sessions,demo=user),patch('connections.read',lambda:dict(saved)),                 patch('connections.save',saved.update),patch('chapters.link',return_value=('entry',entry)):
            for path in ('/sources','/aidoku'):
                reply=client.post(path,json=dict(action='link',url='mangadex.org')).json
                self.assertEqual((reply['added'],len(reply['entries'])),('MangaDex',1))

    def test_cubari_archive(self):
        import chapters,zipfile
        data=dict(title='Naruto',chapters={'10':dict(groups={'A':['https://x/1']}),
            '2':dict(groups={'A':['https://x/2','https://x/3']})})
        with patch('chapters.cubari',return_value=data):
            rows,more=chapters.feed(dict(adapter='multi.cubari',series='https://x'),dict(title='Naruto'),'de',0)
            self.assertFalse(more)
            self.assertEqual(rows[0][0],'2')
        with tempfile.TemporaryDirectory() as folder,patch('chapters.public_bytes',side_effect=[b'\xff\xd8\xff1',b'\xff\xd8\xff2']):
            chapters.download(rows[0][-1],Path(folder),lambda *args:None)
            with zipfile.ZipFile(Path(folder)/'chapter.cbz') as z:
                self.assertEqual(z.namelist(),['0001.jpg','0002.jpg'])
                self.assertTrue(z.read('0002.jpg').endswith(b'2'))

    def test_cancel_before_page(self):
        import chapters,providers
        def cancel(*args):raise providers.Cancelled()
        with tempfile.TemporaryDirectory() as folder,patch('chapters.public_bytes') as fetch:
            with self.assertRaises(providers.Cancelled):
                chapters.download(('cubari',['https://x/1']),Path(folder),cancel)
            fetch.assert_not_called()

    def test_chapter_ticket(self):
        import app,time
        from types import SimpleNamespace
        client=app.app.test_client()
        client.set_cookie('sid','demo')
        book=dict(id='AniList:1',kind='manga',title='Monster',author='Naoki Urasawa')
        user=dict(catalog={book['id']:book},results={},until=time.time()+50,token='demo')
        cfg=dict(aidoku=[dict(name='MangaDex',adapter='multi.mangadex')])
        with patch.dict(app.sessions,demo=user),patch('connections.read',return_value=cfg), \
                patch('chapters.feed',return_value=([('3.5','Test','de',20,('dex','abc'))],False)), \
                patch('app.worker.submit') as submit,patch('shutil.disk_usage',return_value=SimpleNamespace(free=2**40)), \
                patch.object(app,'jobs',{}):
            row=client.post('/chapters',json=dict(id=book['id'],lang='de')).json['rows'][0]
            self.assertEqual(client.post('/download',json=dict(id=row['id'],catalogId='other')).status_code,409)
            body=dict(id=row['id'],catalogId=book['id'])
            review=client.post('/download/review',json=body)
            submit.assert_not_called()
            result=client.post('/download',json=dict(body,reviewId=review.json['reviewId']))
            self.assertEqual(result.status_code,200)
            self.assertIn('Chapter 3.5 [DE]',submit.call_args.args[3]['title'])

    def test_versions_get_their_own_numbers(self):
        import app
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder)
            real=app.Path
            def path(*parts):return root.joinpath(*parts[1:]) if parts[0]=='/local' else real(*parts)
            with patch.object(app,'Path',path),patch.object(app,'VERSIONS',root/'v.json'),patch.object(app,'jobs',{}) as jobs:
                self.assertEqual(app.free_version('A - B'),'A - B')
                (root/'A - B').mkdir()
                self.assertEqual(app.free_version('A - B',True),'A - B (Version 2)')
                self.assertEqual(app.free_version('A - B (Version 2)'),'A - B (Version 3)')
                jobs['x']=dict(title='A - B (Version 3)',active=True)
                self.assertEqual(app.free_version('A - B',True),'A - B (Version 4)')

    def test_download_of_an_owned_title_needs_another(self):
        import app,time
        from types import SimpleNamespace
        client=app.app.test_client()
        client.set_cookie('sid','demo')
        book=dict(id='AniList:1',kind='manga',title='Monster',author='Naoki Urasawa')
        user=dict(catalog={book['id']:book},results={},until=time.time()+50,token='demo')
        owned=[dict(title='Monster · Chapter 3.5 [DE]',author='Naoki Urasawa')]
        real=app.Path
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder)
            def path(*parts):return root.joinpath(*parts[1:]) if parts[0]=='/local' else real(*parts)
            with patch.dict(app.sessions,demo=user),patch('connections.read',return_value=dict(aidoku=[dict(name='MangaDex',adapter='multi.mangadex')])), \
                    patch('chapters.feed',return_value=([('3.5','','de',20,('dex','abc'))],False)), \
                    patch('app.worker.submit') as submit,patch('shutil.disk_usage',return_value=SimpleNamespace(free=2**40)), \
                    patch.object(app,'jobs',{}),patch.object(app,'Path',path),patch.object(app,'VERSIONS',root/'v.json'), \
                    patch.object(app.library,'_library_items',return_value=owned),patch.object(app,'persist'), \
                    patch.object(app.profiles,'visible',return_value=True):
                row=client.post('/chapters',json=dict(id=book['id'],lang='de')).json['rows'][0]
                body=dict(id=row['id'],catalogId=book['id'])
                review=client.post('/download/review',json=body).json
                (root/review['saveAs']).mkdir()
                refused=client.post('/download',json=dict(body,reviewId=review['reviewId']))
                self.assertEqual((refused.status_code,refused.json['exists']),(409,True))
                submit.assert_not_called()
                body['another']=True
                again=client.post('/download/review',json=body).json
                self.assertEqual(again['saveAs'],review['saveAs']+' (Version 2)')
                accepted=client.post('/download',json=dict(body,reviewId=again['reviewId']))
                self.assertEqual(accepted.status_code,200)
                self.assertEqual(submit.call_args.args[3]['title'],again['saveAs'])

    def test_owned_titles_are_found_in_any_folder(self):
        import app
        rows=[dict(title='Dune',author='Frank Herbert')]
        with patch.object(app.library,'_library_items',return_value=rows) as items:
            self.assertTrue(app.owns('audio',dict(title='DUNE',author='Frank Herbert',kind='audio')))
            self.assertFalse(app.owns('audio',dict(title='Dune',author='Somebody',kind='audio')))
            app.owns('comic',dict(title='Dune',author='',kind='manga'))
            items.assert_called_with('manga')

    def test_versions_chosen_on_two_devices_are_kept(self):
        import preferences
        a,b=dict(value={'x':'1'},at=10,rev=1),dict(value={'y':'2'},at=20)
        self.assertEqual(preferences.merged(a,b),dict(value={'x':'1','y':'2'},at=20))
        self.assertEqual(preferences.merged(dict(b,rev=1),a),dict(value={'x':'1','y':'2'},at=21))
        self.assertEqual(preferences.merged(None,b),b)
        both=dict(value={'x':'1','y':'1'},at=10,rev=1)
        self.assertEqual(preferences.merged(both,dict(value={'x':'1'},at=20)),dict(value={'x':'1','y':'1'},at=20))
        self.assertEqual(preferences.merged(both,dict(value={'x':'1'},at=5))['at'],5)


class ExpandedCatalog(unittest.TestCase):
    def test_shelf_titles_survive_search_eviction(self):
        import app,time
        client=app.app.test_client()
        client.set_cookie('sid','demo')
        user=dict(catalog={},until=time.time()+50)
        book=dict(id='AniList:1',kind='manga',title='Monster')
        with patch.dict(app.sessions,demo=user),patch('catalog.shelves',return_value=[('Shelf',[book])]), \
                patch('catalog.search',return_value=[]):
            self.assertEqual(client.post('/catalog',json=dict(kind='manga')).status_code,200)
            user['catalog'].update({str(i):{} for i in range(5100)})
            client.post('/catalog',json=dict(kind='manga',q='Monster'))
            self.assertEqual(client.post('/detail',json={'id':book['id']}).json['book']['title'],'Monster')

    @patch('storecharts.snapshot',return_value={})
    def test_previous_snapshot_while_refreshing(self,charts):
        import json
        with tempfile.TemporaryDirectory() as folder,patch.object(catalog,'_directory',Path(folder)), \
                patch.object(catalog,'_daily',{}),patch.object(catalog,'_pending',{}), \
                patch.object(catalog,'_shelves',return_value=[('New',[{'id':'new'}])]):
            (Path(folder)/'daily-v5-comic.json').write_text(json.dumps([0,[['Old',[{'id':'old'}]]]]))
            self.assertEqual(catalog.shelves('comic','global')[0][0],'Old')
            catalog._pending['comic'][0].result(timeout=3)
            self.assertEqual(catalog.shelves('comic','global')[0][0],'New')


class CoversAndComics(unittest.TestCase):
    def test_exclude_spiegelman_in_old_shelves(self):
        import app,time
        client=app.app.test_client()
        client.set_cookie('sid','demo')
        bad=dict(id='a',kind='comic',title='Maus I',author='Art Spiegelman')
        good=dict(id='b',kind='comic',title='Saga',author='Brian K Vaughan')
        with patch.dict(app.sessions,demo=dict(until=time.time()+50)),patch('catalog.shelves',return_value=[('Shelf',[bad,good])]):
            rows=client.post('/catalog',json=dict(kind='comic')).json['groups'][0]['items']
            self.assertEqual([x['title'] for x in rows],['Saga'])
        self.assertFalse(catalog.comic_subject(dict(title='Maus I',author_name=['Art Spiegelman'],subject=['Graphic novels'])))

    def test_cover_cache_and_fallback(self):
        import covers
        book=dict(cover='https://covers.openlibrary.org/b/id/42-L.jpg',coverEdition='OL1M')
        with tempfile.TemporaryDirectory() as folder,patch.object(covers,'ROOT',Path(folder)),patch.object(covers,'_tasks',{}), \
                patch.object(covers,'backup_urls',return_value=[]),patch.object(covers,'read_image',side_effect=[None,None,b'image']) as read:
            covers.preview(book)
            covers._tasks['42'][1].result(timeout=3)
            self.assertEqual(covers.preview(book),b'image')
            self.assertEqual(read.call_count,3)
            self.assertIn('olid/OL1M',read.call_args.args[0])
            self.assertIsNone(covers.cover_id(dict(cover='https://example.com/42-L.jpg')))

    def test_matched_covers_are_ranked_by_dimensions(self):
        import covers
        from pathlib import Path
        small='https://covers.openlibrary.org/b/id/1-L.jpg'
        large='https://books.google.com/books/content?vid=2'
        images={small:Path('static/icon-192.png').read_bytes(),large:Path('static/icon-512.png').read_bytes()}
        book=dict(kind='ebook',title='The Trail',author='Mira Writer')
        self.assertTrue(covers.exact(book,'The Trail',['Mira Writer']))
        self.assertFalse(covers.exact(book,'The Trail',['Mira Reader']))
        self.assertFalse(covers.exact(book,'The Trail II',['Mira Writer']))
        with patch.object(covers,'openlibrary',return_value=[(small,1,'')]),patch.object(covers,'google_books',return_value=[(large,1,'')]), \
                patch.object(covers,'apple_books',return_value=[]),patch.object(covers,'image',side_effect=images.__getitem__):
            self.assertEqual([row['width'] for row,data in covers.search_book(book)],[512,192])

    def test_cover_fetch_checks_public_dns_again_after_redirect(self):
        import covers
        from unittest.mock import MagicMock
        reply=MagicMock(status=302,headers={'Location':'https://next.example/cover.png'})
        pool=MagicMock()
        pool.__enter__.return_value=pool
        pool.urlopen.return_value=reply
        with patch.object(connections,'public',side_effect=['93.184.216.34',ValueError]) as resolve, \
                patch.object(connections.urllib3,'HTTPSConnectionPool',return_value=pool) as connect:
            with self.assertRaises(ValueError):
                covers.image('https://covers.openlibrary.org/b/id/1-L.jpg')
            self.assertEqual([call.args for call in resolve.call_args_list],
                             [('covers.openlibrary.org',443),('next.example',443)])
            self.assertEqual(connect.call_count,1)
            self.assertEqual(connect.call_args.kwargs['server_hostname'],'covers.openlibrary.org')

    def test_cover_route(self):
        import app,time
        client=app.app.test_client()
        self.assertEqual(client.get('/cover/42').status_code,401)
        client.set_cookie('sid','demo')
        with patch.dict(app.sessions,demo=dict(until=time.time()+50,covers={'42':{'cover':'test'}})), \
                patch('covers.preview',side_effect=[False,b'jpeg']):
            self.assertEqual(client.get('/cover/9').status_code,404)
            self.assertEqual(client.get('/cover/42').status_code,202)
            response=client.get('/cover/42')
            self.assertEqual(response.data,b'jpeg')
            self.assertIn('max-age=604800',response.headers['Cache-Control'])
            self.assertIn('private',response.headers['Cache-Control'])


class Recommendations(unittest.TestCase):
    def test_vote_is_scoped_and_replaceable(self):
        import app,time,tempfile
        from pathlib import Path
        client=app.app.test_client()
        client.set_cookie('sid','demo')
        user=dict(username='A',until=time.time()+180,catalog={x:dict(kind='ebook') for x in ('a','b')})
        def vote(book):
            return client.post('/recommendations',json=dict(kind='ebook',prompt='escape',id=book))
        with tempfile.TemporaryDirectory() as tmp,patch.object(app,'picks_db',Path(tmp)/'test.db'),patch.dict(app.sessions,demo=user):
            self.assertEqual(vote('invalid').status_code,409)
            self.assertTrue(vote('a').json['picks'][0]['mine'])
            self.assertEqual(len(vote('b').json['picks']),1)
            user['username']='B'
            self.assertEqual(vote('b').json['picks'][0]['count'],1)
            self.assertEqual(vote(None).json['picks'],[])

class DownloadReview(unittest.TestCase):
    def test_comparison_uses_available_evidence(self):
        import app
        book=dict(title='Example',author='A Writer',year=2000,metadata={'Pages':320})
        release=dict(title='Example',requested='en',lang='en',match=dict(status='title',sourceYears=[2001]))
        verdicts={row['field']:row['verdict'] for row in app.review_fields(book,release)}
        self.assertEqual(verdicts,dict(Title='match',Author='unknown',Year='mismatch',Language='match',Pages='unknown'))


    def test_only_confirmed_source_by_default(self):
        import app,time
        from types import SimpleNamespace
        client=app.app.test_client()
        client.set_cookie('sid','demo')
        book=dict(id='a',kind='audio',author='Author',title='Book')
        rows={k:dict(id=k,title='Book '+k,kind='audio',source='Usenet',requested='',size=1,
                     match=dict(status='confirmed')) for k in ('one','two')}
        user=dict(catalog={'a':book},matchedCatalog='a',results=rows,until=time.time()+50,token='demo')
        for choice in (None,False,'false',True):
            body=dict(id='one',catalogId='a')
            if choice is not None:body['allowFallback']=choice
            with patch.dict(app.sessions,demo=user),patch('app.worker.submit') as submit, \
                    patch('shutil.disk_usage',return_value=SimpleNamespace(free=2**40)),patch.object(app,'jobs',{}):
                self.assertEqual(client.post('/download',json=body).status_code,409)
                review=client.post('/download/review',json=body)
                submit.assert_not_called()
                body['reviewId']=review.json['reviewId']
                self.assertEqual(client.post('/download',json=body).status_code,200)
                self.assertEqual(client.post('/download',json=body).status_code,409)
                submit.assert_called_once()
                self.assertEqual(submit.call_args.args[-1],[rows['two']] if choice is True else [])


class ComicPreviewFallback(unittest.TestCase):
    def test_isbn_provider_after_open_library_failure(self):
        import covers
        with patch.object(covers,'read_image',side_effect=[None,b'image']) as read,patch.object(covers,'store'):
            book=dict(coverIsbns=['9781607066019'])
            self.assertEqual(covers.fetch(book,'42'),b'image')
            self.assertIn('books.google.com/books/content?vid=ISBN9781607066019',read.call_args.args[0])

    def test_reject_invalid_isbn(self):
        import covers
        self.assertEqual(list(covers.backup_urls(dict(coverIsbns=['x&other','123']))),[])

    def test_preload_first_comic_row(self):
        import app,time
        client=app.app.test_client()
        client.set_cookie('sid','demo')
        book=dict(id='a',kind='comic',title='Saga',cover='https://covers.openlibrary.org/b/id/42-L.jpg',coverIsbns=['9781607066019'])
        with patch.dict(app.sessions,demo=dict(until=time.time()+50)),patch('catalog.shelves',return_value=[('Shelf',[book])]),patch('covers.preview',return_value=False) as preview:
            self.assertEqual(client.post('/catalog',json={'kind':'comic'}).status_code,200)
            preview.assert_called_once()
            self.assertEqual(client.get('/cover/42').status_code,202)
            self.assertEqual(preview.call_args.args[0]['coverIsbns'],book['coverIsbns'])


class ChapterSelection(unittest.TestCase):
    def test_ranges_and_decimals(self):
        import chapters
        self.assertEqual(chapters.selection('01, 3–5, 4, 08.50'),('1','3','4','5','8.5'))
        self.assertEqual(chapters.selection(''),())
        for invalid in ('9-3','1-101','-1','1,','5.2-6','x'):
            with self.assertRaises(ValueError):chapters.selection(invalid)

    def test_dex_filter_before_pagination(self):
        import chapters
        def row(n):
            return dict(id='00000000-0000-0000-0000-000000000001',
                        attributes=dict(chapter=n,title='Story',translatedLanguage='en',pages=5))
        with patch.object(chapters,'_cache',{}),patch('chapters.dex_id',return_value='series'), \
                patch('chapters.dex',return_value=dict(data=[row('3'),row('100.5')],total=2)) as fetch:
            rows,more=chapters.feed(dict(adapter='multi.mangadex'),dict(id='x'),'en',0,('100.5',))
            self.assertEqual([r[0] for r in rows],['100.5'])
            self.assertEqual(fetch.call_args.kwargs['chapter[]'],['100.5'])
            self.assertEqual(fetch.call_args.kwargs['manga'],'series')
            self.assertFalse(more)

    def test_cubari_selection(self):
        import chapters
        data=dict(title='Naruto',chapters={str(n):dict(groups={'A':['https://x/1']}) for n in range(150)})
        with patch('chapters.cubari',return_value=data):
            rows,more=chapters.feed(dict(adapter='multi.cubari',series='https://x'),dict(title='Naruto'),'de',0,('125',))
            self.assertEqual([r[0] for r in rows],['125'])
            self.assertFalse(more)

    def test_only_selected_chapters(self):
        import chapters
        titles=['Naruto c003.cbz','Naruto Chapter 5.5.cbz','Naruto Kapitel 7.cbz',
                'Naruto c003-006.cbz','Naruto Band 3.cbz','Naruto vol. 5.cbz','Naruto c033.cbz','Bleach c003.cbz']
        rows=[dict(title=t,source='Usenet',size=100) for t in titles]
        hits=chapters.matching_rows(rows,dict(kind='manga',title='Naruto'),('3','5.5','7'))
        self.assertEqual([r['title'] for r in hits],titles[:3])
        all_hits=chapters.matching_rows(rows,dict(kind='manga',title='Naruto'),())
        self.assertEqual([r.get('chapterNumber') for r in all_hits if r['title']==titles[0]],['3'])
        self.assertIn('Naruto Band 3.cbz',[r['title'] for r in all_hits])

class MetadataRecovery(unittest.TestCase):
    def test_search_does_not_require_a_cover(self):
        item=catalog.ol_doc(dict(key='OL1W',title='Dune',subject=None,author_name=None),'ebook')
        self.assertEqual(catalog.unique([item])[0]['id'],'/works/OL1W')
        self.assertEqual(catalog.unique([item,dict(item,cover='image')])[0]['cover'],'image')

    def test_local_search_on_timeout_and_empty(self):
        book=dict(id='one',title='Example Book',author='Someone',aliases=['Other Name'])
        with patch.object(catalog,'_daily',{'ebook':(0,[('Shelf',[book])])}),patch('catalog.olsearch') as search:
            search.return_value=[]
            self.assertEqual(catalog.search('Other Name','ebook','global'),[book])
            search.side_effect=catalog.requests.Timeout()
            self.assertEqual(catalog.search('example someone','ebook','global'),[book])
            self.assertRaises(RuntimeError,catalog.search,'unrelated','ebook','global')

    def test_edition_without_art_and_matching_isbn(self):
        book=catalog.ol_doc(dict(key='OL1W',title='Example'),'ebook')
        def get(url,params=None):
            if 'editions.json' in url:
                return dict(entries=[dict(title='Example Two',covers=[7]),dict(title='Example',isbn_10=['0306406152'],number_of_pages=100)])
            if 'googleapis' in url:
                return dict(items=[dict(volumeInfo=dict(title='Example',authors=['Writer'],description='Summary',
                            industryIdentifiers=[dict(identifier='9780306406157')]))])
            return {}
        with patch('catalog.get',get):
            result=catalog._detail(book)
        self.assertEqual((result['author'],result['description'],result['metadata']['Pages']),('Writer','Summary','100'))
        self.assertEqual(result['title'],'Example')

    def test_wrong_edition_rejected(self):
        info=dict(title='Example',industryIdentifiers=[dict(identifier='9780306406157')])
        with patch('catalog.get',return_value=dict(items=[dict(volumeInfo=info)])):
            self.assertFalse(catalog.isbn_details('9780306406157','Another'))
            self.assertFalse(catalog.isbn_details('9780140328721','Example'))

    def test_bad_rating_and_manga_row_do_not_discard_valid_data(self):
        import manga
        self.assertIsNone(ratings.ol_score('bad',15,'/works/OL1W'))
        with patch.object(manga,'_cache',{}),patch.object(manga,'_retry',{}),patch('manga.requests.post') as post:
            post.return_value.json.return_value={'data':{'Page':{'media':[None,{'id':2,'title':{'english':'Valid'}}]}}}
            self.assertEqual(manga.lookup('Valid')[0]['title'],'Valid')

    def test_author_reference_without_isbn(self):
        book=catalog.ol_doc(dict(key='OL42W',title='Example'),'ebook')
        def get(url,params=None):
            if '/authors/' in url:return dict(name='Writer')
            if 'editions.json' in url:return dict(entries=[])
            return dict(authors=[dict(author=dict(key='/authors/OL2A'))])
        with patch('catalog.get',get):
            self.assertEqual(catalog._detail(book)['author'],'Writer')

class ComicPublishers(unittest.TestCase):
    def test_publisher_and_subject_both_required(self):
        row=dict(key='/works/OL1W',title='Example',author_name=['Writer'],cover_i=123,
                 publisher=['Marvel Comics'],subject=['Graphic novels'])
        docs=[row,row,dict(row,key='/works/OL2W',title='Wrong imprint',publisher=['DC Comics']),
              dict(row,key='/works/OL3W',title='Prose',subject=['Fiction'])]
        self.assertEqual([x['title'] for x in catalog.comic_records(docs,'Marvel')],['Example'])

    def test_starter_catalog(self):
        groups=dict(catalog.comic_base())
        for name in ('Marvel','DC'):
            self.assertGreater(len(groups[name]),150)
        for books in groups.values():
            self.assertEqual(len(books),len({b['id'] for b in books}))
            self.assertTrue(all(b['cover'] and b['kind']=='comic' and b['title'] for b in books))
        with patch.object(catalog,'_daily',{'comic':(0,list(groups.items()))}),patch('catalog.comic_search',return_value=[]):
            self.assertTrue(catalog.search('Spider-Man','comic','global'))

class StoreChartTests(unittest.TestCase):
    def test_graphic_novels(self):
        import storecharts
        item={'id':{'attributes':{'im:id':'123'},'label':'https://books.apple.com/us/book/id123'},
              'im:name':{'label':'Example'},'im:artist':{'label':'Writer'},
              'im:image':[{'label':'https://is1-ssl.mzstatic.com/image/0x170bb.png'}],
              'category':{'attributes':{'im:id':'10015'}}}
        self.assertEqual(storecharts.entry(item,'comic')['id'],'apple-comic:123')
        self.assertIsNone(storecharts.entry(item,'ebook'))
        item['category']['attributes']['im:id']='10016'
        self.assertIsNone(storecharts.entry(item,'comic'))

    def test_mix_and_publisher(self):
        import storecharts
        def row(n):
            return dict(id=str(n),title='Story '+str(n),author='Creator',metadata={'Publisher':'Marvel Entertainment'})
        feeds={'us':[row(i) for i in range(6)],'gb':[row(0),row(10)]}
        featured=storecharts.selections(feeds,'comic')[0][1]
        self.assertEqual([x['id'] for x in featured],['0','1','10'])
        with patch.object(catalog,'_daily',{'comic':(1,[('Marvel',[row(12)])])}), \
             patch('catalog._base_shelves',return_value=[('Marvel',[row(12)])]),patch('storecharts.snapshot',return_value=feeds):
            self.assertEqual(len(dict(catalog.shelves('comic','global'))['Marvel']),8)

    def test_outage_retains_previous_market(self):
        import storecharts
        with tempfile.TemporaryDirectory() as tmp,patch.object(storecharts,'_state',{}), \
             patch('storecharts.fetch',side_effect=[[],[{'id':'new'}],[],[]]):
            path=Path(tmp)/'daily.json'
            storecharts._update(path,'comic',1,{'us':[{'id':'saved'}]})
            self.assertEqual(storecharts.cached(path),[[{'id':'saved'}],[{'id':'new'}]])

class CommunitySources(unittest.TestCase):
    def test_only_community_packages_are_loadable(self):
        import chapters,json
        sample={'id':'en.demo','name':'Demo','downloadURL':'sources/en.demo-v3.aix','languages':['en']}
        with patch.object(chapters,'_cache',{}),patch('chapters.public_bytes',return_value=json.dumps({'sources':[sample]})),patch('aidoku_runtime.install') as install:
            self.assertIn('en.demo',chapters.index('https://my-sources.example/index.json'))
            with self.assertRaises(ValueError):chapters.index(None)
            self.assertEqual(chapters.configure(dict(adapter='en.demo',index='https://my-sources.example/index.json'))['languages'],['en'])
            install.assert_called_once_with(sample,'https://my-sources.example/index.json')

    def test_wasm_pages_and_decimal_selection(self):
        import chapters
        source=dict(adapter='en.demo',languages=['en'])
        book=dict(title='Example',id='AniList:11')
        data=[dict(id=i,chapter_number=i,title='Name') for i in range(1,111)]
        data.extend([dict(id=111,chapter_number=112.5),dict(id=112,chapter_number=12,locked=True),
                     dict(id=113,chapter_number=1,language='de'),dict(id=114,title='Bonus')])
        with patch.object(chapters,'_cache',{}),patch('aidoku_runtime.resolve',return_value=data) as resolve:
            rows,more=chapters.feed(source,book,'en',100)
            self.assertFalse(more)
            self.assertEqual(len(rows),12)
            self.assertEqual(rows[-1][1],'Bonus')
            rows,_=chapters.feed(source,book,'en',0,('112.5',))
            self.assertEqual(rows[0][-1],('wasm',(111,'en',None)))
            resolve.assert_called_once()

    def test_runner_image_archive(self):
        import chapters,zipfile
        with tempfile.TemporaryDirectory() as folder,patch('aidoku_runtime.pages',return_value=['/page/0']),patch('aidoku_runtime.call',return_value=b'\xff\xd8\xffimage'):
            chapters.download(('wasm',(10,'en',None)),Path(folder),lambda *a:None)
            with zipfile.ZipFile(Path(folder)/'chapter.cbz') as archive:
                self.assertEqual(archive.namelist(),['0001.jpg'])

class ManualAidokuSources(unittest.TestCase):
    def test_index_requires_a_user_url(self):
        import chapters
        with patch.object(chapters,'_cache',{}),patch('chapters.public_bytes') as fetch:
            with self.assertRaises(ValueError):chapters.index(None)
            with self.assertRaises(ValueError):chapters.configure({'adapter':'multi.mangadex'})
            self.assertFalse(fetch.called)

    def test_lists_accept_only_relative_same_origin_package_paths(self):
        import chapters, json
        rows=[
            {'id':'en.good','name':'Good','downloadURL':'sources/en.good-v1.aix'},
            {'id':'en.external','name':'External','downloadURL':'https://elsewhere.example/sources/en.external-v1.aix'},
            {'id':'en.traversal','name':'Traversal','downloadURL':'sources/../evil.aix'},
            {'id':'en.query','name':'Query','downloadURL':'sources/en.query-v1.aix?x=1'},
        ]
        with patch.object(chapters,'_cache',{}),patch('chapters.public_bytes',return_value=json.dumps({'sources':rows}).encode()):
            self.assertEqual(list(chapters.index('https://my-sources.example/index.json')),['en.good'])

    def test_runtime_keeps_manual_package_on_list_host(self):
        import aidoku_runtime as runtime
        import io,zipfile
        data=io.BytesIO()
        with zipfile.ZipFile(data,'w') as archive:
            archive.writestr('Payload/source.json','{"info":{"id":"en.good"}}')
        source={'id':'en.good','downloadURL':'sources/en.good-v2.aix'}
        with patch.object(runtime,'source_id',return_value='runtime-id'),patch.object(runtime,'call'), \
             patch.object(runtime.connections,'fetch',return_value=data.getvalue()) as fetch, \
             patch.object(runtime,'ROOT',Path(tempfile.mkdtemp())):
            runtime.install(source,'https://my-sources.example/lists/index.json')
            self.assertEqual(fetch.call_args.args[0],'https://my-sources.example/lists/sources/en.good-v2.aix')
        for package in ('https://evil.example/x.aix','../x.aix','sources/%2e%2e/x.aix'):
            with self.assertRaises(ValueError):runtime.install(dict(source,downloadURL=package),'https://my-sources.example/index.json')

    def test_source_actions_are_scoped(self):
        import aidoku_runtime as runtime
        with patch.object(runtime,'source_id',return_value=9),patch.object(runtime,'call',return_value={'ok':True}) as call:
            runtime.source_account('en.madokami','login','demo','example')
            call.assert_called_once_with('/sources/9/login/basic',dict(key='login',username='demo',password='example'))
            runtime.source_account('en.madokami','logout')
            call.assert_called_with('/sources/9/login/logout',dict(key='login',clearCookies=True))
            runtime.source_account('en.comix','reset')
            call.assert_called_with('/sources/9/cache/clear',{})
            with self.assertRaises(ValueError):runtime.source_account('en.comix','login','demo','example')
            self.assertEqual(call.call_count,3)

    def test_source_errors_are_sanitized(self):
        import aidoku_runtime as runtime
        import requests
        for reason,hint in [('Login required.','Sign in'),('js error','WebView'),('captcha','verification'),('private detail','HTTP 502')]:
            response=requests.Response()
            response.status_code=502
            response._content=('{"error":{"message":"'+reason+'"}}').encode()
            message=runtime.error_hint(requests.HTTPError(response=response))
            self.assertIn(hint,message)
            self.assertNotIn('private detail',message)
