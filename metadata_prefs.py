"""Metadata preferences of a profile: languages for everything, and options per kind of title.

Shared caches stay neutral: preferences are applied to each profile's own copy of a result, and
where they change what is asked upstream, they are part of that cache's key. The defaults change
nothing."""
import html
import re
from datetime import date
from pathlib import Path

import requests

import languages
import matching
import prefs_schema
from prefs_schema import field, number, tags, valid

store = Path('/settings/metadata-prefs.json')

KINDS = dict(general='All titles', ebook='Books', audio='Audiobooks', comic='Comics', manga='Manga')
LANGUAGE_NAMES = dict(de='German', en='English', fr='French', es='Spanish', it='Italian', pt='Portuguese',
                      nl='Dutch', pl='Polish', ru='Russian', uk='Ukrainian', ja='Japanese', ko='Korean',
                      zh='Chinese', ar='Arabic', hi='Hindi', sv='Swedish', da='Danish', no='Norwegian',
                      fi='Finnish', tr='Turkish')
_CODES = [(code, LANGUAGE_NAMES[code]) for code in languages.SUPPORTED]
_SAME = ('same', 'Same as general')
_MARKETS = dict(de=('Germany',), en=('US', 'UK'), fr=('France',))
_SECTIONS = dict(classics='Everyone Knows These', charts='Apple Books charts', catalog='Catalog shelves')
_COVERS = dict(ebook=('Open Library', 'Google Books', 'Apple Books'),
               audio=('Audible', 'Open Library', 'Google Books', 'Apple Books'),
               comic=('Open Library', 'Google Books', 'Apple Books'),
               manga=('AniList', 'MangaDex', 'Open Library', 'Google Books', 'Apple Books'))
_LOOKUP = (('Audible', 'Audible (US)'), ('Audible DE', 'Audible (Germany)'), ('Open Library', 'Open Library'))
_STORES = (('US', 'United States'), ('DE', 'Germany'), ('FR', 'France'), ('ES', 'Spain'), ('JP', 'Japan'),
           ('GB', 'United Kingdom'))
_ADULT = re.compile(r'\b(erotica?|erotic (?:fiction|literature|stories|romance|comics)|hentai|pornograph\w*|'
                    r'adult (?:content|comics|fiction)|sexually explicit|smut)\b', re.I)


