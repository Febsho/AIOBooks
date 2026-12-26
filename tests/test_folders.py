"""Series folders for books, comics and audiobooks."""
import base64
import json
import unittest
from pathlib import Path

import library
from tests.test_covers import png
from tests.test_profiles import ProfileTests


class FolderTests(unittest.TestCase):
    setUp = ProfileTests.setUp
    sign_in = ProfileTests.sign_in
    ask = ProfileTests.ask

    def title(self, folder, title, kind='ebook', series='', owner='kid', cover=True):
        path = self.books / folder
        path.mkdir()
        suffix = {'ebook': 'story.pdf', 'comic': 'story.cbz', 'audio': 'story.mp3'}[kind]
        (path / suffix).write_bytes(b'%PDF' if kind == 'ebook' else b'file')
        meta = {'title': title, 'authors': ['Frank Herbert']}
        if series:
            meta['series'] = series
        (path / 'metadata.json').write_text(json.dumps(meta))
        if cover:
            (path / 'cover.png').write_bytes(png(80, 120, 40 if '1' in title or title.endswith('Dune') else 180))
        import profiles
        profiles.set_owners(path, [owner])
        return library._item_id(path)

    def test_two_titles_of_a_series_become_one_folder(self):
        first = self.title('Herbert - Dune [E-Book]', 'Dune', series='Dune')
        second = self.title('Herbert - Dune Messiah [E-Book]', 'Dune Messiah', series='Dune')
        lone = self.title('Herbert - Other [E-Book]', 'The Other', series='Other Cycle')
        data = self.ask(self.kid, '/library')
        folder, = [row for row in data['series'] if row.get('auto')]
        self.assertEqual(folder['title'], 'Dune')
        self.assertEqual(folder['kind'], 'ebook')
        self.assertEqual(set(folder['chapters']), {first, second})
        self.assertNotIn(lone, folder['chapters'])
        chapters = {item['id']: item['chapter'] for item in data['items'] if item.get('chapter')}
        self.assertEqual(chapters[first]['title'], 'Dune')
        self.assertTrue(chapters[second]['auto'])
        self.assertEqual(self.ask(self.kid, '/library/series/' + folder['id'])['gaps'], [])

    def test_comics_and_audiobooks_group_the_same_way(self):
        self.title('Saga 1 [Comic]', 'Saga 1', kind='comic')
        self.title('Saga 2 [Comic]', 'Saga 2', kind='comic')
        self.title('Dune [Audiobook]', 'Dune', kind='audio', series='Dune')
        self.title('Dune Messiah [Audiobook]', 'Dune Messiah', kind='audio', series='Dune')
        rows = self.ask(self.kid, '/library')['series']
        names = {(row['title'], row['kind']) for row in rows if row.get('auto')}
        self.assertEqual(names, {('Saga', 'comic'), ('Dune', 'audio')})

    def test_a_manual_folder_keeps_order_cover_and_stays_private(self):
        first = self.title('Herbert - Dune [E-Book]', 'Dune', series='Dune')
        second = self.title('Herbert - Messiah [E-Book]', 'Dune Messiah', series='Dune')
        extra = self.title('Herbert - Notes [E-Book]', 'Notes')
        self.ask(self.kid, '/folders', action='place', items=[extra], name='Dune')
        data = self.ask(self.kid, '/library')
        folder, = data['series']
        self.assertTrue(folder['custom'])
        self.assertEqual(set(folder['chapters']), {first, second, extra})
        self.ask(self.kid, '/folders', action='order', series=folder['id'], items=[extra, second, first])
        self.assertEqual(self.ask(self.kid, '/library')['series'][0]['chapters'], [extra, second, first])
        self.assertEqual(self.ask(self.kid, '/library/series/' + folder['id'])['series']['chapters'][0]['id'], extra)
        image = png(80, 120, 12)
        encoded = 'data:image/png;base64,' + base64.b64encode(image).decode()
        self.ask(self.kid, '/library/series/' + folder['id'] + '/covers', action='upload', image=encoded)
        with self.kid.get(folder['cover']) as response:
            self.assertEqual(response.data, image)
        self.ask(self.kid, '/library/series/' + folder['id'] + '/covers', action='member', item=first)
        with self.kid.get(folder['cover']) as response:
            self.assertEqual(response.data, (self.books / 'Herbert - Dune [E-Book]' / 'cover.png').read_bytes())
        self.ask(self.guest, '/folders', 200)
        self.assertEqual(self.ask(self.guest, '/library')['series'], [])
        self.ask(self.kid, '/folders', action='place', items=[second], name='')
        left = self.ask(self.kid, '/library')['series']
        self.assertEqual(len(left), 1)
        self.assertNotIn(second, left[0]['chapters'])
        standalone = next(item for item in self.ask(self.kid, '/library')['items'] if item['id'] == second)
        self.assertFalse(standalone.get('chapter'))

    def test_removing_an_automatic_title_leaves_the_rest_grouped(self):
        first = self.title('Herbert - Dune [E-Book]', 'Dune', series='Dune')
        second = self.title('Herbert - Messiah [E-Book]', 'Dune Messiah', series='Dune')
        third = self.title('Herbert - Children [E-Book]', 'Children of Dune', series='Dune')
        self.ask(self.kid, '/folders', action='place', items=[second], name='')
        data = self.ask(self.kid, '/library')
        folder, = data['series']
        self.assertEqual(set(folder['chapters']), {first, third})
        gone = next(item for item in data['items'] if item['id'] == second)
        self.assertFalse(gone.get('chapter'))
