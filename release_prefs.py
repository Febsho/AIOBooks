"""Filters and sorting of the release search, per profile and kind. The defaults change nothing.

Only what a release tells about itself is used: its name, size, source, language, age and seeders."""
import re
import time
from collections import Counter
from pathlib import Path

import metadata_prefs
import prefs_schema
import releases
from prefs_schema import field, number, tags

store = Path('/settings/release-prefs.json')

KINDS = dict(ebook='Books', audio='Audiobooks', comic='Comics', manga='Manga')
_PROTOCOLS = (('usenet', 'Usenet'), ('torrent', 'Torrents'), ('torbox', 'TorBox'), ('free', 'LibriVox and Gutenberg'))
_DEFAULT_SORT = ['match', 'language', 'keywords', 'format', 'protocol', 'cached', 'score']
_SORTS = (('match', 'Right title'), ('language', 'Language'), ('keywords', 'Preferred words'), ('format', 'Format'),
          ('protocol', 'Source type'), ('cached', 'Ready in TorBox'), ('score', 'Name similarity'),
          ('bitrate', 'Bitrate'), ('seeders', 'Seeders'), ('newest', 'Newest'), ('largest', 'Largest'),
          ('smallest', 'Smallest'))


def formats_of(kind):
    return releases._FORMATS['comic' if kind == 'manga' else kind]


def _fields(kind):
    names = formats_of(kind)
    fields = [field('formats', 'Formats', 'Best first. Releases naming only a format that is off are hidden.', 'order',
                    'Formats', list(names), [(x, x) for x in names]),
              field('unknownFormat', 'No format in the name', 'Many releases do not say what they contain.', 'select',
                    'Formats', 'show', [('show', 'Show'), ('hide', 'Hide')])]
    if kind == 'audio':
        fields.append(number('minBitrate', 'Minimum bitrate', 'Releases that state a lower one are hidden. 0 = no limit.',
                             'Formats', 320, 'kbps'))
    if kind in ('audio', 'ebook'):
        fields.append(field('abridged', 'Abridged editions', 'Releases whose name says they are shortened.', 'select',
                            'Formats', 'last', [('last', 'Show after unabridged'), ('hide', 'Hide'),
                                                ('normal', 'Treat like any other')]))
    fields += [number('minSize', 'Smallest size', '0 = no limit. Releases of unknown size stay.', 'Size', 100_000, 'MB'),
               number('maxSize', 'Largest size', '0 = no limit.', 'Size', 100_000, 'MB'),
               tags('requiredWords', 'Required words', 'A release must name at least one of these.', 'Keywords'),
               tags('excludedWords', 'Excluded words', 'A release naming one of these is hidden.', 'Keywords'),
               tags('preferredWords', 'Preferred words', 'Releases naming more of these come first.', 'Keywords'),
               field('myLanguagesOnly', 'Only my languages', 'Hide releases that state a language other than your main '
                     'or second one (set under Metadata).', 'toggle', 'Language', False),
               field('unstated', 'No language in the name', 'Most releases do not name their language.', 'select',
                     'Language', 'show', [('show', 'Show'), ('hide', 'Hide')]),
               field('protocols', 'Source types', 'Which kinds of source are used, the preferred one first.', 'order',
                     'Sources', [x for x, _ in _PROTOCOLS], list(_PROTOCOLS)),
               number('maxAge', 'Oldest post', 'Posts older than this are hidden. Sources that give no date stay. '
                      '0 = no limit.', 'Sources', 20_000, 'days'),
               number('minSeeders', 'Minimum seeders', 'For torrents that report them. 0 = no limit.', 'Sources', 10_000),
               field('dedup', 'Duplicates', 'The same post listed by several sources.', 'select', 'Results', 'smart',
                     [('smart', 'Same name and size'), ('name', 'Same name'), ('off', 'Show all')]),
               number('maxResults', 'Most results', '0 = no limit.', 'Results', 500),
               field('sort', 'Sort by', 'The first criterion decides; the next one settles ties.', 'order', 'Sorting',
                     list(_DEFAULT_SORT), list(_SORTS))]
    return fields


page = prefs_schema.Page(KINDS, _fields, lambda: store, 'release')
FIELDS, DEFAULTS = page.fields, page.defaults


def _everywhere(values):
    return {kind: {k: v for k, v in values(kind).items() if k in FIELDS[kind]} for kind in KINDS}


page.presets += [
    dict(id='default', label='Standard', hint='Everything is shown, best match first.', values=DEFAULTS),
    dict(id='quality', label='Best quality', hint='Unabridged and high bitrate first; large files win ties.',
         values=_everywhere(lambda kind: dict(abridged='hide',
                                              sort=['match', 'language', 'format', 'bitrate', 'largest', 'score']))),
    dict(id='small', label='Small files', hint='Compact releases first.',
         values=_everywhere(lambda kind: dict(sort=['match', 'language', 'format', 'smallest', 'score']))),
    dict(id='strict', label='My languages only', hint='Only releases that name your main or second language.',
         values=_everywhere(lambda kind: dict(myLanguagesOnly=True, unstated='hide'))),
]


def protocol(row):
    source = str(row.get('source') or '')
    if source.startswith('Usenet'):
        return 'usenet'
    if source.startswith(('Torrent', 'Host torrents')) or row.get('_torrentUrl'):
        return 'torrent'
    if source.startswith('TorBox'):
        return 'torbox'
    return 'free' if source.startswith(('LibriVox', 'Gutenberg')) else 'usenet'


