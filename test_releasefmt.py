import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

from flask import Flask, request

import releasefmt

ROWS = [dict(title='Author - Story Unabridged M4B 64kbps', size=600_000_000, source='Usenet · A', lang='de', kind='audio'),
        dict(title='Author - Story MP3 abridged', size=90_000_000, source='Usenet · B', lang='en', kind='audio'),
        dict(title='Story sample', size=1_000_000, source='TorBox Cache', lang='', kind='audio')]


def rules(**changes):
    return releasefmt.clean(changes)


def titles(result):
    return [s['facts']['title'] for s in result[0]]


class FormatterTests(unittest.TestCase):
    def show(self, template, row=0):
        data = dict(release={**releasefmt.facts(ROWS[row]), 'preferred': ''}, book=dict(title='Story', year=''))
        return releasefmt.render(template, data)

    def test_variables_and_modifiers(self):
        self.assertEqual(self.show('{release.format} {release.size::bytes} {release.language::upper}'), 'M4B 600.0 MB DE')
        self.assertEqual(self.show("{release.title::truncate(6)} {book.year::default('?')}"), 'Author… ?')
        self.assertEqual(self.show("{release.title::replace(' - ',': ')::lower::truncate(13)}"), 'author: story…')

    def test_conditions_and_tools(self):
        template = '{release.language::=de["German {release.format}"||"Other"]}'
        self.assertEqual(self.show(template), 'German M4B')
        self.assertEqual(self.show(template, 1), 'Other')
        self.assertEqual(self.show('{release.size::>500MB::and::release.language::=de["big"||"small"]}'), 'big')
        self.assertEqual(self.show('A{? · {release.year}?}{? · {release.quality}?}'), 'A · UNABRIDGED')
        self.assertEqual(self.show('one{tools.newLine}two{tools.newLine}{release.language::exists[""||"{tools.removeLine}"]}three', 2), 'one\ntwo')
        self.assertEqual(self.show('{release.quality::~bridged["{release.quality::exists["yes"||"no"]}"||""]}'), 'yes')

    def test_mistakes_are_reported(self):
        for template in ('{release.title', '{release.nope}', '{release.title::nope}', '{release.__class__}'):
            with self.assertRaises(releasefmt.RuleError):
                self.show(template)


class CleanNameTests(unittest.TestCase):
    def test_release_names_become_readable(self):
        for raw, name, extra in (
                ('Brandon.Sanderson.-.Mistborn.01.-.The.Final.Empire.2006.UNABRIDGED.M4B-GRP',
                 'Brandon Sanderson – Mistborn 01 – The Final Empire', dict(year='2006', edition='Ungekürzt')),
                ('Frank Herbert - Der Wüstenplanet - gelesen von Jürgen Holdorf (2015) Hörbuch German 128kbps MP3',
                 'Frank Herbert – Der Wüstenplanet', dict(narrator='Jürgen Holdorf', bitrate='128 kbps', year='2015')),
                ('Frank Herbert - Dune (2015) gelesen von Jürgen Holdorf German 128kbps MP3',
                 'Frank Herbert – Dune', dict(narrator='Jürgen Holdorf', year='2015')),
                ('[1/12] - "George Orwell - 1984.part01.rar" yEnc (1/99)', 'George Orwell – 1984', dict(year=''))):
            parsed = releasefmt.parse(raw)
            self.assertEqual(parsed['clean'], name)
            for key, value in extra.items():
                self.assertEqual(parsed[key], value, raw)

    def test_default_layout(self):
        row = dict(title='Frank.Herbert.-.Dune.UNABRIDGED.M4B.64kbps-GRP', size=610_000_000, source='Usenet · SceneNZBs',
                   lang='de', kind='audio', match=dict(status='confirmed', sourceYears=[]))
        with tempfile.TemporaryDirectory() as tmp, patch.object(releasefmt, 'PATH', Path(tmp) / 'r.json'):
            shown = releasefmt.apply('me', [row], dict(title='Dune', author='Frank Herbert', kind='audio'))[0][0]['display']
        self.assertEqual(shown, dict(name='Dune – Frank Herbert',
                                     description='M4B · 64 kbps · Ungekürzt · 610.0 MB\n🇩🇪 Deutsch\nSceneNZBs'))


class TitleWordTests(unittest.TestCase):
    def test_words_of_the_title_are_kept(self):
        for name in ('Digital Fortress', 'The English Patient', 'The Complete Sherlock Holmes', 'The German Girl'):
            self.assertEqual(releasefmt.parse('Some Author - ' + name)['clean'], 'Some Author – ' + name)

    def test_the_same_words_as_tags_are_removed(self):
        for release in ('Some Author - Story German', 'Some Author - Story [German]', 'Some.Author.-.Story.GERMAN.2020.MP3-GRP',
                        'Some Author - Story German Retail EPUB', 'Some Author - Story (Retail) 2019'):
            self.assertEqual(releasefmt.parse(release)['clean'], 'Some Author – Story', release)