def _fields(kind):
    if kind == 'general':
        return [field('language', 'Main language', 'Results, editions, releases, covers and descriptions in this language '
                      'come first.', 'select', 'Language', '', [('', 'No preference'), *_CODES]),
                field('secondLanguage', 'Second language', 'Comes right after the main language, before everything else.',
                      'select', 'Language', '', [('', 'None'), *_CODES])]
    fields = [field('language', 'Main language', 'Overrides the general choice for this kind.', 'select', 'Language',
                    'same', [_SAME, ('', 'No preference'), *_CODES]),
              field('secondLanguage', 'Second language', 'Overrides the general choice for this kind.', 'select',
                    'Language', 'same', [_SAME, ('', 'None'), *_CODES])]
    if kind != 'manga':
        fields.append(field('otherLanguages', 'Other languages', 'What happens to catalog titles known to be in neither '
                            'of your languages. Needs a main language; titles of unknown language always stay.',
                            'select', 'Language', 'after', [('after', 'Show after'), ('hide', 'Hide')]))
        fields.append(field('descriptions', 'Descriptions', 'When a title has no description in your languages, look one '
                            'up at Google Books.', 'select', 'Details', 'catalog',
                            [('catalog', 'As the catalog has them'), ('language', 'In my languages when available')]))
    else:
        fields.append(field('title', 'Series titles', 'Which title a manga is shown under.', 'select', 'Details',
                            'default', [('default', 'English, else Rōmaji'), ('romaji', 'Rōmaji')]))
    sorts = [('relevance', 'Best match'), ('newest', 'Newest first'), ('oldest', 'Oldest first'),
             ('rating', 'Best rated'), ('title', 'Title A–Z')]
    fields.append(field('sort', 'Search result order', 'Your languages still come first.', 'select', 'Search',
                        'relevance', sorts))
    if kind != 'manga':
        remote = 'Apple Books stores' if kind == 'audio' else 'Open Library'
        fields.append(field('catalogSource', 'Search catalog', 'Choose the source for title searches. Cached charts '
                            'only include titles already downloaded by the server.', 'select', 'Search', 'auto',
                            [('auto', 'Automatic'), ('remote', remote), ('charts', 'Apple Books charts (cached)')]))
    if kind == 'manga':
        fields.append(field('providers', 'Search catalogs', 'Asked in this order when you search for manga; the next one '
                            'only if the one before fails or finds nothing. Discovery shelves are shared by all profiles.',
                            'order', 'Search', ['anilist', 'jikan'], [('anilist', 'AniList'), ('jikan', 'MyAnimeList')]))
    if kind == 'audio':
        fields.append(field('stores', 'Audiobook stores', 'Apple stores asked when you search, in this order.', 'order',
                            'Search', [code for code, _ in _STORES], list(_STORES)))
    if kind != 'manga':
        sections = ('charts', 'catalog') if kind == 'comic' else ('classics', 'charts', 'catalog')
        fields.append(field('sections', 'Discovery shelves', 'Which groups of shelves appear, and in which order.',
                            'order', 'Shelves', list(sections), [(x, _SECTIONS[x]) for x in sections]))
    fields.append(field('catalogs', 'Custom catalogs', 'Match a title, author, subject or shelf name in Discover. '
                        'Empty catalogs stay hidden. Up to ten per media type.', 'catalogs', 'My catalogs', []))
    fields.append(tags('hiddenShelves', 'Hidden shelves', 'Shelves whose name contains one of these words.', 'Shelves'))
    fields.append(field('personal', 'Personal shelves', 'Suggestions based on your own library.', 'toggle', 'Shelves', True))
    fields.append(number('shelfSize', 'Titles per shelf', '0 shows everything.', 'Shelves', 100))
    fields.append(field('hideAdult', 'Hide adult titles', 'Titles the catalog marks as erotic or adult.', 'toggle',
                        'Content filters', False))
    fields.append(field('hideUnreleased', 'Hide unreleased titles', 'Titles announced for a later date.', 'toggle',
                        'Content filters', False))
    fields.append(tags('excludeWords', 'Hidden words', 'Titles or authors containing one of these words are left out.',
                       'Content filters'))
    fields.append(tags('excludeGenres', 'Hidden genres', 'Titles with a matching genre or subject are left out.',
                       'Content filters'))
    fields.append(number('minYear', 'Published since', 'Older titles are left out. Titles without a year stay. '
                         '0 shows all years.', 'Content filters', 2100))
    if kind != 'audio':
        fields.append(number('minRating', 'Minimum rating', 'Stars out of 5. Titles without a catalog rating stay. '
                             '0 shows all.', 'Content filters', 4, 'stars'))
    fields.append(field('covers', 'Online cover sources', 'For library titles without a good cover of their own. In the '
                        'default order all are compared and the best picture wins; once changed, the first source with a '
                        'match wins.', 'order', 'Covers', list(_COVERS[kind]), [(x, x) for x in _COVERS[kind]]))
    if kind != 'manga':
        fields.append(field('lookup', 'Library details from', 'Fills in missing details of new downloads and the "Auto" '
                            'lookup when editing a title. The default order starts with German Audible for German titles.',
                            'order', 'Details', [value for value, _ in _LOOKUP], list(_LOOKUP) + ([('Apple Books', 'Apple Books')] if kind == 'audio' else [])))
    fields.append(field('ratings', 'Show ratings', 'Public ratings on catalog titles.', 'toggle', 'Details', True))
    return fields


def _migrate(stored):
    """1.16.0 had one language per kind. One shared by every kind becomes the general one."""
    rows = {kind: dict(stored[kind]) if isinstance(stored.get(kind), dict) else {} for kind in KINDS}
    chosen = [rows[kind].get('language', '') for kind in KINDS if kind != 'general']
    shared = chosen[0] if len(set(chosen)) == 1 and not rows['general'] else ''
    for kind in KINDS:
        if kind == 'general':
            continue
        if shared:
            rows[kind].pop('language', None)
        elif not rows[kind].get('language'):
            rows[kind].pop('language', None)
    if shared:
        rows['general']['language'] = shared
    return rows


page = prefs_schema.Page(KINDS, _fields, lambda: store, 'metadata', version=2, migrate=_migrate)
FIELDS, DEFAULTS = page.fields, page.defaults
read, complete, schema = page.read, page.complete, page.schema


def _preset(ident, label, hint, values):
    return dict(id=ident, label=label, hint=hint, values=values)


def _everywhere(**values):
    return {kind: {k: v for k, v in values.items() if k in FIELDS[kind]} for kind in KINDS if kind != 'general'}


def _languages_preset(main, second, **values):
    rows = _everywhere(language='same', secondLanguage='same', **values)
    return dict(general=dict(language=main, secondLanguage=second), **rows)


def _german():
    rows = _languages_preset('de', 'en', otherLanguages='after', descriptions='language')
    for kind in ('ebook', 'audio'):
        rows[kind]['sections'] = ['charts', 'classics', 'catalog']
    return rows


