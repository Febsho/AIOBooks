import unittest
from unittest.mock import patch

import authors
import catalog
import related


def node(key, title, year, kind='MANGA', relations=(), form='MANGA', **more):
    return dict(id=key, type=kind, format=form, isAdult=False, title=dict(english=title, romaji=title, native=None), synonyms=[],
                startDate=dict(year=year, month=1, day=1), status='FINISHED', volumes=more.get('volumes'), chapters=None,
                genres=['Action'], staff=dict(edges=[]), stats={}, popularity=more.get('popularity', 0),
                relations=dict(edges=[dict(relationType=r, node=n) for r, n in relations]))


class RelatedTest(unittest.TestCase):
    def setUp(self):
        related._lookup.cache_clear()
        related._mangaka.cache_clear()

    def test_series_name(self):
        for title, name in {'Tokyo Ghoul · Volume 3': 'Tokyo Ghoul', 'One Piece Vol. 5': 'One Piece', 'Saga #12': 'Saga',
                            'Book Lovers': 'Book Lovers', '1984': '1984', 'Naruto · Chapter 7.5': 'Naruto'}.items():
            self.assertEqual(related.base(title), name)

    def test_manga_order_follows_publication_and_skips_other_media(self):
        first = node(1, 'First', 2000, volumes=3)
        media = node(2, 'Second', 2005, relations=[('PREQUEL', first), ('SEQUEL', node(3, 'Third', 2010)),
                                                    ('SEQUEL', node(4, 'Series', 2006, 'ANIME', form='TV')),
                                                    ('SIDE_STORY', node(5, 'Novel', 2006, form='NOVEL')),
                                                    ('SPIN_OFF', node(6, 'Extra', 2007))])
        media['recommendations'] = dict(nodes=[dict(mediaRecommendation=node(9, 'Similar', 2001)), dict(mediaRecommendation=None)])
        with patch.object(related, '_anilist', return_value=dict(Media=media)):
            found = related.lookup('', 'Second · Volume 4', '', 'manga')
        self.assertEqual([[(w['number'], w['title']) for w in g['works']] for g in found['order']],
                         [[(1, 'First'), (2, 'Second'), (3, 'Third')], [(None, 'Extra')]])
        self.assertEqual(found['order'][0]['works'][0]['label'], 'Main story · 3 volumes')
        self.assertEqual([b['title'] for b in found['similar']], ['Similar'])

    def test_a_different_search_result_is_not_taken(self):
        with patch.object(related, '_anilist', return_value=dict(Media=node(1, 'Something else', 2000))):
            self.assertEqual(related.lookup('', 'My comic', '', 'manga'), dict(order=[], similar=[], source=''))

    def test_failure_is_empty_and_not_remembered(self):
        with patch.object(related, '_anilist', side_effect=RuntimeError):
            self.assertEqual(related.lookup('', 'First', '', 'manga')['order'], [])
        with patch.object(related, '_anilist', return_value=dict(Media=node(1, 'First', 2000))):
            self.assertEqual(len(related.lookup('', 'First', '', 'manga')['order']), 1)

    def test_comic_volumes(self):
        docs = [dict(key=f'/works/OL{n}W', title=t, subtitle=s, author_name=['A Writer'], cover_i=n) for n, (t, s) in enumerate(
            [('Saga', 'Volume Two'), ('Saga, Vol. 1', None), ('Saga, Compendium One', None), ('The Saga of X, Vol. 3', None)], 1)]
        with patch.object(catalog, 'get', return_value=dict(docs=docs)):
            found = related.lookup('', 'Saga #2', 'A Writer', 'comic')
        self.assertEqual([w['title'] for w in found['order'][0]['works']], ['Saga, Vol. 1', 'Saga, Vol. 2'])

    def test_ebooks_stay_ebooks(self):
        def book(n):
            return dict(id=f'audible:{n}', kind='audio', title=f'Part {n}', author='A', series='S', number=n, votes=9, cover='',
                        metadata=dict(Narrator='N', Published='2001-01-01'))
        with patch.object(authors, 'lookup', return_value=[book(2), book(1)]), patch.object(related.ratings, 'request_json', return_value={}):
            found = related.lookup('', 'Part 1', 'A', 'ebook')
        self.assertEqual([(w['book']['id'], w['book']['kind'], 'Narrator' in w['book']['metadata']) for w in found['order'][0]['works']],
                         [('ebook:audible:1', 'ebook', False), ('ebook:audible:2', 'ebook', False)])

    def test_mangaka_spelling_and_roles(self):
        person = dict(id=7, name=dict(full='Eiichirou Oda', native='尾田栄一郎'), description='~!secret!~ **Known**', image={}, siteUrl='u',
                      staffMedia=dict(edges=[dict(staffRole='Story & Art', node=node(1, 'One', 2000)),
                                             dict(staffRole='Assistant (Art)', node=node(2, 'Two', 2000))]))
        def answer(query, variables):
            return dict(Staff=person) if 'id' in variables else dict(Page=dict(staff=[person]))
        with patch.object(related, '_anilist', side_effect=answer):
            found = related.mangaka('Eiichiro Oda')
            self.assertEqual(related.mangaka('Somebody Different')['books'], [])
        self.assertEqual([b['title'] for b in found['books']], ['One'])
        self.assertNotIn('secret', found['about']['description'])


if __name__ == '__main__':
    unittest.main()
