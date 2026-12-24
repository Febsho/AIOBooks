import json
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import app
import authors
import library
import preferences
import signins
import translation


class SignIns(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.store = Path(folder.name) / 'signins.json'
        self.enterContext(patch.object(signins, 'store', self.store))

    def test_a_sign_in_survives_a_restart_and_the_file_holds_no_session_id(self):
        before = signins.Sessions()
        before['secret-sid'] = dict(username='alice', token='t', until=time.time() + 1000, books=[], results={})
        before.remember('secret-sid')
        self.assertNotIn('secret-sid', self.store.read_text())
        after = signins.Sessions()
        self.assertEqual(after.get('secret-sid')['username'], 'alice')
        self.assertGreater(after.get('secret-sid')['until'], time.time() + signins.LIFETIME - 60)
        self.assertIsNone(after.get('other'))
        after.pop('secret-sid', None)
        self.assertIsNone(signins.Sessions().get('secret-sid'))

    def test_a_new_password_signs_out_the_other_devices(self):
        sessions = signins.Sessions()
        for sid, name in (('one', 'alice'), ('two', 'alice'), ('three', 'bob')):
            sessions[sid] = dict(username=name, token='', until=time.time() + 1000)
            sessions.remember(sid)
        sessions.forget_user('alice', 'one')
        restarted = signins.Sessions()
        self.assertEqual([bool(restarted.get(s)) for s in ('one', 'two', 'three')], [True, False, True])

    def test_expired_sign_ins_are_not_restored(self):
        self.store.write_text(json.dumps({signins.digest('old'): dict(username='alice', until=time.time() - 1)}))
        self.assertIsNone(signins.Sessions().get('old'))


class Preferences(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.enterContext(patch.object(preferences, 'store', Path(folder.name) / 'preferences.json'))
        self.enterContext(patch.object(signins, 'store', Path(folder.name) / 'signins.json'))
        self.enterContext(patch.dict(app.sessions, {}))
        self.alice, self.bob = self.profile('alice'), self.profile('bob')

    def profile(self, name):
        client = app.app.test_client()
        app.sessions['sid-' + name] = dict(username=name, until=time.time() + 60)
        client.set_cookie('sid', 'sid-' + name)
        return client

    def sync(self, client, changes=None, since=0, status=200):
        response = client.post('/preferences', json=dict(changes=changes or {}, since=since))
        self.assertEqual(response.status_code, status)
        return response.json

    def test_newest_change_wins_and_only_news_is_sent(self):
        now = int(time.time() * 1000)
        first = self.sync(self.alice, {'reader.ebook': dict(value={'tone': 'Warm'}, at=now), 'goal': dict(value=30, at=now)})
        self.assertEqual(set(first['values']), {'reader.ebook', 'goal'})
        late = self.sync(self.alice, {'goal': dict(value=60, at=now - 1)}, first['rev'])
        self.assertEqual(late, dict(rev=first['rev'], values={}))
        newer = self.sync(self.alice, {'goal': dict(value=90, at=now + 1)}, first['rev'])
        self.assertEqual(newer['values'], {'goal': dict(value=90, at=now + 1)})
        self.assertEqual(self.sync(self.bob)['values'], {})
        self.assertEqual(set(self.sync(self.alice, since=999)['values']), {'reader.ebook', 'goal'})

    def test_rejects_bad_settings(self):
        for changes in ({'Bad key': dict(value=1, at=1)}, {'a': dict(value=1, at=0)}, {'a': dict(at=1)}, {'a': 5}):
            self.sync(self.alice, changes, status=400)
        self.sync(self.alice, {'a': dict(value='x' * 50_000, at=1)}, status=413)


def product(title, author='Jane Writer', votes=100, **fields):
    return dict(dict(asin=title, title=title, authors=[dict(name=author)], language='english', release_date='2020-01-02',
                     content_delivery_type='SinglePartBook',
                     rating=dict(overall_distribution=dict(num_ratings=votes, display_average_rating='4.5'))), **fields)


class Authors(unittest.TestCase):
    def test_only_the_main_books_stay(self):
        rows = [product('First'), product('First', votes=5, asin='b', release_date='2010-05-05'),
                product('Second', series=[dict(title='Saga', sequence='2')], votes=0),
                product('Third', authors=[dict(name='Jane Writer'), dict(name='Some One - Übersetzer')]),
                product('Best Short Stories'), product('Alien', language='german'), product('Other', author='Someone Else'),
                product('Many', authors=[dict(name=n) for n in ('Jane Writer', 'B', 'C')]), product('Jane Writer')]
        found = authors.books('jane writer', rows, 'english')
        self.assertEqual([b['title'] for b in found], ['First', 'Third', 'Second'])
        self.assertEqual((found[0]['released'], found[0]['votes']), ('2010-05-05', 100))
        self.assertEqual((found[2]['series'], found[2]['number']), ('Saga', 2.0))


class Translation(unittest.TestCase):
    def test_sentences_are_translated_through_english_and_paragraphs_stay(self):
        calls = []

        def run(texts, pair):
            calls.append((pair, texts))
            return [t + '+' for t in texts]
        with patch.object(translation, '_run', run), patch.object(translation, '_model'):
            self.assertEqual(translation.translate(['One. Two.', '', 'Three'], 'fr', 'de'), ['One.++ Two.++', '', 'Three++'])
            self.assertEqual([c[0] for c in calls], [('fr', 'en'), ('en', 'de')])
            self.assertEqual(translation.translate(['Eins'], 'de', 'de'), ['Eins'])

    def test_a_translated_page_keeps_the_letter_size(self):
        import pymupdf
        document = pymupdf.open()
        page = document.new_page(width=400, height=600)
        page.insert_htmlbox(pymupdf.Rect(30, 30, 370, 570), '<p style="font-size:14px">' + 'A short sentence here. ' * 12 + '</p>')
        with patch.object(translation, 'translate', lambda texts, *_: [t + ' ' + t[:60] for t in texts]):
            made = translation.book_page(pymupdf, document, 0, 'en', 'de')
        before, after = (d[0].get_text('dict')['blocks'][0]['lines'][0]['spans'][0]['size'] for d in (document, made))
        self.assertAlmostEqual(before, after, delta=.3)
        self.assertGreater(len(made[0].get_text()), len(document[0].get_text()))

    def test_search_finds_words_across_lines(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'a.txt'
            path.write_text('A copper\nkite flew.\n' * 50)
            hits, more = library._search(path, 'txt', 'COPPER kite', None)
        self.assertEqual((len(hits), more, hits[0]['match']), (50, False, 'copper kite'))


if __name__ == '__main__':
    unittest.main()