PRESETS = page.presets
PRESETS += [
    _preset('default', 'Standard', 'The settings AIOBooks starts with.', DEFAULTS),
    _preset('german', 'German first', 'German editions, releases and store charts first, then English.', _german()),
    _preset('english', 'English', 'English editions and releases first; titles known to be in another language are hidden.',
            _languages_preset('en', '', otherLanguages='hide')),
    _preset('manga', 'Manga reader', 'Rōmaji series titles and MangaDex covers first.',
            dict(manga=dict(title='romaji', providers=['anilist', 'jikan'],
                            covers=['MangaDex', 'AniList', 'Open Library', 'Google Books', 'Apple Books']))),
    _preset('family', 'Family friendly', 'Adult titles are left out of every catalog.', _everywhere(hideAdult=True)),
]


def settings(kind):
    """The acting profile's settings for one kind, with the general languages filled in."""
    kind = kind if kind in KINDS and kind != 'general' else 'ebook'
    values = page.current()
    chosen = dict(values[kind])
    for ident in ('language', 'secondLanguage'):
        if chosen[ident] == 'same':
            chosen[ident] = values['general'][ident]
    return chosen


def value(kind, name):
    return settings(kind).get(name)


def languages_of(kind, chosen=None):
    """The preferred languages, best first. Without a kind: the general ones."""
    if chosen is None:
        chosen = settings(kind) if kind else page.current()['general']
    return tuple(dict.fromkeys(x for x in (chosen.get('language'), chosen.get('secondLanguage')) if x))


def custom(kind, name):
    """A changed provider order, or None while it is the default."""
    found = value(kind, name)
    return None if found is None or found == DEFAULTS.get(kind, DEFAULTS['ebook']).get(name) else tuple(found)


# ---- applying them to a profile's copy of a result ----

def _words(text):
    return ''.join(c if c.isalnum() else ' ' for c in str(text or '').casefold()).split()


def _year(row):
    found = re.match(r'\s*(\d{4})', str(row.get('year') or (row.get('metadata') or {}).get('Published') or ''))
    return int(found[1]) if found else 0


def _rating(row):
    rating = row.get('rating')
    return rating.get('average') or 0 if isinstance(rating, dict) else 0


def language_of(row):
    """A catalog title's language: what it states, else what its text suggests."""
    declared = str(row.get('language') or (row.get('metadata') or {}).get('Language') or '')
    if declared:
        found = languages.identify(dict(title='', source='', declared=declared))
        if found:
            return found
    return languages.catalog_language(row)


def _unreleased(row):
    meta = row.get('metadata') or {}
    if meta.get('Status') == 'Announced':
        return True
    published = str(meta.get('Published') or '')
    if re.fullmatch(r'\d{4}-\d{2}-\d{2}', published[:10]):
        return published[:10] > date.today().isoformat()
    return _year(row) > date.today().year


def allowed(row, chosen):
    """Whether the content filters leave this title in."""
    subjects = ' · '.join(str(x) for x in row.get('subjects') or [])
    if chosen.get('hideAdult') and _ADULT.search(subjects + ' · ' + str(row.get('title') or '')):
        return False
    if chosen.get('hideUnreleased') and _unreleased(row):
        return False

    def contains(text, wanted):
        text = ' ' + ' '.join(_words(text)) + ' '
        return any(_words(x) and ' ' + ' '.join(_words(x)) + ' ' in text for x in wanted)

    if contains(str(row.get('title') or '') + ' / ' + str(row.get('author') or ''), chosen.get('excludeWords') or ()):
        return False
    if contains(subjects, chosen.get('excludeGenres') or ()):
        return False
    if chosen.get('minYear') and 0 < _year(row) < chosen['minYear']:
        return False
    if chosen.get('minRating') and 0 < _rating(row) < chosen['minRating']:
        return False
    return True


def _present(row, chosen):
    changes = {}
    if row.get('kind') == 'manga' and chosen.get('title') == 'romaji':
        romaji = (row.get('metadata') or {}).get('Rōmaji')
        if romaji and romaji != row.get('title'):
            changes.update(title=romaji, aliases=list(dict.fromkeys([row['title'], *(row.get('aliases') or [])])))
            if 'short' in row:
                changes['short'] = romaji
    if not chosen.get('ratings', True) and row.get('rating'):
        changes['rating'] = None
    return dict(row, **changes) if changes else row


def book(kind, row):
    return _present(row, settings(kind))


_SORTS = dict(newest=lambda b: -_year(b), oldest=lambda b: _year(b) or 9999, rating=lambda b: -_rating(b),
              title=lambda b: _words(b.get('title')))


