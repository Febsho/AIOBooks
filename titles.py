"""The title a book carries in another language, so that a search can ask for that edition."""
from functools import lru_cache

import requests

import languages
import matching


# German editions that Open Library does not link to the English work.
KNOWN = {('de', 'a game of thrones'): ('Die Herren von Winterfell',),
         ('de', 'a clash of kings'): ('Der Thron der Sieben Königreiche',)}


@lru_cache(maxsize=2048)
def _editions(title, author, lang):
    # A failed request raises, so it is not remembered.
    params = dict(title=title, lang=lang, limit=3, fields='key,title,editions,editions.key,editions.title,editions.subtitle,editions.language')
    if author:
        params['author'] = author
    r = requests.get('https://openlibrary.org/search.json', params=params, timeout=6,
                     headers={'User-Agent': 'AIOBooks/1.0 (personal catalog)'})
    r.raise_for_status()
    codes = set(languages.SUPPORTED.get(lang, ())[:2])
    wanted = set(matching.words(title))
    found = []
    for work in r.json().get('docs') or []:
        # Only the work of exactly this title may rename it: "Dune Messiah" is another book.
        if not wanted or set(matching.words(matching.core(work.get('title')))) != wanted:
            continue
        for edition in (work.get('editions') or {}).get('docs') or []:
            name = (edition.get('title') or '').strip()
            if name and codes & set(edition.get('language') or []):
                sub = (edition.get('subtitle') or '').strip()
                found += [name + ' – ' + sub, name] if sub else [name]
    return tuple(dict.fromkeys(found))


def localized(title, author, lang):
    """Titles of the book in `lang`; nothing for English or when Open Library does not know one."""
    if lang in ('', None, 'en') or lang not in languages.SUPPORTED:
        return []
    known = KNOWN.get((lang, matching.core(title).casefold().strip()))
    if known:
        return list(known)
    try:
        return list(_editions(matching.core(title), matching.surname(author), lang))
    except (requests.RequestException, ValueError, AttributeError, TypeError) as error:
        print('localized title', type(error).__name__, flush=True)
        return []
