"""The hosted web shell must keep navigation outside the page content, including on phones."""
import unittest
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VOID = {'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', 'param', 'source', 'track', 'wbr'}


class _Tree(HTMLParser):
    def __init__(self):
        super().__init__()
        self.stack = []
        self.errors = []
        self.ids = {}

    def handle_starttag(self, tag, attrs):
        ident = dict(attrs).get('id')
        if ident:
            self.ids[ident] = [name for name, _ in self.stack]
        if tag not in VOID:
            self.stack.append((tag, self.getpos()))

    def handle_endtag(self, tag):
        if tag in VOID:
            return
        for index in range(len(self.stack) - 1, -1, -1):
            if self.stack[index][0] == tag:
                if index != len(self.stack) - 1:
                    self.errors.append((tag, self.getpos(), self.stack[index + 1:]))
                del self.stack[index:]
                return
        self.errors.append((tag, self.getpos(), 'unexpected'))


class WebShellTests(unittest.TestCase):
    def test_navigation_closes_before_page_content(self):
        parser = _Tree()
        parser.feed((ROOT / 'index.html').read_text())
        parser.close()
        self.assertEqual(parser.errors, [])
        self.assertEqual(parser.stack, [])
        self.assertIn('sections', parser.ids)
        self.assertNotIn('dashboard', parser.ids['sections'])
        self.assertEqual(parser.ids['dashboard'][-1], 'body')
        self.assertEqual(parser.ids['adminPanel'][-1], 'body')
        self.assertEqual(parser.ids['discovery'][-1], 'body')
        html = (ROOT / 'index.html').read_text()
        self.assertIn('</nav></header>', html)
        self.assertLess(html.index('</nav></header>'), html.index('id="dashboard"'))
