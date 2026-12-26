"""Offline regression tests for search, matching, recommendations and series lookups."""
import os
import time
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import requests
from flask import request

import app
import catalog
import chapters
import languages
import library
import matching
import providers
import ratings
import related
import releases
import saved
import searching
import series
import titles


def book(title='Dune', author='Frank Herbert', kind='audio', **fields):
    return dict(id=title, title=title, author=author, kind=kind, year=2020, metadata={}, **fields)


def post(title, source='X', kind='audio', **fields):
    return dict(id=title, title=title, source=source, kind=kind, size=10_000_000, **fields)


def product(title, author):
    return dict(title=title, authors=[dict(name=author)], asin='1234567890', release_date='2020',
                rating=dict(overall_distribution=dict(average_rating=4.5, num_ratings=75)))


def rating(target, row):
    ratings._audible_cached.cache_clear()
    with patch.object(ratings, 'request_json', return_value=dict(products=[row])):
        return ratings._audible_cached(target['title'], target['author'], '2020', 'com', 0)


class AlgorithmTests(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch('requests.sessions.Session.request', side_effect=AssertionError('unexpected network call')))
        for cache in (ratings._audible_cached, ratings._ol_cached, titles._editions):
            cache.cache_clear()
            self.addCleanup(cache.cache_clear)
        searching.forget()
        self.addCleanup(searching.forget)

    def assertNotRecommended(self, target, title, **fields):
        rows = matching.select([post(title, kind=target['kind'], **fields)], target)
        shown = releases.present(rows, target)
        self.assertFalse(any('★' in r['display']['description'] for r in shown), shown)

    def test_confirmed_releases(self):
        for target, title in [
            (book(), 'Frank Herbert - Dune (Unabridged) [2020] MP3'),
            (book('Dune: A Novel', kind='ebook'), 'Frank_Herbert_Dune_2020_EPUB'),
            (book('Dune: Book 2'), 'Frank Herbert - Dune_Teil_02 [2020]'),
            (book('Dune, Vol. 2'), 'Frank Herbert - Dune - Book 2 [2020]'),
            (book('The Expanse: Leviathan Wakes', 'James Corey'), 'James Corey - The Expanse - Leviathan Wakes [2020]'),
            (book(author='Herbert, Frank'), 'Frank Herbert - Dune [2020]'),
            (book(author='Jane Writer, Frank Herbert'), 'Frank Herbert - Dune [2020]'),
            (book('Dune Complete Collection'), 'Frank Herbert - Dune Complete Collection [2020]'),
        ]:
            with self.subTest(title=title, target=target):
                row, = releases.present(matching.select([post(title, kind=target['kind'])], target), target)
                self.assertEqual(row['match']['status'], 'confirmed')
                self.assertIn('★', row['display']['description'])

    def test_correct_ratings(self):
        row = product('Dune', 'Frank Herbert')
        for target in (book(author='Herbert, Frank'), book('Dune: A Novel'), book(author='Jane Writer, Frank Herbert')):
            with self.subTest(target=target):
                self.assertEqual(rating(target, row)['count'], 75)
        target = book('The Expanse: Leviathan Wakes', 'James Corey')
        split = dict(product('The Expanse', 'James Corey'), subtitle='Leviathan Wakes')
        self.assertEqual(rating(target, split)['count'], 75)

    def test_junk_and_sets(self):
        for suffix in (' - Sample', ' - Box Set 1-6', ' Complete Collection'):
            with self.subTest(suffix=suffix):
                self.assertNotRecommended(book(), 'Frank Herbert - Dune' + suffix + ' [2020]')
                self.assertIsNone(matching.match(post('Frank Herbert - Dune' + suffix + ' [2020]'), book()))

    def test_volume(self):
        for target, release in [('Dune, Vol. 2', 'Dune'), ('Dune: Book 2', 'Dune - Book 3')]:
            with self.subTest(target=target):
                self.assertNotRecommended(book(target), 'Frank Herbert - ' + release + ' [2020]')
        with self.subTest(underscores=True), patch.object(chapters, 'volume_map', return_value={'2': {'4'}}):
            hits = chapters.matching_rows([post('Berserk_v02.cbz', kind='comic')],
                                          book('Berserk', 'Kentaro Miura', 'manga'), ('4',))
            self.assertEqual([x['chapterVolume'] for x in hits], ['2'])
        target = book('Dune: Book 2')
        self.assertEqual(matching.match(post('Frank Herbert - Dune 2020'), target)['status'], 'edition')
        self.assertEqual(matching.select([post('Frank Herbert - Dune_Teil_03 [2020]')], target), [])

    def test_subtitle(self):
        target = book('The Expanse: Leviathan Wakes', 'James Corey')
        with self.subTest(source='release'):
            self.assertNotRecommended(target, 'James Corey - The Expanse - Calibans War [2020]')
        with self.subTest(source='rating'):
            self.assertIsNone(rating(target, product('The Expanse', 'James Corey')))
        for title in ('The Expanse: Book 1 - Leviathan Wakes', 'The Expanse: Leviathan Wakes (Book 1)'):
            with self.subTest(title=title):
                self.assertNotRecommended(book(title, 'James Corey'), 'James Corey - The Expanse - Book 1 - Calibans War [2020]')

    def test_inverted_author(self):
        target = book(author='Herbert, Frank')
        row = dict(title='Dune 2020', sourceAuthor='Frank Herbert')
        self.assertEqual(matching.match(row, target)['status'], 'confirmed')
        for person in ('Brian Herbert', 'Frank Sinatra'):
            with self.subTest(person=person):
                self.assertNotRecommended(target, 'Dune 2020', sourceAuthor=person)
                self.assertNotRecommended(target, person + ' - Dune 2020')
        with self.subTest(source='rating'):
            self.assertIsNone(rating(target, product('Dune', 'Brian Herbert')))

    def test_language(self):
        for title, own, declared, want in [
            ('It.epub', {'it'}, '', ''),
            ('Le.Comte.de.Monte.Cristo.French.epub', {'le', 'comte', 'de', 'monte', 'cristo'}, '', 'fr'),
            ('The English Patient', {'the', 'english', 'patient'}, 'english', 'en'),
            ('Dune', {'dune'}, 'de-DE', 'de'),
            ('Dune_EN.epub', {'dune'}, '', 'en'),
            ('Dune [English] German', {'dune'}, '', ''),
        ]:
            with self.subTest(title=title):
                self.assertEqual(languages.identify(post(title, declared=declared), own), want)

    def test_multiple_chapters(self):
        target = book('Berserk', 'Kentaro Miura', 'manga')

        def newznab(term, *args):
            if term in ('Berserk c001', 'Berserk c002'):
                yield post(term + '.cbz', kind='comic')

        payload = dict(kind='comic', catalogId='b', chapters='1,2', lang='en')
        with (patch.dict(os.environ, {}, clear=True), patch('orbit.search', return_value=[]),
              patch('connections.read', return_value={'sources': []}), patch('connections.own', return_value={}),
              patch.object(providers, 'prowlarr_ids', return_value={1: 'X'}), patch.object(providers, '_newznab', newznab),
              patch.object(chapters, 'volume_map', return_value={}) as maps,
              app.app.test_request_context('/search', method='POST', json=payload)):
            request.user = dict(catalog={'b': target})
            request.profile = ''
            result = app.search().json
            with self.subTest(numbers=True):
                self.assertEqual([r['chapterNumber'] for r in result['results']], ['1', '2'])
            with self.subTest(lazy=True):
                self.assertEqual(maps.call_count, 0)
        rows = [dict(id=k, volume_number=k) for k in range(1, 101)]
        with (self.subTest(path='feed'), patch.dict(chapters._cache, clear=True),
              patch.object(chapters.runtime, 'resolve', return_value=rows),
              patch.object(chapters, 'volume_map', return_value={'1': {'1'}}) as maps):
            chapters.feed(dict(adapter='en.example'), target, 'en', 0, ('1',))
            self.assertEqual(maps.call_count, 1)

    def test_mixed_formats(self):
        for title, kind in [('Frank Herbert - Dune German MP3', 'ebook'), ('Dune German PDF', 'audio'),
                            ('Dune_German_EPUB', 'audio')]:
            with self.subTest(title=title):
                self.assertFalse(providers.usable(title, kind))
        with self.subTest(stage='presentation'):
            self.assertNotRecommended(book(kind='ebook'), 'Frank Herbert - Dune German MP3 [2020]')
            self.assertFalse(releases.usable(post('Dune', fmt='EPUB')))
        for title, kind in [('Dune_MP3', 'audio'), ('Dune.epub', 'ebook'), ('Saga.PDF', 'comic'), ('Dune', 'audio')]:
            with self.subTest(title=title):
                self.assertTrue(providers.usable(title, kind))
                self.assertTrue(releases.usable(post(title, kind=kind)))

    def test_dead_cached_result(self):
        with patch.dict(providers._refs, clear=True):
            jobs = [('X', ('first',), lambda: [providers._result('Dune', 0, 'Usenet', ('nzb', 'mock'))])]
            first = searching.collect(jobs, 1)[0][0]
            self.assertEqual(searching.collect(jobs, 1)[0][0]['id'], first['id'])
            for _ in range(20_000):
                providers._result('other', 0, 'other', ('nzb', 'mock'))
            again = searching.collect(jobs, 1)[0][0]
            self.assertNotEqual(first['id'], again['id'])
            with patch.object(providers, '_fetch', return_value=b'<nzb/>'), patch('profiles.uses_host', return_value=True):
                self.assertEqual(providers.nzb(again['id']), b'<nzb/>')

    def test_catalog(self):
        with (self.subTest(path='catalog'), patch('catalog.apple', return_value=[book()]),
              patch('catalog.classics', return_value=[book('Dune Messiah')])):
            self.assertEqual(catalog.search('Dune', 'audio', 'global')[0]['title'], 'Dune')
        sequel = dict(title='Dune Messiah', id='audible:SEQUEL1234', language='english')
        with (self.subTest(path='recommendations'), patch.object(related.authors, 'lookup', return_value=[sequel]),
              patch.object(related.ratings, 'request_json', return_value={}) as req):
            related._audible('Dune', 'Frank Herbert', 'audio', '', 'en')
            req.assert_not_called()
        rows = [book('Moon River: A Novel', kind='ebook', popularity=1),
                book('A Guide to Moon River', kind='ebook', popularity=100)]
        with self.subTest(path='ranking'), patch('catalog.olsearch', return_value=rows):
            self.assertEqual(catalog.search('Moon River', 'ebook', 'global')[0]['title'], 'Moon River: A Novel')

    def test_german(self):
        self.assertEqual(matching.words('Über die Straße'), matching.words('Ueber die Strasse'))
        self.assertEqual(app.norm('ÜBER DIE STRAẞE'), app.norm('Uber die Strasse'))
        with self.subTest(upper=True):
            self.assertEqual(matching.queries('STRAẞE', 'ebook')[0][0], 'STRASSE')
        groups = [('s', [book('Über die Straße', 'Müller', 'ebook')])]
        with (self.subTest(fallback=True), patch('catalog.olsearch', return_value=[]),
              patch('catalog.storecharts.cached', return_value=[]), patch.dict(catalog._daily, {'ebook': (0, groups)})):
            self.assertEqual([r['title'] for r in catalog.search('Uber die Strasse', 'ebook', 'global')], ['Über die Straße'])

    def test_foreign_title(self):
        with patch('titles.requests.get') as get:
            edition = dict(title='Hund beißt Mann', language=['ger'])
            get.return_value.json.return_value = dict(docs=[dict(title='Dog Bites Man', editions=dict(docs=[edition]))])
            self.assertEqual(titles.localized('Man Bites Dog', 'A Writer', 'de'), [])
            self.assertEqual(titles.localized('Dog Bites Man', 'A Writer', 'de'), ['Hund beißt Mann'])

    def test_duplicates(self):
        rows = [post('Dune', 'Usenet'), post('Dune', 'TorBox Cache'), post('Dune', 'Usenet', 'ebook')]
        self.assertCountEqual([(r['kind'], r['source']) for r in releases.present(rows)],
                              [('audio', 'TorBox Cache'), ('ebook', 'Usenet')])
        sizes = [1_000_000, 980_000, 979_999, 0, 0]
        self.assertEqual([r['size'] for r in releases.unique([dict(post('Dune'), size=n) for n in sizes])],
                         [1_000_000, 979_999, 0])

    def test_recommendations(self):
        items = [book('Alpha'), book('Beta')]
        positions = {'Alpha': {'at': 2}, 'Beta': {'at': 1}}
        rows = [book(f'Choice {i}', cover='img') for i in range(40)]
        ready = {('audio', i['title'].lower(), i['author'], None, None, None): (time.monotonic() + 3600, r)
                 for i, r in zip(items, (rows, rows[30:]))}
        with patch.object(related, '_ready', ready), patch.object(related._pool, 'submit'):
            groups = related.personal(items, positions)
        self.assertEqual([len(g[1]) for g in groups], [30, 10])

    def test_cached_partial_failure(self):
        calls = []

        def search(name, kind, lang):
            calls.append(kind)
            if kind == 'audio':
                if calls.count(kind) == 1:
                    raise requests.Timeout()
                return [dict(book(), year=2099)]
            return []

        with (self.subTest(path='saved'), patch('catalog.search', side_effect=search),
              patch.object(saved, '_news_cache', {}), patch.object(saved, '_news_pending', {})):
            follows = [dict(name='Frank Herbert')]
            saved.news(follows)
            with patch.object(saved, 'time', SimpleNamespace(monotonic=lambda: time.monotonic() + 300)):
                self.assertEqual([b['title'] for b in saved.news(follows)], ['Dune'], calls)
        with (self.subTest(path='ratings'), patch.object(ratings, '_last', [0]),
              patch.object(ratings, 'request_json', side_effect=[requests.Timeout(), dict(summary=dict(average=4, count=42))]) as req):
            ratings._ol_cached('/works/OL1W', 0)
            again = ratings._ol_cached('/works/OL1W', 0)
            self.assertEqual(((again or {}).get('count'), req.call_count), (42, 2))

    def test_audible_retries_timeouts_and_caches_success(self):
        data = dict(products=[product('Dune', 'Frank Herbert')])
        with patch.object(ratings, 'request_json', side_effect=[requests.Timeout(), data]) as req:
            args = ('Dune', 'Frank Herbert', '2020', 'com', 0)
            self.assertIsNone(ratings._audible_cached(*args))
            self.assertEqual(ratings._audible_cached(*args)['count'], 75)
            self.assertEqual(ratings._audible_cached(*args)['count'], 75)
            self.assertEqual(req.call_count, 2)

    def test_series_scans(self):
        for n in (50, 100):
            paths = [Path('/local') / f'Chapter {i} [Manga]' for i in range(n)]
            folder = dict(id='s', title='Berserk', author='Kentaro Miura',
                          chapters=[dict(id=library._item_id(d)) for d in paths])
            visits = []

            def dirs():
                for path in paths:
                    visits.append(path)
                    yield SimpleNamespace(path=str(path))

            with (self.subTest(n=n), patch.object(library, 'directories', dirs),
                  patch.object(library, '_metadata', return_value={}), patch('profiles.visible', return_value=True),
                  patch.object(library, '_find_files', return_value=([('p.cbz', '.cbz')], None))):
                series.book_for(folder)
                self.assertLessEqual(len(visits), n)
