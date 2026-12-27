import time
import unittest
from unittest.mock import patch

import app
import catalog
import languages
import matching
import searching

TRUSTED = ('confirmed', 'plausible', 'title', 'edition')


def book(title, author, kind='audio', year=None, **extra):
    return dict(id='b', title=title, author=author, kind=kind, year=year, metadata={}, **extra)


class MatchingTests(unittest.TestCase):
    def assertFound(self, release, wanted):
        result = matching.match({'title': release}, wanted)
        self.assertIsNotNone(result, release)
        self.assertIn(result['status'], TRUSTED, release + ' ' + str(result))

    def assertNotTrusted(self, release, wanted):
        result = matching.match({'title': release}, wanted)
        self.assertNotIn((result or {}).get('status'), TRUSTED, release)

    def test_common_release_spellings_are_found(self):
        self.assertFound('J.K.Rowling.-.Harry.Potter.and.the.Philosophers.Stone.2015.Audiobook.64k-NMR',
                         book("Harry Potter and the Philosopher's Stone", 'J.K. Rowling'))
        self.assertFound('Brandon Sanderson - Mistborn 01 - The Final Empire (Unabridged)',
                         book('The Final Empire: Mistborn Book 1', 'Brandon Sanderson'))
        self.assertFound('Sanderson - [Mistborn 01] - The Final Empire [2006] yEnc (1/45)',
                         book('The Final Empire', 'Brandon Sanderson'))
        self.assertFound('Walter.Moers.-.Die.Stadt.der.Traumenden.Bucher.German.EPUB-GRP',
                         book('Die Stadt der Träumenden Bücher', 'Walter Moers', 'ebook'))
        self.assertFound('Frank Herbert - Dune', book('Dune (Unabridged)', 'Frank Herbert'))
        self.assertFound('Julia Quinn - Bridgerton 01 - The Duke and I', book('The Duke & I', 'Julia Quinn'))

    def test_sequels_and_other_authors_are_not_trusted(self):
        dune = book('Dune', 'Frank Herbert')
        self.assertNotTrusted('Frank Herbert - Dune Messiah', dune)
        self.assertNotTrusted('Frank Herbert - Dune 02 - Dune Messiah', dune)
        self.assertNotTrusted('Frank Herbert - Dune - 02 - Dune Messiah', dune)
        self.assertNotTrusted('Some One Else - Stories - Dune', dune)

    def test_queries_start_precise_and_broaden(self):
        first, second = matching.queries("The Philosopher's Stone: A Novel (Unabridged)", 'audio', 'J.K. Rowling')
        self.assertEqual(first, ['The Philosophers Stone', 'Rowling The Philosophers Stone'])
        self.assertIn('Philosophers Stone', second)
        first, second = matching.queries('Über Menschen', 'ebook', 'Juli Zeh')
        self.assertEqual(first[0], 'Ueber Menschen')
        self.assertIn('Uber Menschen', second)

    def test_title_words_state_no_language(self):
        row = {'title': 'The Italian Teacher - Tom Rachman', 'source': 'Usenet'}
        self.assertEqual(languages.identify(row), 'it')
        self.assertEqual(languages.identify(row, {'the', 'italian', 'teacher'}), '')


class CollectTests(unittest.TestCase):
    def setUp(self):
        searching.forget()

    def test_slow_source_does_not_hold_back_and_is_there_next_time(self):
        def slow():
            time.sleep(.4)
            return [{'title': 'late'}]
        jobs = [('Fast', ('fast',), lambda: [{'title': 'now'}]), ('Slow', ('slow',), slow)]
        rows, failed, waiting = searching.collect(jobs, .1)
        self.assertEqual([r['title'] for r in rows], ['now'])
        self.assertEqual((failed, waiting), ([], ['Slow']))
        time.sleep(.5)
        rows, _, waiting = searching.collect(jobs, .1)
        self.assertEqual(len(rows), 2)
        self.assertEqual(waiting, [])

    def test_failures_are_reported_and_retried(self):
        calls = []

        def broken():
            calls.append(1)
            raise RuntimeError()
        jobs = [('Broken', ('broken',), broken)]
        self.assertEqual(searching.collect(jobs, 1)[1], ['Broken'])
        searching.collect(jobs, 1)
        self.assertEqual(len(calls), 2)