def books(kind, rows, q=None, language=None, hide=True):
    """Filtered, in the preferred languages first (or only). With `q`, titles that contain it stay ahead of those
    that do not. `language` is one the request asked for itself, which then wins over hiding."""
    chosen = settings(kind)
    preferred = languages_of(kind, chosen)
    if hide:
        rows = [b for b in rows if allowed(b, chosen)]
    if q is not None and chosen.get('sort') in _SORTS:
        rows = sorted(rows, key=_SORTS[chosen['sort']])
    if preferred:
        found = {id(b): language_of(b) for b in rows}
        if hide and chosen.get('otherLanguages') == 'hide' and language in (None, '', *preferred):
            rows = [b for b in rows if found[id(b)] in ('', *preferred)]
        typed = _words(q)

        def key(b):
            off = not set(typed) <= set(_words(b.get('title', '') + ' ' + (b.get('author') or '')))
            code = found[id(b)]
            return off, preferred.index(code) if code in preferred else len(preferred)

        rows = sorted(rows, key=key)
    return [_present(b, chosen) for b in rows]


def shelves(kind, groups, *, personal=False):
    """Apply discovery rules; only shared shelves participate in section ordering."""
    chosen = settings(kind)
    hidden = [x.casefold() for x in chosen.get('hiddenShelves') or ()]
    groups = [g for g in groups if not any(x in g[0].casefold() for x in hidden)]
    preferred = languages_of(kind, chosen)
    wanted = chosen.get('sections')
    if not personal and wanted is not None and (wanted != DEFAULTS[kind]['sections'] or preferred):
        def section(title):
            return 'charts' if 'Apple Books' in title else 'classics' if title == _SECTIONS['classics'] else 'catalog'
        markets = ['Apple Books · ' + name for code in preferred for name in _MARKETS.get(code, ())]

        def place(group):
            return markets.index(group[0]) if group[0] in markets else len(markets)

        picked = [group for name in wanted
                  for group in sorted((g for g in groups if section(g[0]) == name), key=place)]
        # Charts may still be loading: an empty page helps nobody.
        groups = picked if any(rows for _, rows in picked) else groups
    size = chosen.get('shelfSize')
    visible = [(title, books(kind, rows)) for title, rows in groups]
    custom = []
    for rule in [] if personal else chosen.get('catalogs', []):
        needle = rule['query'].strip().casefold()
        matches = {}
        for title, rows in visible:
            for row in rows:
                text = ' '.join(str(x or '') for x in (title, row.get('title'), row.get('author'),
                                                        *(row.get('subjects') or [])))
                if needle in text.casefold():
                    matches.setdefault(row['id'], row)
        if matches:
            custom.append((rule['name'].strip(), list(matches.values())))
    return [(title, rows[:size or None]) for title, rows in custom + visible]


def release_languages(kind, asked):
    """The languages to list first among releases when the search names none."""
    return () if asked else languages_of(kind)


def _description(title, author, code):
    """A description in this language from Google Books, for the same title by the same author."""
    import catalog
    surname = matching.tokens(matching.surname(author.split(',')[0]))
    try:
        data = catalog.get('https://www.googleapis.com/books/v1/volumes',
                           dict(q='intitle:"' + title + '" inauthor:"' + author.split(',')[0] + '"',
                                langRestrict=code, maxResults=5))
        for item in data.get('items') or []:
            info = item.get('volumeInfo') or {}
            text = ' '.join(html.unescape(re.sub('<[^>]+>', ' ', info.get('description') or '')).split())
            if (len(text) >= 80 and str(info.get('language') or '')[:2] == code
                    and matching.tokens(info.get('title')) == matching.tokens(title)
                    and set(surname) <= set(matching.tokens(' '.join(info.get('authors') or [])))):
                return text[:6000]
    except (requests.RequestException, ValueError, TypeError, AttributeError):
        pass
    return ''


def described(kind, row):
    """The title with a description in a preferred language, when asked for and one can be found."""
    chosen = settings(kind)
    preferred = languages_of(kind, chosen)
    if chosen.get('descriptions') != 'language' or not preferred or not row.get('title') or not row.get('author'):
        return row
    current = row.get('description') or ''
    have = languages.catalog_language(dict(description=current)) if current else ''
    for code in preferred:
        if current and have == code:
            break
        localized = row.get('localizedTitles') or {}
        names = [name for alias in languages.SUPPORTED[code][:2] for name in localized.get(alias, [])]
        found = _description((names or [row['title']])[0].split(' — ')[0], row['author'], code)
        if found:
            return dict(row, description=found)
    return row


def install(app):
    page.install(app, '/metadata-settings', 'metadata_settings_api')
