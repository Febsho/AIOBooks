"""One field for the server owner: recognize what was pasted and fill in the rest."""
import re
from urllib.parse import parse_qs, unquote, urlsplit, urlunsplit

import connections

_UUID = re.compile(r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}', re.I)


def _host_of(url):
    return (urlsplit(url).hostname or '').lower()


def _preset(address):
    """A provider typed by name or host, such as "NZBgeek"."""
    wanted = re.sub(r'[^a-z0-9]', '', address.lower())
    for name, url in connections.presets.items():
        if wanted in (re.sub(r'[^a-z0-9]', '', name.lower()), re.sub(r'[^a-z0-9]', '', _host_of(url))):
            return name, url


def _usenet(address):
    wanted = re.sub(r'[^a-z0-9]', '', address.lower())
    for name, host in connections.servers.items():
        if wanted == re.sub(r'[^a-z0-9]', '', name.lower()):
            return host


def plan(address, key, username, password):
    """The connections to try, most likely first, as the form would send them."""
    address, key, username = address.strip(), key.strip(), username.strip()
    parsed = urlsplit(address) if '://' in address else None
    port = None
    if parsed and parsed.scheme in ('nntp', 'nntps', 'news'):
        username = username or unquote(parsed.username or '')
        password = password or unquote(parsed.password or '')
        address, port, parsed = parsed.hostname or '', parsed.port, None
    elif not parsed:
        found = re.fullmatch(r'([a-z0-9.-]+):(\d{1,5})', address, re.I)
        if found and (username or found[2] in ('119', '563', '443')):
            address, port = found[1], int(found[2])
    if username or _usenet(address) or address.lower().startswith('news.'):
        host = _usenet(address) or address.lower()
        if not username or not (password or key):
            raise RuntimeError('This is a Usenet server: enter its username and password too.')
        return [dict(type='server', host=host, port=port or 563, username=username, key=password or key, connections=8)]
    if 'torbox' in address.lower() or not address:
        secret = key or (address if _UUID.fullmatch(address) else '')
        if not address and not _UUID.fullmatch(secret):
            raise RuntimeError('Enter the address that belongs to this key.')
        return [dict(type='torbox', key=secret)]
    if _UUID.fullmatch(address):
        return [dict(type='torbox', key=address)]
    preset = not parsed and _preset(address)
    if preset:
        if not key:
            raise RuntimeError('Enter your API key for ' + preset[0] + '.')
        return [dict(type='indexer', name=preset[0], url=preset[1], key=key)]
    url = address if parsed else 'https://' + address
    split = urlsplit(url)
    if not split.hostname or split.username is not None:
        raise RuntimeError('This address cannot be used.')
    # A copied feed link often carries the key.
    query = parse_qs(split.query)
    key = key or next((v[0] for k, v in query.items() if k.lower() in ('apikey', 'api_key')), '')
    if not key:
        raise RuntimeError('Enter the API key for this address.')
    url = urlunsplit((split.scheme, split.netloc, split.path, '', '')).rstrip('/')
    # A link copied from the browser points at a page, not at the service.
    url = re.sub(r'/(?:settings(?:/.*)?|#.*|index\.html)$', '', url)
    known = next((n for n, u in connections.presets.items() if _host_of(u) == _host_of(url)), '')
    name = known or (split.hostname.removeprefix('api.').removeprefix('www.'))
    kinds = ['indexer'] if known else ['prowlarr', 'indexer', 'hydra']
    hint = (split.netloc + split.path).lower()
    if not known:
        if 'hydra' in hint or split.port == 5076:
            kinds = ['hydra', 'indexer', 'prowlarr']
        elif not ('prowlarr' in hint or split.port == 9696) and split.path.rstrip('/').endswith('/api'):
            kinds = ['indexer', 'prowlarr', 'hydra']
    urls = [url]
    # Home setups without TLS work when the host allowed the address in INDEXER_ORIGINS.
    if not parsed and connections.trusted('http://' + url.removeprefix('https://')):
        urls = ['http://' + url.removeprefix('https://')]
    return [dict(type=kind, name=name, url=u, key=key) for kind in kinds for u in urls]


LABELS = {'server': 'Usenet server', 'torbox': 'TorBox', 'indexer': 'Indexer', 'prowlarr': 'Prowlarr', 'hydra': 'NZBHydra2'}


def add(data, connect):
    """Try each plan until one connects. `connect` tests and saves, raising when it cannot."""
    attempts = plan(str(data.get('address', ''))[:2000], str(data.get('key', ''))[:1024],
                    str(data.get('username', ''))[:200], str(data.get('password', ''))[:1024])
    failure = None
    for attempt in attempts:
        try:
            connect(attempt)
        except Exception as error:
            # The first reason is the one for the most likely kind.
            failure = failure or error
            continue
        return dict(type=attempt['type'], label=LABELS[attempt['type']],
                    name=attempt.get('name') or attempt.get('host') or LABELS[attempt['type']])
    raise failure
