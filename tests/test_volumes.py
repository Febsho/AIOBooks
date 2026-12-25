import unittest
from unittest.mock import patch

import chapters

BOOK = dict(id='b', title='Berserk', author='Kentaro Miura', kind='manga', year=None, metadata={}, aliases=[])
VOLUMES = {'1': {'1', '2', '3'}, '2': {'4', '5'}}


def rows(*titles):
    return [dict(title=t, source='Usenet · x', size=1, id=t) for t in titles]


class VolumeTests(unittest.TestCase):
    def found(self, selected, *titles):
        with patch.object(chapters, 'volume_map', return_value=VOLUMES):
            return [x['title'] for x in chapters.matching_rows(rows(*titles), BOOK, selected)]

    def test_a_selected_chapter_finds_the_volume_that_holds_it(self):
        self.assertEqual(self.found(('2',), 'Berserk Vol 1', 'Berserk Vol 2'), ['Berserk Vol 1'])
        self.assertEqual(self.found(('4',), 'Berserk v02', 'Berserk v01'), ['Berserk v02'])

    def test_single_chapters_come_first_and_bundles_stay_out(self):
        self.assertEqual(self.found(('2',), 'Berserk Vol 1', 'Berserk Chapter 2', 'Berserk v01-05'),
                         ['Berserk Chapter 2', 'Berserk Vol 1'])

    def test_unknown_volumes(self):
        self.assertTrue(chapters.holds('1', ('1',), {}))
        self.assertFalse(chapters.holds('9', ('2',), {}))
        self.assertFalse(chapters.holds('7', ('2',), VOLUMES))


if __name__ == '__main__':
    unittest.main()