class AIOStreamsNameTests(unittest.TestCase):
    def test_copied_template_renders(self):
        data = releasefmt._data(dict(facts=releasefmt.facts(dict(title='A - B M4B', size=2_000_000, source='Usenet · X')),
                                     preferred=''), None)
        text = releasefmt.render('{addon.name} {stream.title} {stream.size::bytes}{stream.resolution::exists[" x"||""]}'
                                 '{? [{service.shortName}]?}{? {stream.seeders}?}', data)
        self.assertEqual(text, 'Usenet A – B 2.0 MB [Usenet]')


class FilterTests(unittest.TestCase):
    def test_regex_filters_and_preference(self):
        self.assertEqual(titles(releasefmt.select(rules(excludedRegex=['sample']), ROWS))[-1], ROWS[1]['title'])
        self.assertEqual(titles(releasefmt.select(rules(requiredRegex=['mp3']), ROWS)), [ROWS[1]['title']])
        streams, hidden = releasefmt.select(rules(preferredRegex=['/* Short */ \\babridged']), ROWS)
        self.assertEqual((streams[0]['preferred'], streams[0]['facts']['title'], hidden), ('Short', ROWS[1]['title'], 0))

    def test_expressions(self):
        def run(**changes):
            return titles(releasefmt.select(rules(**changes), ROWS))
        self.assertEqual(run(excludedExpressions=["size(streams, '0B', '20MB')"]), [r['title'] for r in ROWS[:2]])
        self.assertEqual(run(requiredExpressions=["count(language(streams,'fr')) > 0 ? language(streams,'fr') : language(streams,'en')"]), [ROWS[1]['title']])
        self.assertEqual(run(preferredExpressions=["sort(streams,'size','asc')", ])[0], ROWS[0]['title'])
        self.assertEqual(run(requiredExpressions=["slice(sort(negate(title(streams,'sample'), streams),'size','asc'),0,1)"]), [ROWS[1]['title']])

    def test_expressions_cannot_reach_python(self):
        for text in ('__import__("os")', 'streams.__class__', '[x for x in streams]', 'open("/etc/passwd")',
                     '10**10**10', '"a"*10**9', 'lambda: 1', 'streams[0]'):
            with self.assertRaises(releasefmt.RuleError, msg=text):
                releasefmt.select(rules(excludedExpressions=[text]), ROWS)

    def test_slow_regex_is_stopped(self):
        rows = [dict(title='a' * 40 + '!')]
        started = time.time()
        try:
            releasefmt.select(rules(excludedRegex=['(a|a?)+$']), rows)
        except releasefmt.RuleError:
            pass
        self.assertLess(time.time() - started, 2)


class AccountTests(unittest.TestCase):
    def test_saved_per_account_and_broken_rules_keep_results(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(releasefmt, 'PATH', Path(tmp) / 'rules.json'):
            app = Flask(__name__)
            app.before_request(lambda: setattr(request, 'user', {'username': 'me', 'results': {}}))
            releasefmt.install(app)
            client = app.test_client()
            reply = client.post('/rules', json={'action': 'save', 'rules': {'name': '{release.format}', 'excludedRegex': ['sample']}})
            self.assertEqual((reply.status_code, reply.json['hidden']), (200, 1))
            self.assertEqual(client.post('/rules', json={}).json['rules']['name'], '{release.format}')
            self.assertEqual(client.post('/rules', json={'action': 'save', 'rules': {'excludedRegex': ['(']}}).status_code, 400)
            found, hidden, warning = releasefmt.apply('me', [dict(r) for r in ROWS])
            self.assertEqual((found[0]['display']['name'], hidden, warning), ('M4B', 1, ''))
            plain = releasefmt.apply('other', ROWS)
            self.assertEqual((len(plain[0]), plain[1], plain[2]), (3, 0, ''))
            self.assertNotIn('Unabridged', plain[0][0]['display']['name'])
            releasefmt.save('me', rules(name='{release.nope}'))
            self.assertIn('ignored', releasefmt.apply('me', ROWS)[2])

    def test_broken_template_keeps_the_filters(self):
        stored = rules(name='{release.nope}', excludedRegex=['sample'])
        plain = rules()
        rows = [dict(title=t, size=1, source='Usenet · A', lang='', kind='audio') for t in ('Book', 'Book sample')]
        with patch.object(releasefmt, 'load', lambda user: dict(stored if user else plain)):
            shown, hidden, warning = releasefmt.apply('me', rows)
        self.assertEqual(([x['title'] for x in shown], hidden), (['Book'], 1))
        self.assertIn('layout', warning)


if __name__ == '__main__':
    unittest.main()
