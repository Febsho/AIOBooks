import tempfile,unittest
from pathlib import Path
from unittest.mock import patch
import trackers

class TrackerTests(unittest.TestCase):
    def test_file_numbers(self):
        self.assertEqual(trackers.number('One Piece 1100.cbz'),('progress',1100))
        self.assertEqual(trackers.number('Akira v03 (Digital).cbz'),('progressVolumes',3))
        self.assertEqual(trackers.number('Band 12.cbz'),('progressVolumes',12))
        self.assertEqual(trackers.number('Berserk c012.cbz'),('progress',12))
        self.assertEqual(trackers.number('Dune.m4b'),(None,None))

    def test_match_needs_title_and_author(self):
        found=[dict(id=1,title='Dune Messiah',names=['Dune Messiah'],authors=['Frank Herbert'],format=''),
               dict(id=2,title='Dune',names=['Dune'],authors=['Someone Else'],format=''),
               dict(id=3,title='Dune',names=['Dune'],authors=['Frank Herbert'],format='')]
        item=dict(title='Dune – Der Wüstenplanet',author='Frank Herbert',kind='audio')
        with patch.object(trackers,'search',return_value=found):
            self.assertEqual(trackers.match('hardcover','t',item)['id'],3)
            self.assertIsNone(trackers.match('hardcover','t',dict(item,title='Unknown')))

    def test_anilist_never_lowers_progress(self):
        media={'Media':{'chapters':None,'volumes':None,'mediaListEntry':{'status':'CURRENT','progress':20}}}
        with patch.object(trackers,'graphql',return_value=media) as call:
            state=trackers.anilist('t',1,dict(file='Chapter 5.cbz',fileDone=True,files=9,done=.5))
        self.assertEqual(state,'Reading · chapter 20')
        self.assertEqual(call.call_count,1)

    def test_hardcover_sends_audio_position(self):
        calls=[]
        def graphql(service,token,query,variables=None):
            calls.append(query)
            if query.startswith('query{me'):return {'me':[{'id':7}]}
            if query.startswith('query('):return {'user_books':[{'id':4,'status_id':2,'user_book_reads':[{'id':9,'edition':{'audio_seconds':1000}}]}],'books':[{}]}
            return {'update_user_book_read':{'id':9,'error':None}}
        with patch.object(trackers,'graphql',graphql):
            state=trackers.hardcover('t',5,dict(kind='audio',done=.25,files=1))
        self.assertEqual(state,'Currently reading · 25%')
        self.assertIn('update_user_book_read(id:9,object:{progress_seconds:250})',calls[-1])

    def test_accounts_are_per_user_and_tokens_stay_on_the_server(self):
        with tempfile.TemporaryDirectory() as folder,patch.object(trackers,'store',Path(folder)/'tracking.json'):
            trackers.change('a',lambda a:a.setdefault('services',{}).__setitem__('anilist',dict(token='secret',name='A')))
            self.assertEqual(trackers.overview('a')['accounts'],{'anilist':'A'})
            self.assertEqual(trackers.overview('b')['accounts'],{})
            self.assertNotIn('secret',str(trackers.overview('a')))

    def test_tracker_list_shows_progress_and_linked_titles(self):
        def graphql(service,token,query,variables=None):
            if 'Viewer' in query:return {'Viewer':{'id':1}}
            media=dict(id=3,format='MANGA',chapters=100,volumes=None,synonyms=[],title=dict(romaji='X',english=None,native=None),coverImage=dict(large='u'),siteUrl='s')
            return {'MediaListCollection':{'lists':[{'entries':[dict(status='CURRENT',progress=45,progressVolumes=0,media=media)]}]}}
        with tempfile.TemporaryDirectory() as folder,patch.object(trackers,'store',Path(folder)/'tracking.json'),patch.object(trackers,'graphql',graphql):
            trackers.change('a',lambda a:a.update(services={'anilist':dict(token='t',name='A')},links={'anilist':{'local1':dict(id=3)}}))
            entry=trackers.listing('a','anilist')[0]
        self.assertEqual((entry['progress'],entry['next'],entry['local']),('Chapter 45 of 100',46,['local1']))

if __name__=='__main__':unittest.main()
