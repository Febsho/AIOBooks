"""Covers inside files, larger pictures, and the choice between online matches. No network."""
import shutil
import struct
import subprocess
import tempfile
import unittest
import zipfile
import zlib
from pathlib import Path
from unittest.mock import patch

import covers
import library
import library_tools
import streaming


def png(width, height, colour=90):
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    rows = (b'\0' + bytes([colour]) * width) * height
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 0, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))


CONTAINER = '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>'
EPUB3 = '<item id="a" href="text.xhtml"/><item id="b" href="img/my%20cover.png" properties="svg cover-image"/>'


def epub(path, manifest=EPUB3, metadata='', image=None, name='OPS/img/my cover.png', head=''):
    with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED) as book:
        book.writestr('META-INF/container.xml', CONTAINER)
        book.writestr('OPS/book.opf', head + '<package xmlns="http://www.idpf.org/2007/opf"><metadata>' + metadata
                      + '</metadata><manifest>' + manifest + '</manifest></package>')
        book.writestr(name, png(500, 760) if image is None else image)


class Folder(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.folder = Path(temporary.name) / 'Writer - Story'
        self.folder.mkdir()
        cache = patch.object(covers, 'ROOT', Path(temporary.name) / 'covers')
        cache.start()
        self.addCleanup(cache.stop)


class EmbeddedCovers(Folder):
    def test_epub_cover_image_property(self):
        epub(self.folder / 'a.epub')
        self.assertEqual(library.own_cover(self.folder, 'ebook'), (png(500, 760), 500))

    def test_epub_2_cover_entry(self):
        epub(self.folder / 'a.epub', '<item id="c1" href="c.png"/>', '<meta name="cover" content="c1"/>', name='OPS/c.png')
        self.assertEqual(library.own_cover(self.folder, 'ebook')[1], 500)

    def test_epub_without_or_with_unsafe_cover(self):
        cases = dict(none=dict(manifest='<item id="a" href="b.png"/>'), text=dict(image=b'<svg/>'),
                     large=dict(image=bytes(covers.EMBEDDED_LIMIT + 1)),
                     entity=dict(head='<!DOCTYPE p [<!ENTITY a "b">]>'))
        for name, parts in cases.items():
            with self.subTest(name):
                path = self.folder / (name + '.epub')
                epub(path, **parts)
                self.assertIsNone(covers.embedded(path, covers.epub_image))

    def test_damaged_file_is_ignored(self):
        (self.folder / 'a.epub').write_bytes(b'PK\x03\x04nothing')
        self.assertEqual(library.own_cover(self.folder, 'ebook'), (None, 0))

    def test_the_answer_is_kept_until_the_file_changes(self):
        path = self.folder / 'a.epub'
        epub(path)
        library.own_cover(self.folder, 'ebook')
        with patch.object(covers, 'epub_image', side_effect=AssertionError):
            self.assertEqual(library.own_cover(self.folder, 'ebook')[1], 500)
        epub(path, image=png(600, 901))
        self.assertEqual(library.own_cover(self.folder, 'ebook')[1], 600)

    def test_first_comic_page(self):
        with zipfile.ZipFile(self.folder / 'a.cbz', 'w') as archive:
            archive.writestr('10.png', png(410, 600))
            archive.writestr('2.png', png(420, 600))
        self.assertEqual(library.own_cover(self.folder, 'comic')[1], 420)

    @unittest.skipUnless(shutil.which('ffmpeg'), 'ffmpeg is not installed')
    def test_picture_attached_to_audio(self):
        picture = self.folder / 'art.png'
        picture.write_bytes(png(480, 480))
        for name, codec in (('a.mp3', 'libmp3lame'), ('a.m4b', 'aac')):
            with self.subTest(name):
                path = self.folder / name
                subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', 'sine=duration=1', '-i', str(picture), '-map', '0:a',
                                '-map', '1:v', '-c:a', codec, '-c:v', 'copy', '-disposition:v:0', 'attached_pic', '-f',
                                'mp3' if name.endswith('mp3') else 'mp4', str(path)], check=True, timeout=30)
                self.assertEqual(covers.dimensions(covers.embedded(path, covers.audio_image)), (480, 480))
        path = self.folder / 'plain.mp3'
        subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', 'sine=duration=1', str(path)], check=True, timeout=30)
        self.assertIsNone(covers.embedded(path, covers.audio_image))

    def test_streamed_titles_are_never_read(self):
        record = dict(files=[dict(name='a.epub', size=9)], volumes=[])
        with patch.object(streaming, 'manifest', return_value=record), patch.object(streaming, 'local_copy') as copy:
            self.assertEqual(library.own_cover(self.folder, 'ebook'), (None, 0))
        copy.assert_not_called()

    def test_online_art_only_replaces_a_small_embedded_cover(self):
        def best(width, online):
            epub(self.folder / 'a.epub', image=png(width, width * 3 // 2))
            return library.best_cover(self.folder, 'ebook', lambda: online)
        large = [(dict(), png(800, 1200))]
        with patch.object(covers, 'ranked', side_effect=AssertionError):
            self.assertEqual(best(400, large), png(400, 600))
        self.assertEqual(best(200, large), png(800, 1200))
        self.assertEqual(best(201, [(dict(), png(100, 150))]), png(201, 301))
        self.assertEqual(best(202, None), png(202, 303))
        (self.folder / 'a.epub').unlink()
        self.assertIsNone(library.best_cover(self.folder, 'ebook', lambda: None))
        self.assertEqual(library.best_cover(self.folder, 'ebook', lambda: []), b'')

    def test_import_saves_the_embedded_cover(self):
        import app
        epub(self.folder / 'a.epub')
        with patch.object(covers, 'ranked', side_effect=AssertionError):
            app.add_cover(dict(kind='ebook', title='Story', author='Writer'), str(self.folder))
        self.assertEqual((self.folder / 'cover.png').read_bytes(), png(500, 760))


class LargerPictures(Folder):
    def test_open_library_large_first_under_a_new_name(self):
        covers.ROOT.mkdir()
        (covers.ROOT / '42.jpg').write_bytes(b'old')
        with patch.object(covers, 'read_image', return_value=b'new') as read, patch.object(covers, '_tasks', {}):
            book = dict(cover='https://covers.openlibrary.org/b/id/42-M.jpg')
            covers.preview(book)
            covers._tasks['42'][1].result(timeout=3)
            self.assertEqual(covers.preview(book), b'new')
        self.assertIn('/42-L.jpg', read.call_args.args[0])
        self.assertEqual((covers.ROOT / '42-l.jpg').read_bytes(), b'new')

    def test_audible_prefers_1024(self):
        rows = dict(products=[dict(asin='1', title='A', product_images={'500': 's', '1024': 'l'}),
                              dict(asin='2', title='B', product_images={'500': 's'})])
        with patch('ratings.request_json', return_value=rows) as ask:
            self.assertEqual([row['cover'] for row in library_tools.audible('A', 'com')], ['l', 's'])
        self.assertIn('1024', ask.call_args.args[1]['image_sizes'])

    def test_apple_art_is_requested_at_800(self):
        import catalog
        self.assertEqual(catalog.audio_doc(dict(artworkUrl100='https://is1-ssl.mzstatic.com/a.jpg/100x100bb.jpg'))['cover'],
                         'https://is1-ssl.mzstatic.com/a.jpg/800x800bb.jpg')

    def test_placeholder_is_rejected(self):
        import hashlib
        grey = png(300, 400)
        with patch('connections.fetch', return_value=grey):
            self.assertEqual(covers.image('https://books.google.com/x'), grey)
            with patch.object(covers, 'PLACEHOLDERS', {hashlib.md5(grey).hexdigest()}), self.assertRaises(ValueError):
                covers.image('https://books.google.com/x')


class Matching(unittest.TestCase):
    def test_other_spellings_of_the_same_work(self):
        manga = dict(title='One Piece, Vol. 1', author='Eiichiro Oda')
        for book, title, authors in (
                (dict(title='Dune', author='Frank Herbert'), 'Dune (Unabridged)', ['Frank Herbert']),
                (dict(title='Dune (Unabridged)', author='Frank Herbert'), 'Dune', ['Frank Herbert']),
                (dict(title='Der Schwarm', author='Frank Schätzing'), 'Der Schwarm (Ungekürzte Lesung)', ['Frank Schätzing']),
                (manga, 'One Piece Volume 1', ['Eiichiro Oda']), (manga, 'One Piece 01', ['Eiichirou Oda']),
                (manga, 'One Piece, Vol. 1', ['Oda Eiichiro']), (manga, 'One Piece, Vol. 1', ['ODA Eiichirō'])):
            with self.subTest(title=title, authors=authors):
                same = covers.identity(book, title, authors)
                self.assertTrue(0 < same < 1 or same == 1 and 'ō' in authors[0], same)

    def test_other_works_and_volumes(self):
        manga = dict(title='One Piece, Vol. 1', author='Eiichiro Oda', aliases=['ワンピース'])
        for title, author in (('One Piece, Vol. 2', 'Eiichiro Oda'), ('One Piece, Vol. 11', 'Eiichiro Oda'), ('One Piece', 'Eiichiro Oda'),
                              ('ワンピース', 'Eiichiro Oda'), ('ワンピース 2', 'Eiichiro Oda'), ('One Piece, Vol. 1', 'Boichi'), ('', 'Eiichiro Oda')):
            with self.subTest(title=title, author=author):
                self.assertFalse(covers.exact(manga, title, [author]))
        self.assertTrue(covers.exact(manga, 'ワンピース 1', ['Eiichiro Oda']))
        self.assertFalse(covers.exact(dict(title='One Piece', author='Eiichiro Oda'), 'One Piece, Vol. 3', ['Eiichiro Oda']))
        self.assertTrue(covers.exact(dict(title='1984', author='George Orwell'), '1984', ['George Orwell']))

    def search(self, book, images, **sources):
        names = ('audible', 'anilist', 'mangadex', 'openlibrary', 'google_books', 'apple_books')
        patches = [patch.object(covers, name, return_value=sources.get(name, [])) for name in names]
        for p in patches:
            p.start()
            self.addCleanup(p.stop)
        with patch.object(covers, 'image', side_effect=images.__getitem__):
            return [row['url'].rsplit('/', 1)[-1] for row, _ in covers.search_book(dict(dict(title='Story', author='A Writer'), **book))]

    def test_shape_language_and_identity_beat_plain_size(self):
        a, b = 'https://m.media-amazon.com/images/I/a.jpg', 'https://covers.openlibrary.org/b/id/b'
        square, tall = png(900, 900), png(600, 920)
        self.assertEqual(self.search(dict(kind='audio'), {a: square, b: png(1200, 1840)}, audible=[(a, 1, '')], openlibrary=[(b, 1, '')]), ['a.jpg', 'b'])
        self.assertEqual(self.search(dict(kind='ebook'), {a: square, b: tall}, google_books=[(a, 1, '')], openlibrary=[(b, 1, '')]), ['b', 'a.jpg'])
        self.assertEqual(self.search(dict(kind='ebook', language='de'), {a: png(700, 1070), b: tall},
                                     google_books=[(a, 1, 'english')], openlibrary=[(b, 1, 'ger')]), ['b', 'a.jpg'])
        self.assertEqual(self.search(dict(kind='ebook'), {a: tall, b: tall}, google_books=[(a, 1, '')], openlibrary=[(b, .8, '')]), ['a.jpg', 'b'])

    def test_audible_source_checks_the_work(self):
        rows = [dict(title='Story (Unabridged)', authors=[dict(name='A Writer')], cover='https://m.media-amazon.com/images/I/1.jpg', language='german'),
                dict(title='Another', authors=[dict(name='A Writer')], cover='x')]
        with patch.object(library_tools, 'audible', return_value=rows) as ask:
            found = list(covers.audible(dict(title='Story', author='A Writer', language='German'), ''))
        self.assertEqual([(url, language) for url, _, language in found], [('https://m.media-amazon.com/images/I/1.jpg', 'german')])
        self.assertEqual(ask.call_args.args[1], 'de')
        with patch.object(covers, 'audible') as audible, patch.object(covers, 'openlibrary', return_value=[]), \
                patch.object(covers, 'google_books', return_value=[]), patch.object(covers, 'apple_books', return_value=[]):
            covers.search_book(dict(kind='ebook', title='Story', author='A Writer'))
            audible.assert_not_called()


if __name__ == '__main__':
    unittest.main()
