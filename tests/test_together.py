import time
import unittest

import bookmarks
import together

ITEM = 'a' * 32


class Badges(unittest.TestCase):
    def test_streak_pages_and_finished(self):
        day = lambda n, **row: (f'2026-3-{n}', {ITEM: dict(dict(seconds=60, pages=40, kind='ebook', hours={}), **row)})
        account = {'devices': {'one': dict([day(1), day(2)]), 'two': dict([day(3, hours={'2': 3700.0})])}}
        rows = {r['id']: r for r in together.badges(account, {'items': {ITEM: {'done': 1.0}}})}
        for key in ('first', 'streak3', 'pages100', 'done1', 'night'):
            self.assertTrue(rows[key]['earned'], key)
        self.assertFalse(rows['streak7']['earned'])
        self.assertEqual(rows['streak7']['value'], 3)

    def test_places_need_consent_on_both_sides(self):
        data = {'me': {}, 'friend': {'together': True, 'items': {ITEM: {'done': .4, 'at': 1}}},
                'quiet': {'items': {ITEM: {'done': .9, 'at': 1}}}}
        self.assertEqual(together.companions(data, ITEM, 'me'), [])
        data['me']['together'] = True
        self.assertEqual([r['name'] for r in together.companions(data, ITEM, 'me')], ['friend'])


class Quotes(unittest.TestCase):
    def test_older_apps_keep_the_quote(self):
        now = int(time.time() * 1000)
        row = dict(id='abcdefgh', item=ITEM, at=now - 10, created=now - 10, quote='A line', title='Book')
        account = {}
        bookmarks.merge(account, [bookmarks.clean(row, now)], now)
        old_app = {k: v for k, v in row.items() if k not in ('quote', 'title')}
        bookmarks.merge(account, [bookmarks.clean(dict(old_app, at=now, text='note'), now)], now)
        self.assertEqual((account['abcdefgh']['quote'], account['abcdefgh']['text']), ('A line', 'note'))


if __name__ == '__main__':
    unittest.main()
