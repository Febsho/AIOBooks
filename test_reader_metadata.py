import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

import chapters
import library
import library_tools


class MatchingTests(unittest.TestCase):
    def test_the_requested_dune_volume_beats_sequels_and_other_books(self):
        def score(title, author='Frank Herbert'):
            return library_tools.relevance(dict(title=title, authors=[{'name': author}]),
                                           'Dune – Der Wüstenplanet', 'Frank Herbert')
        best = score('Der Wüstenplanet')
        for title, author in [('Die Kinder des Wüstenplaneten', 'Frank Herbert'),
                              ('Der Herr des Wüstenplaneten', 'Frank Herbert'),
                              ('Dune: House Atreides', 'Brian Herbert'),
                              ('Dune', 'Somebody Else')]:
            self.assertGreater(best, score(title, author), title)

    def test_auto_prefers_audible_and_falls_back_to_open_library(self):
        def lookup(provider, query, author=''):
            if provider == 'Open Library':
                yield dict(title='Story', authors=['A Writer'])
        with patch.object(library_tools, 'lookup', side_effect=lookup):
            rows = library_tools.search_auto('Story', 'A Writer', 'audio', 'en')
        self.assertEqual(rows[0][1], 'Open Library')


class ReaderTests(unittest.TestCase):
    def test_comic_pages_are_served_unchanged_in_natural_order(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'a.cbz'
            with zipfile.ZipFile(path, 'w') as archive:
                archive.writestr('10.jpg', b'\xff\xd8\xfften')
                archive.writestr('2.jpg', b'\xff\xd8\xfftwo')
            self.assertEqual(library._page_data(path, 'cbz', 0)[:2], (2, b'\xff\xd8\xfftwo'))


class ChapterListTests(unittest.TestCase):
    def test_series_total_is_merged_with_newer_chapters(self):
        def dex(path, **params):
            return {'volumes': {'1': {'chapters': {'x': {'chapter': '4'}, 'y': {'chapter': '2.5'}}}}}
        book = {'id': 'AniList:99', 'metadata': {'Chapters': 3}}
        with patch.object(chapters, 'dex_id', return_value='series'), patch.object(chapters, 'dex', side_effect=dex):
            self.assertEqual(chapters.known_numbers(book), ['1', '2', '2.5', '3', '4'])


class SourceListTests(unittest.TestCase):
    def test_pasted_address_forms_reach_the_list_file(self):
        full = 'https://host.example/sources/index.min.json'
        for value in (full, 'https://host.example/sources', 'host.example/sources/',
                      'aidoku://addSourceList?url=' + full):
            self.assertEqual(chapters.list_url(value), full, value)
        with self.assertRaises(ValueError):
            chapters.list_url('http://host.example/sources')


if __name__ == '__main__':
    unittest.main()