class SearchRouteTests(unittest.TestCase):
    def setUp(self):
        searching.forget()
        app.sessions['s'] = {'username': 'u', 'until': time.time()+60, 'books': [], 'results': {}}
        self.addCleanup(app.sessions.pop, 's')
        target = book('The Final Empire', 'Brandon Sanderson', 'ebook')
        app.sessions['s']['catalog'] = {'b': target}
        self.client = app.app.test_client()
        self.client.set_cookie('sid', 's')
        self.asked = []

        def newznab(term, kind='audio', broad=False, indexer=None):
            self.asked.append((term, broad))
            yield dict(id=term, kind=kind, size=2_000_000, source='Usenet · X', title='Brandon Sanderson - Mistborn 01 - The Final Empire')
        for patcher in (patch('catalog.detail', lambda b: b), patch('orbit.search', lambda *a: []),
                        patch('connections.read', lambda: {'sources': []}), patch('providers.prowlarr_ids', lambda: {1: 'X'}),
                        patch('providers._newznab', newznab), patch('providers.cached', lambda *a: []),
                        patch('providers._cloud', lambda *a: []), patch('providers.gutenberg', lambda *a: [])):
            patcher.start()
            self.addCleanup(patcher.stop)

    def search(self, lang):
        response = self.client.post('/search', json={'q': 'x', 'kind': 'ebook', 'lang': lang, 'catalogId': 'b'})
        self.assertEqual(response.status_code, 200, response.json)
        return response.json['results']

    def test_untagged_release_survives_a_language_filter(self):
        row = self.search('en')[0]
        self.assertIn(row['match']['status'], TRUSTED)
        self.assertEqual(row['lang'], 'en')
        row = self.search('de')[0]
        self.assertIn('Language not stated', row['match']['issues'])



class ComicSourceTests(unittest.TestCase):
    def setUp(self):
        app.sessions['c'] = {'username': 'u', 'until': time.time()+60, 'books': [], 'results': {},
                             'catalog': {'b': book('Saga, Vol. 2', 'Brian K. Vaughan', 'comic', year=2012)}}
        self.addCleanup(app.sessions.pop, 'c')
        self.client = app.app.test_client()
        self.client.set_cookie('sid', 'c')
        entry = dict(id='e', adapter='en.example', name='Example', languages=['en'])
        for patcher in (patch('catalog.detail', lambda b: b), patch('connections.read', lambda: {'aidoku': [entry]})):
            patcher.start()
            self.addCleanup(patcher.stop)

    def test_comic_lists_chapters_of_its_series(self):
        def resolve(key, queries, wanted, normalize):
            self.assertEqual(queries[0], 'Saga')
            self.assertIn(normalize('Saga (2012)'), wanted)
            self.assertNotIn(normalize('Saga (2020)'), wanted)
            return [dict(id=7, chapter_number=1)]
        with patch.object(app.chapters.runtime, 'resolve', resolve), patch.dict(app.chapters._cache, clear=True):
            data = self.client.post('/chapters', json={'id': 'b', 'lang': 'en'}).json
            german = self.client.post('/chapters', json={'id': 'b', 'lang': 'de'}).json
        self.assertEqual([r['title'] for r in data['rows']], ['Chapter 1'])
        self.assertEqual(german['rows'], [])
        self.assertIn('choose All', german['warnings'][0])




class TypoTests(unittest.TestCase):
    def test_a_mistyped_title_is_corrected(self):
        with patch.object(catalog, 'known_titles', return_value=['Harry Potter', 'Dune', 'Frank Herbert']):
            self.assertEqual(catalog.suggest('Hary Poter', 'ebook'), 'Harry Potter')
            self.assertEqual(catalog.suggest('frank herbet', 'ebook'), 'Frank Herbert')
            self.assertIsNone(catalog.suggest('something else', 'ebook'))
            self.assertIsNone(catalog.suggest('dun', 'ebook'))

    def test_the_first_words_of_a_long_title_count(self):
        with patch.object(catalog, 'known_titles', return_value=['Harry Potter and the Chamber of Secrets']):
            self.assertEqual(catalog.suggest('Hary Poter', 'ebook'), 'Harry Potter')

    def test_results_that_answer_the_query_stay(self):
        rows = [dict(title='Dune Messiah', author='Frank Herbert')]
        self.assertTrue(catalog.answers(rows, 'dune'))
        self.assertTrue(catalog.answers(rows, 'herbert'))
        self.assertFalse(catalog.answers(rows, 'Hary Poter'))


if __name__ == '__main__':
    unittest.main()