def _named(text, wanted):
    text = ' ' + re.sub(r'[\W_]+', ' ', text.casefold()) + ' '
    return sum(1 for word in wanted if ' ' + re.sub(r'[\W_]+', ' ', word.casefold()).strip() + ' ' in text)


class Preferences:
    """One profile's choices for one search. `kind` is 'manga' for every release of a manga."""

    def __init__(self, manga=False):
        self.values = page.current()
        self.manga = manga
        self.languages = {kind: metadata_prefs.languages_of(kind) for kind in KINDS}

    def kind(self, row):
        if self.manga:
            return 'manga'
        found = row.get('kind')
        return found if found in KINDS else 'ebook'

    def of(self, row):
        return self.values[self.kind(row)]

    def hidden(self, row):
        """Why this release is filtered out, or None."""
        kind = self.kind(row)
        chosen = self.values[kind]
        title = str(row.get('title', ''))
        info = releases.facts(row)
        if protocol(row) not in chosen['protocols']:
            return 'source type'
        known = formats_of(kind)
        named = {x.upper() for x in releases._FORMAT.findall(title)} | {info['format']}
        named &= set(known)
        if named and not named & set(chosen['formats']) or not named and chosen['unknownFormat'] == 'hide':
            return 'format'
        if chosen.get('abridged') == 'hide' and info['edition'] == 'Gekürzt':
            return 'abridged'
        bitrate = int(info['bitrate'].split()[0]) if info['bitrate'] else 0
        if bitrate and bitrate < chosen.get('minBitrate', 0):
            return 'bitrate'
        size = info['size']
        if size and (size < chosen['minSize'] * 1_000_000 or chosen['maxSize'] and size > chosen['maxSize'] * 1_000_000):
            return 'size'
        if (chosen['requiredWords'] and not _named(title, chosen['requiredWords'])
                or _named(title, chosen['excludedWords'])):
            return 'keywords'
        language = '' if row.get('assumed') else row.get('lang') or ''
        mine = self.languages[kind]
        if chosen['myLanguagesOnly'] and mine and language and language not in mine:
            return 'language'
        if chosen['unstated'] == 'hide' and not language:
            return 'language not stated'
        if chosen['maxAge'] and row.get('published') and time.time() - row['published'] > chosen['maxAge'] * 86400:
            return 'age'
        if chosen['minSeeders'] and protocol(row) == 'torrent' and row.get('seeders') is not None \
                and row['seeders'] < chosen['minSeeders']:
            return 'seeders'
        return None

    def filter(self, rows):
        """(rows that pass, how many were hidden for each reason)."""
        kept, reasons = [], Counter()
        for row in rows:
            reason = self.hidden(row)
            if reason:
                reasons[reason] += 1
            else:
                kept.append(row)
        return kept, reasons

    def limit(self, rows):
        """At most the chosen number per kind. Returns (rows, how many were cut)."""
        counts, kept = Counter(), []
        for row in rows:
            kind, most = self.kind(row), self.of(row)['maxResults']
            counts[kind] += 1
            if not most or counts[kind] <= most:
                kept.append(row)
        return kept, len(rows) - len(kept)

    def key(self, row, prefer=()):
        """Smaller is better."""
        kind = self.kind(row)
        chosen = self.values[kind]
        info = releases.facts(row)
        match = row.get('match') or {}

        def language():
            code = row.get('lang')
            place = prefer.index(code) if code in prefer else len(prefer)
            return place, bool(row.get('assumed'))

        def fmt():
            order = chosen['formats']
            return order.index(info['format']) if info['format'] in order else len(order)

        def source():
            order = chosen['protocols']
            if order == DEFAULTS[kind]['protocols']:
                return 0
            found = protocol(row)
            return order.index(found) if found in order else len(order)

        criteria = dict(
            match=lambda: releases._SURE.get(match.get('status'), 1),
            language=language,
            keywords=lambda: -_named(str(row.get('title', '')), chosen['preferredWords']),
            format=fmt, protocol=source,
            cached=lambda: 0 if row.get('source') in ('TorBox Cache', 'TorBox Cloud') else 1,
            score=lambda: -match.get('score', 0),
            bitrate=lambda: -int(info['bitrate'].split()[0]) if info['bitrate'] else 0,
            seeders=lambda: -(row.get('seeders') or 0),
            newest=lambda: -(row.get('published') or 0),
            largest=lambda: -info['size'],
            smallest=lambda: info['size'] or 1 << 62)
        order = list(chosen['sort'])
        # Comics have no such choice, but keep the order they always had.
        if chosen.get('abridged', 'last') == 'last':
            after = next((order.index(x) + 1 for x in ('language', 'match') if x in order), 0)
            order.insert(after, 'abridged')
        criteria['abridged'] = lambda: info['edition'] == 'Gekürzt'
        key = []
        for name in order:
            found = criteria[name]()
            key.extend(found if isinstance(found, tuple) else (found,))
        return tuple(key)


def summary(reasons, cut=0):
    """What to tell the person, or nothing."""
    lines = []
    total = sum(reasons.values())
    if total:
        details = ', '.join(f'{count} {reason}' for reason, count in reasons.most_common())
        lines.append(f'{total} release{"" if total == 1 else "s"} hidden by your filters ({details}).')
    if cut:
        lines.append(f'{cut} more release{"" if cut == 1 else "s"} left out by your result limit.')
    return lines


def install(app):
    page.install(app, '/release-settings', 'release_settings_api')
