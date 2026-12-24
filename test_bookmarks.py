import json
import secrets
import tempfile
import time
import unittest
import uuid
import zipfile
from pathlib import Path
from unittest.mock import patch

import app
import bookmarks
import library

ITEM = 'a' * 32


def mark(**fields):
    now = int(time.time() * 1000)
    return dict(dict(id=str(uuid.uuid4()), item=ITEM, file=0, page=4, count=20, place=.2, label='Page 5',
                     text='', created=now, at=now), **fields)


class Bookmarks(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.store = Path(folder.name) / 'bookmarks.json'
        self.enterContext(patch.object(bookmarks, 'store', self.store))
        self.enterContext(patch.dict(app.sessions, {}))
        self.phone, self.desktop, self.other = (self.profile(n) for n in ('alice', 'alice', 'bob'))

    def profile(self, name):
        client = app.app.test_client()
        sid = secrets.token_urlsafe(16)
        app.sessions[sid] = dict(username=name, until=time.time() + 60)
        client.set_cookie('sid', sid)
        return client

    def sync(self, client, *changes, status=200):
        response = client.post('/bookmarks', json=dict(changes=list(changes)))
        self.assertEqual(response.status_code, status, response.get_data(as_text=True))
        return {row['id']: row for row in response.json.get('bookmarks', [])}

    def test_devices_of_a_profile_share_several_bookmarks_and_others_see_none(self):
        first, second = mark(text='A thought\nin two lines'), mark(page=9, place=.45)
        self.sync(self.phone, first, second)
        self.assertEqual(self.sync(self.desktop), {first['id']: first, second['id']: second})
        self.assertEqual(self.sync(self.other), {})
        self.assertEqual(app.app.test_client().post('/bookmarks', json={}).status_code, 401)

    def test_newest_edit_wins_and_deleted_bookmarks_stay_deleted(self):
        row = mark(text='old')
        self.sync(self.phone, row)
        edited = dict(row, text='new', at=row['at'] + 2)
        self.sync(self.desktop, edited)
        self.assertEqual(self.sync(self.phone, dict(row, text='late', at=row['at'] + 1))[row['id']]['text'], 'new')
        self.sync(self.phone, dict(id=row['id'], at=row['at'] + 3, deleted=True))
        self.assertTrue(self.sync(self.desktop, edited)[row['id']]['deleted'])

    def test_a_clock_that_runs_ahead_is_limited(self):
        row = mark(at=int(time.time() * 1000) + 10**9)
        self.assertLess(self.sync(self.phone, row)[row['id']]['at'], time.time() * 1000 + 120_000)

    def test_rejects_bad_rows_without_storing_anything(self):
        for bad in (dict(item='../x'), dict(place=2), dict(place='1'), dict(page=-1), dict(at=0), dict(id='x'),
                    dict(text=5), dict(file=True)):
            self.sync(self.phone, mark(), mark(**bad), status=400)
        self.assertFalse(self.store.exists())

    def test_deleting_a_profile_removes_its_bookmarks(self):
        self.sync(self.phone, mark())
        self.sync(self.other, mark())
        names = json.loads(self.store.read_text())
        self.assertEqual(set(names), {'alice', 'bob'})
        with patch.object(app.profiles, 'forget'), patch.object(app, 'persist'):
            for module in ('sync', 'stats', 'trackers', 'saved'):
                self.enterContext(patch.object(getattr(app, module), 'store', self.store.with_name(module + '.json')))
            self.enterContext(patch.object(app.releasefmt, 'PATH', self.store.with_name('rules.json')))
            app.forget_profile('alice')
        self.assertEqual(set(json.loads(self.store.read_text())), {'bob'})


class Contents(unittest.TestCase):
    def test_comic_chapters_come_from_folders_names_and_comicinfo(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'a.cbz'
            with zipfile.ZipFile(path, 'w') as archive:
                for name in ('Ch 1/01.jpg', 'Ch 1/02.jpg', 'Ch 2/01.jpg', 'Ch 10/01.jpg'):
                    archive.writestr(name, b'x')
                archive.writestr('ComicInfo.xml', '<Pages><Page Image="1" Bookmark="Q &amp; A"/></Pages>')
            self.assertEqual([(c['page'], c['title']) for c in library._contents(path, 'cbz', None)],
                             [(0, 'Ch 1'), (1, 'Q & A'), (2, 'Ch 2'), (3, 'Ch 10')])


if __name__ == '__main__':
    unittest.main()
