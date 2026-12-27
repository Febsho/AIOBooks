"""Play Usenet releases without downloading them.

Only the articles behind the requested bytes are fetched. A streamed title is a
library folder holding `.aio-stream.json`, which maps each file to byte ranges of
the posted volumes. Plain media files and RAR sets packed without compression can
be mapped that way. Compressed or encrypted archives cannot.
"""
import contextvars
import hashlib
import io
import json
import mimetypes
import os
import re
import secrets
import shutil
import socket
import ssl
import threading
import time
import xml.etree.ElementTree as ET
import zlib
from collections import OrderedDict
from concurrent.futures import Future
from pathlib import Path
from types import SimpleNamespace

from flask import Response, abort, request

import connections
import profiles

MANIFEST = '.aio-stream.json'
BACKUP = '.aio-stream-%d.nzb'
BACKUPS = 3
CACHE_DIR = Path('/tmp/aiobooks-stream')
CACHE_LIMIT = 96 << 20
BOOK_LIMIT = 512 << 20
READ_AHEAD = 8
CONNECTIONS = 30
# How long a server that could not be reached is asked last instead of first.
COOLDOWN = 30
# Routers drop quiet connections without saying so, and reading from one hangs until the timeout.
IDLE_LIMIT = 60
# Waits before asking again when the provider has no connection to spare.
BUSY_WAITS = (.5, 1.5, 3)
# Waits before a running stream gives up on an unreachable server.
STREAM_WAITS = (1, 4)


class StreamError(RuntimeError):
    pass


class Missing(StreamError):
    pass


class Busy(StreamError):
    pass


# ---- NNTP ----

def servers():
    return sorted(connections.read().get('nntp', []), key=lambda s: s.get('priority', 0))


def open_socket(server):
    host, port = server['host'], server['port']
    raw = socket.create_connection((connections.public(host, port), port), timeout=20)
    try:
        return ssl.create_default_context().wrap_socket(raw, server_hostname=host)
    except BaseException:
        raw.close()
        raise


class Connection:
    def __init__(self, server):
        self.sock = open_socket(server)
        self.buffer = bytearray()
        try:
            reply = self.line()
            if reply[:3] not in (b'200', b'201'):
                raise (Busy if reply[:3] in (b'400', b'502') else StreamError)('Usenet server refused the connection')
            reply = self.command('AUTHINFO USER ' + server['username'])
            if reply[:3] == b'381':
                reply = self.command('AUTHINFO PASS ' + server['password'])
            if reply[:3] != b'281':
                if re.search(rb'too many|connection|limit', reply, re.I):
                    raise Busy('All connections of the Usenet account are in use')
                raise StreamError('Usenet authentication failed')
        except Exception:
            self.close()
            raise

    def line(self):
        buffer = self.buffer = getattr(self, 'buffer', bytearray())
        while (end := buffer.find(b'\r\n')) < 0:
            block = self.sock.recv(4096)
            if not block or len(buffer) > 4096:
                raise OSError('Usenet connection closed')
            buffer += block
        data = bytes(buffer[:end + 2])
        del buffer[:end + 2]
        return data

    def command(self, text):
        if '\r' in text or '\n' in text:
            raise StreamError('Invalid Usenet command')
        self.sock.sendall(text.encode() + b'\r\n')
        return self.line()

    def body(self, message_id):
        status = self.command('BODY <' + message_id + '>')
        if status[:3] in (b'430', b'423'):
            raise Missing('Article missing on Usenet server')
        if status[:3] != b'222':
            raise OSError('Unexpected Usenet reply')
        # The article may have arrived together with the status line.
        data = bytearray(b'\r\n') + self.buffer
        self.buffer.clear()
        while not data.endswith(b'\r\n.\r\n'):
            block = self.sock.recv(1 << 16)
            if not block or len(data) > 32 << 20:
                raise OSError('Usenet connection closed')
            data += block
        return bytes(data[:-5]).replace(b'\r\n..', b'\r\n.')[2:]

    def exists(self, message_id):
        status = self.command('STAT <' + message_id + '>')[:3]
        if status not in (b'223', b'430', b'423'):
            raise OSError('Unexpected Usenet reply')
        return status == b'223'

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


# Set on threads that only read ahead: whoever is waiting to play goes first.
_background = threading.local()


class Slots:
    """The connections of one server. Read-ahead yields to a player that is waiting."""
    def __init__(self, count):
        self.free, self.waiting = count, 0
        self.changed = threading.Condition()

    def __enter__(self):
        behind = getattr(_background, 'active', False)
        # Not forever: a player may be waiting for exactly this article.
        patience = time.monotonic() + 2
        with self.changed:
            self.waiting += not behind
            while not self.free or behind and self.waiting and time.monotonic() < patience:
                self.changed.wait(.5 if behind else None)
            self.waiting -= not behind
            self.free -= 1
            self.changed.notify_all()

    def __exit__(self, *error):
        with self.changed:
            self.free += 1
            self.changed.notify_all()


class Pool:
    def __init__(self, server):
        self.server = server
        self.idle = []
        self.retired = False
        self.down_until = 0
        self.lock = threading.Lock()
        self.slots = Slots(max(1, min(int(server.get('connections', 4)), CONNECTIONS)))

    def recycle(self, conn):
        conn.used = time.monotonic()
        with self.lock:
            if not self.retired:
                self.idle.append(conn)
                return
        conn.close()

    def take(self):
        while True:
            with self.lock:
                if not self.idle:
                    return None
                conn = self.idle.pop()
            if time.monotonic() - getattr(conn, 'used', float('inf')) < IDLE_LIMIT:
                return conn
            conn.close()

    def retire(self):
        with self.lock:
            self.retired = True
            idle, self.idle = self.idle, []
        for conn in idle:
            conn.close()

    def run(self, action):
        with self.slots:
            failures = busy = 0
            while True:
                conn = None if failures else self.take()
                try:
                    conn = conn or Connection(self.server)
                    result = action(conn)
                except Missing:
                    if conn:
                        self.recycle(conn)
                    raise
                except Busy:
                    if busy == len(BUSY_WAITS):
                        self.down_until = time.monotonic() + COOLDOWN
                        raise
                    time.sleep(BUSY_WAITS[busy])
                    busy += 1
                except (OSError, ValueError):
                    # Idle connections are often closed by the server.
                    if conn:
                        conn.close()
                    # The others have waited just as long: start over with a fresh one.
                    with self.lock:
                        stale, self.idle = self.idle, []
                    for other in stale:
                        other.close()
                    failures += 1
                    if failures == 2:
                        self.down_until = time.monotonic() + COOLDOWN
                        raise StreamError('Usenet server not reachable') from None
                except BaseException:
                    if conn:
                        conn.close()
                    raise
                else:
                    self.down_until = 0
                    self.recycle(conn)
                    return result


_pools = {}
_pool_lock = threading.Lock()


def pools():
    found = []
    with _pool_lock:
        for server in servers():
            key = json.dumps(server, sort_keys=True)
            pool = _pools.pop(key, None)
            if pool is None:
                pool = Pool(server)
            _pools[key] = pool
            found.append(pool)
        while len(_pools) > 32:
            _pools.pop(next(iter(_pools))).retire()
    if not found:
        if not profiles.is_host():
            raise StreamError('Add your Usenet server under Connections first.')
        raise StreamError('Streaming needs your Usenet password once: open Connections, '
                          'edit the download server, enter the password and save.')
    return found


# ---- yEnc ----

_DECODE = bytes((i - 42) % 256 for i in range(256))


def _field(line, name):
    found = re.search(rb'\b' + name + rb'=(\S+)', line)
    return found[1] if found else None


def ydecode(article):
    """Return (data, offset in the posted file, posted file size, posted name)."""
    lines = article.split(b'\r\n')
    start = next((i for i, x in enumerate(lines) if x.startswith(b'=ybegin ')), None)
    if start is None:
        raise StreamError('Article is not yEnc encoded')
    begin = lines[start]
    offset = 0
    first = start + 1
    if first < len(lines) and lines[first].startswith(b'=ypart '):
        offset = int(_field(lines[first], b'begin')) - 1
        first += 1
    end = next((i for i in range(len(lines) - 1, first - 1, -1) if lines[i].startswith(b'=yend ')), None)
    if end is None:
        raise StreamError('Incomplete article')
    pieces = b''.join(lines[first:end]).split(b'=')
    out = [pieces[0].translate(_DECODE)]
    for piece in pieces[1:]:
        if piece:
            out.append(bytes(((piece[0] - 106) % 256,)))
            out.append(piece[1:].translate(_DECODE))
    data = b''.join(out)
    crc = _field(lines[end], b'pcrc32')
    if crc and int(crc, 16) != zlib.crc32(data):
        raise Missing('Damaged article on Usenet server')
    name = begin.partition(b' name=')[2].strip()
    try:
        name = name.decode()
    except UnicodeDecodeError:
        name = name.decode('latin-1')
    return data, offset, int(_field(begin, b'size') or len(data)), name


# ---- articles ----

_cache = OrderedDict()
_cached = 0
_inflight = {}
_queued = set()
_cache_lock = threading.Lock()
_ahead = profiles.Pool(READ_AHEAD)
_hits = _misses = _failed = 0
_traffic = {}
_streamed_bytes = _downloaded_bytes = _total_bytes = _total_articles = 0
_servers = {}


def _server_name(server):
    server = server or {}
    return server.get('name') or server.get('host') or 'Usenet'


def _pool_name(pool):
    return _server_name(getattr(pool, 'server', None))


def _server_traffic(name):
    row = _servers.setdefault(name, [0, 0, 0])
    while len(row) < 3:
        row.append(0)
    return row


def provider_stats():
    """Configured download servers, including those that have not transferred yet."""
    with _cache_lock:
        traffic = {name: list(row) + [0] * max(0, 3 - len(row)) for name, row in _servers.items()}
    idle = {}
    with _pool_lock:
        pools_now = list(_pools.values())
    for pool in pools_now:
        name = _pool_name(pool)
        lock = getattr(pool, 'lock', None)
        idle_rows = getattr(pool, 'idle', None)
        if lock is not None and idle_rows is not None:
            with lock:
                idle[name] = idle.get(name, 0) + len(idle_rows)
        else:
            idle[name] = idle.get(name, 0)
    rows, seen = [], set()
    try:
        configured = servers()
    except Exception:
        configured = []
    for server in configured:
        name = _server_name(server)
        seen.add(name)
        stats = traffic.get(name, [0, 0, 0])
        rows.append(dict(name=name, host=server.get('host') or '', port=int(server.get('port') or 563),
                         connections=int(server.get('connections') or 0), priority=int(server.get('priority') or 0),
                         idle=idle.get(name, 0), bytes=stats[0], articles=stats[1], failed=stats[2]))
    for name, stats in sorted(traffic.items()):
        if name not in seen and any(stats[:3]):
            rows.append(dict(name=name, host='', port=0, connections=0, priority=len(rows),
                             idle=idle.get(name, 0), bytes=stats[0], articles=stats[1], failed=stats[2]))
    return rows


def engine_stats():
    now = int(time.monotonic())
    with _cache_lock:
        recent = [row for second, row in _traffic.items() if now - second < 60]
        recent_bytes = sum(row[1] for row in recent)
        stats = dict(cache=_cached, limit=CACHE_LIMIT, ahead=READ_AHEAD, pending=len(_inflight),
                     hits=_hits, misses=_misses, failed=_failed,
                     articles=sum(row[0] for row in recent), bytes=recent_bytes,
                     speed=recent_bytes, totalBytes=_total_bytes, totalArticles=_total_articles,
                     streamedBytes=_streamed_bytes, downloadedBytes=_downloaded_bytes)
    stats['servers'] = provider_stats()
    return stats


def tune(cache_mb, ahead):
    global CACHE_LIMIT, READ_AHEAD, _cached
    with _cache_lock:
        CACHE_LIMIT, READ_AHEAD = cache_mb << 20, ahead
        while _cached > CACHE_LIMIT and _cache:
            _cached -= len(_cache.popitem(last=False)[1][0])



def _download(message_id, streamed=False):
    global _downloaded_bytes, _streamed_bytes, _total_bytes, _total_articles
    missing, failed = None, None
    now = time.monotonic()
    # Priorities stay; only servers that just failed move to the end.
    for pool in sorted(pools(), key=lambda p: getattr(p, 'down_until', 0) > now):
        try:
            value = ydecode(pool.run(lambda c: c.body(message_id)))
            size = len(value[0]) if value and value[0] is not None else 0
            name = _pool_name(pool)
            with _cache_lock:
                _total_bytes += size
                _total_articles += 1
                if streamed:
                    _streamed_bytes += size
                else:
                    _downloaded_bytes += size
                row = _server_traffic(name)
                row[0] += size
                row[1] += 1
            return value
        except Missing as e:
            missing = e
            with _cache_lock:
                _server_traffic(_pool_name(pool))[2] += 1
        except StreamError as e:
            failed = e
            with _cache_lock:
                _server_traffic(_pool_name(pool))[2] += 1
    # A server that could not be asked may still have it, so that is no missing article.
    raise failed or missing or Missing('Article missing on Usenet server')


def article(message_id):
    global _cached, _hits, _misses, _failed
    with _cache_lock:
        if message_id in _cache:
            _hits += 1
            _cache.move_to_end(message_id)
            return _cache[message_id]
        future = _inflight.get(message_id)
        mine = future is None
        if mine:
            _misses += 1
            future = _inflight[message_id] = Future()
    if not mine:
        return future.result()
    try:
        value = _download(message_id, streamed=True)
    except BaseException as e:
        with _cache_lock:
            _failed += 1
            _inflight.pop(message_id, None)
        future.set_exception(e)
        raise
    with _cache_lock:
        _inflight.pop(message_id, None)
        second = int(time.monotonic())
        for old in list(_traffic):
            if second-old >= 60: del _traffic[old]
        bucket = _traffic.setdefault(second, [0, 0])
        bucket[0] += 1
        bucket[1] += len(value[0])
        _cache[message_id] = value
        _cached += len(value[0])
        while _cached > CACHE_LIMIT and len(_cache) > 1:
            _cached -= len(_cache.popitem(last=False)[1][0])
    future.set_result(value)
    return value


def _prefetch(message_id):
    _background.active = True
    try:
        # Never wait for someone else's request: that would idle a read-ahead worker.
        with _cache_lock:
            wanted = message_id not in _cache and message_id not in _inflight
        if wanted:
            article(message_id)
    except Exception:
        pass
    finally:
        _background.active = False
        with _cache_lock:
            _queued.discard(message_id)


def _read_ahead(ids):
    for message_id in ids:
        with _cache_lock:
            if message_id in _cache or message_id in _inflight or message_id in _queued:
                continue
            _queued.add(message_id)
        _ahead.submit(_prefetch, message_id)


def blocks(volume, offset, length, ahead=True):
    """Yield the bytes [offset, offset+length) of one posted file."""
    ids, part = volume['ids'], volume['part']
    end = offset + length
    index = min(offset // part, len(ids) - 1)
    steps = 0
    while offset < end:
        data, begin = article(ids[index])[:2]
        if ahead:
            _read_ahead(ids[index + 1:index + 1 + READ_AHEAD])
        if not begin <= offset < begin + len(data):
            # Part sizes are normally equal. Walk when a post is uneven.
            index += 1 if offset >= begin + len(data) else -1
            steps += 1
            if not 0 <= index < len(ids) or steps > len(ids):
                raise StreamError('Release is incomplete')
            continue
        piece = data[offset - begin:end - begin]
        yield piece
        offset += len(piece)
        index = min(index + 1, len(ids) - 1)


def read(volume, offset, length):
    length = max(0, min(length, volume['size'] - offset))
    return b''.join(blocks(volume, offset, length, ahead=False))


# ---- NZB ----

def parse_nzb(data):
    if b'<!ENTITY' in data:
        raise StreamError('Invalid NZB file')
    try:
        root = ET.fromstring(data)
    except ET.ParseError:
        raise StreamError('Invalid NZB file') from None
    files = []
    for node in root.findall('{*}file'):
        segments = {}
        for segment in node.findall('{*}segments/{*}segment'):
            message_id = (segment.text or '').strip()
            number = segment.get('number', '')
            if number.isdigit() and re.fullmatch(r'[^\s<>]{3,250}', message_id):
                segments[int(number)] = message_id
        if not segments:
            continue
        numbers = sorted(segments)
        files.append(dict(subject=node.get('subject', ''), ids=[segments[n] for n in numbers],
                          gaps=numbers[-1] - numbers[0] + 1 != len(numbers)))
    return files


_SKIP = re.compile(r'\.(?:par2|nfo|sfv|srr|jpe?g|png|gif|txt\.nzb|nzb|url|m3u8?|cue|log)(?![a-z0-9])', re.I)


def _volume(entry):
    data, _, size, name = article(entry['ids'][0])
    return dict(name=name, size=size, part=len(data) or 1, ids=entry['ids'], head=data[:64], gaps=entry['gaps'])


def _sniff(head):
    if head[4:8] == b'ftyp':
        return '.m4b'
    if head[:3] == b'ID3' or head[:2] in (b'\xff\xfb', b'\xff\xf3', b'\xff\xf2'):
        return '.mp3'
    if head[:4] == b'OggS':
        return '.ogg'
    if head[:4] == b'fLaC':
        return '.flac'
    if head[:4] == b'%PDF':
        return '.pdf'
    if head[:2] == b'PK' and b'application/epub+zip' in head:
        return '.epub'
    return ''


# ---- RAR, store method only ----

_RAR4 = b'Rar!\x1a\x07\x00'
_RAR5 = b'Rar!\x1a\x07\x01\x00'


def _vint(data, pos):
    value = shift = 0
    while True:
        if pos >= len(data) or shift > 63:
            raise StreamError('Damaged RAR header')
        byte = data[pos]
        pos += 1
        value |= (byte & 0x7f) << shift
        if not byte & 0x80:
            return value, pos
        shift += 7


def _le(data):
    return int.from_bytes(data, 'little')


def _check_stored(stored, encrypted):
    if encrypted:
        raise StreamError('Password protected archive cannot be streamed · Use Download')
    if not stored:
        raise StreamError('Compressed archive cannot be streamed · Use Download')


def _rar4_entries(volume):
    pos = len(_RAR4)
    for _ in range(10000):
        head = read(volume, pos, 7)
        if len(head) < 7:
            return
        kind, flags, size = head[2], _le(head[3:5]), _le(head[5:7])
        if size < 7:
            return
        block = read(volume, pos, size)
        extra = _le(block[7:11]) if flags & 0x8000 and len(block) >= 11 else 0
        if kind == 0x73 and flags & 0x80:
            _check_stored(True, True)
        if kind == 0x7b:
            return
        if kind == 0x74:
            packed, unpacked = _le(block[7:11]), _le(block[11:15])
            length, at = _le(block[26:28]), 32
            if flags & 0x100:
                packed |= _le(block[32:36]) << 32
                unpacked |= _le(block[36:40]) << 32
                at = 40
            name = block[at:at + length].split(b'\0')[0].decode('utf-8', 'replace')
            extra = packed
            if flags & 0xe0 != 0xe0:
                yield dict(name=name, size=unpacked, offset=pos + size, length=packed,
                           before=bool(flags & 1), after=bool(flags & 2),
                           stored=block[25] == 0x30, encrypted=bool(flags & 4))
                if flags & 2:
                    return
        pos += size + extra


def _rar5_header(volume, pos):
    head = read(volume, pos, 16)
    if len(head) < 7:
        return None
    size, at = _vint(head, 4)
    if size > 1 << 20:
        raise StreamError('Damaged RAR header')
    block = read(volume, pos + at, size)
    kind, i = _vint(block, 0)
    flags, i = _vint(block, i)
    extra = data = 0
    if flags & 1:
        extra, i = _vint(block, i)
    if flags & 2:
        data, i = _vint(block, i)
    return dict(kind=kind, flags=flags, body=block, at=i, extra=extra, data=data, start=pos + at + size)


def _rar5_number(volume):
    header = _rar5_header(volume, len(_RAR5))
    if header and header['kind'] == 4:
        _check_stored(True, True)
    if not header or header['kind'] != 1:
        return None
    flags, i = _vint(header['body'], header['at'])
    if not flags & 1:
        return None
    return _vint(header['body'], i)[0] if flags & 2 else 0


def _rar5_entries(volume):
    pos = len(_RAR5)
    for _ in range(10000):
        header = _rar5_header(volume, pos)
        if not header or header['kind'] == 5:
            return
        if header['kind'] == 4:
            _check_stored(True, True)
        if header['kind'] == 2:
            body = header['body']
            flags, i = _vint(body, header['at'])
            unpacked, i = _vint(body, i)
            _, i = _vint(body, i)
            i += (4 if flags & 2 else 0) + (4 if flags & 4 else 0)
            info, i = _vint(body, i)
            _, i = _vint(body, i)
            length, i = _vint(body, i)
            name = body[i:i + length].decode('utf-8', 'replace')
            encrypted, at = False, len(body) - header['extra']
            while header['extra'] and at < len(body):
                size, at = _vint(body, at)
                encrypted = encrypted or _vint(body, at)[0] == 1
                at += size
            if not flags & 1:
                split = bool(header['flags'] & 0x10)
                yield dict(name=name, size=unpacked, offset=header['start'], length=header['data'],
                           before=bool(header['flags'] & 8), after=split,
                           stored=not (info >> 7) & 7, encrypted=encrypted)
                if split:
                    return
        pos = header['start'] + header['data']


def _set_key(name):
    """(set name, position) of a RAR volume, from its file name."""
    lower = name.lower()
    found = re.match(r'(.*)\.part(\d+)\.rar$', lower)
    if found:
        return found[1], int(found[2])
    if lower.endswith('.rar'):
        return lower[:-4], -1
    found = re.match(r'(.*)\.([r-z])(\d\d)$', lower)
    if found:
        return found[1], (ord(found[2]) - ord('r')) * 100 + int(found[3])
    return lower, -1


def _rar_sets(volumes):
    numbers = [_rar5_number(v) if v['head'].startswith(_RAR5) else None for v in volumes]
    if all(n is not None for n in numbers) and len(set(numbers)) == len(numbers):
        # Obfuscated names still carry their volume number inside.
        return [[v for _, v in sorted(zip(numbers, volumes), key=lambda pair: pair[0])]]
    sets = {}
    for volume, number in zip(volumes, numbers):
        name, position = _set_key(volume['name'])
        sets.setdefault(name, []).append((position if number is None else number, volume['name'], volume))
    return [[x[2] for x in sorted(group, key=lambda x: x[:2])] for group in sets.values()]


def _archived(volumes, extensions):
    found = []
    for group in _rar_sets(volumes):
        open_files = {}
        for volume in group:
            if volume['head'].startswith(_RAR5):
                entries = _rar5_entries(volume)
            elif volume['head'].startswith(_RAR4):
                entries = _rar4_entries(volume)
            else:
                raise StreamError('Release is missing an archive volume')
            for entry in entries:
                if Path(entry['name'].replace('\\', '/')).suffix.lower() not in extensions:
                    continue
                _check_stored(entry['stored'], entry['encrypted'])
                if not entry['before']:
                    open_files[entry['name']] = dict(name=entry['name'], size=entry['size'], parts=[])
                target = open_files.get(entry['name'])
                if not target:
                    raise StreamError('Release is missing an archive volume')
                target['parts'].append([volume, entry['offset'], entry['length']])
                if not entry['after']:
                    if sum(p[2] for p in target['parts']) != target['size']:
                        raise StreamError('Release is missing an archive volume')
                    found.append(open_files.pop(entry['name']))
        if open_files:
            raise StreamError('Release is missing an archive volume')
    return found


# ---- preparing a release ----

def _safe_name(name, used):
    name = name.replace('\\', '/').split('/')[-1]
    name = re.sub(r'[\x00-\x1f]+', ' ', name).strip().lstrip('.')[-180:] or 'file'
    stem, suffix = os.path.splitext(name)
    count = 2
    while name.casefold() in used:
        name = f'{stem} {count}{suffix}'
        count += 1
    used.add(name.casefold())
    return name


def healthy(volumes):
    """Ask for a sample of articles, so a broken release fails before it is added."""
    ids = [i for v in volumes for i in v['ids']]
    step = max(1, len(ids) // 40)
    sample = ids[::step] + ids[-1:]

    def present(message_id):
        # STAT is cheap, but some servers answer it before the article can be read.
        # A body fetch is the check that playback will actually make.
        try:
            article(message_id)
            return True
        except Missing:
            return False

    with profiles.Pool(8) as workers:
        missing = sum(not ok for ok in workers.map(present, sample))
    if missing:
        raise Missing(f'{missing} of {len(sample)} checked articles are missing on your Usenet servers')


def prepare(nzb, extensions, update):
    """Map an NZB to the files it contains. Returns the manifest."""
    pools()
    entries = [x for x in parse_nzb(nzb) if not _SKIP.search(x['subject'])]
    if not entries:
        raise StreamError('No supported book files found')
    if len(entries) > 2000:
        raise StreamError('Release has too many files to stream')
    update(10, 'Reading release')
    volumes = []
    with profiles.Pool(8) as workers:
        for i, volume in enumerate(workers.map(_volume, entries), 1):
            update(10 + int(60 * i / len(entries)), 'Reading release')
            volumes.append(volume)
    direct, archives, used_volumes = [], [], []
    for volume in volumes:
        suffix = Path(volume['name']).suffix.lower()
        if _SKIP.fullmatch(suffix):
            continue
        if volume['head'].startswith((_RAR4, _RAR5)) or suffix == '.rar' or re.fullmatch(r'\.[r-z]\d\d', suffix):
            archives.append(volume)
            continue
        if suffix not in extensions:
            guess = _sniff(volume['head'])
            if guess not in extensions:
                continue
            volume['name'] += guess
        direct.append(dict(name=volume['name'], size=volume['size'], parts=[[volume, 0, volume['size']]]))
    update(75, 'Opening archive')
    files = direct + (_archived(archives, extensions) if archives else [])
    files = [f for f in files if f['size'] > 0]
    if not files:
        if any(re.search(r'\.(?:7z|zip)(?:\.\d+)?$', v['name'], re.I) for v in volumes):
            raise StreamError('This archive type cannot be streamed · Use Download')
        raise StreamError('No supported book files found')
    for f in files:
        for part in f['parts']:
            if part[0]['gaps']:
                raise Missing('NZB lists an incomplete file')
            if not any(part[0] is v for v in used_volumes):
                used_volumes.append(part[0])
    update(80, 'Checking availability')
    healthy(used_volumes)
    used = set()
    return dict(
        volumes=[{k: v[k] for k in ('size', 'part', 'ids')} for v in used_volumes],
        files=[dict(name=_safe_name(f['name'], used), size=f['size'],
                    parts=[[next(n for n, v in enumerate(used_volumes) if v is p[0]), p[1], p[2]]
                           for p in f['parts']]) for f in files])


# ---- serving ----

_manifests = {}
_manifest_lock = threading.RLock()
# Called with a title folder when its posted articles can no longer be played.
on_broken = None


def manifest(directory):
    """The stream description of a title folder. Treat the result as read-only."""
    path = Path(directory) / MANIFEST
    try:
        if path.is_symlink():
            return None
        stat = path.stat()
        if stat.st_size > 64 << 20:
            return None
        stamp = stat.st_mtime_ns, stat.st_size, stat.st_ino
        cached = _manifests.get(path)
        if cached and cached[0] == stamp:
            return cached[1]
        value = json.loads(path.read_text(encoding='utf-8'))
        if not isinstance(value.get('volumes'), list) or not isinstance(value.get('files'), list):
            return None
        for record in value['files']:
            name, size = record.get('name'), record.get('size')
            if (not isinstance(name, str) or name in ('', '.', '..', '.partial')
                    or any(c in name for c in ('/', '\\', '\x00'))
                    or type(size) is not int or size < 0):
                return None
    except (OSError, ValueError, AttributeError):
        return None
    value['directory'] = str(directory)
    if len(_manifests) >= 64:
        _manifests.clear()
    _manifests[path] = stamp, value
    return value


def entry(directory, name):
    """The manifest and file record for a streamed file, or None."""
    value = manifest(directory)
    if value:
        for record in value['files']:
            if record['name'] == name:
                return value, record
    return None


def _rewrite(directory, change):
    with _manifest_lock:
        path = Path(directory) / MANIFEST
        try:
            value = json.loads(path.read_text(encoding='utf-8'))
            change(value)
            partial = path.with_name(MANIFEST + '.partial')
            partial.write_text(json.dumps(value), encoding='utf-8')
            partial.replace(path)
        except (OSError, ValueError):
            pass


def remember(directory, name, key, data):
    """Keep something learned about a streamed file, so it is not fetched again."""
    def change(value):
        for record in value['files']:
            if record['name'] == name:
                record[key] = data
    _rewrite(directory, change)


def _bytes(value, record, start, stop):
    position = 0
    for number, offset, length in record['parts']:
        low, high = max(start, position), min(stop, position + length)
        if low < high:
            yield from blocks(value['volumes'][number], offset + low - position, high - low)
        position += length


_candidates = {}


def _candidate(path):
    stamp = str(path), path.stat().st_mtime_ns
    if stamp not in _candidates:
        if len(_candidates) >= 16:
            _candidates.clear()
        try:
            suffixes = {Path(x['name']).suffix.lower() for x in json.loads(
                (path.parent / MANIFEST).read_text(encoding='utf-8'))['files']}
            _candidates[stamp] = prepare(path.read_bytes(), suffixes, lambda *a: None)
        except (Missing, OSError, ValueError, KeyError):
            _candidates[stamp] = None
        except StreamError:
            # Perhaps only the server was out of reach: look again next time.
            return None
    return _candidates[stamp]


def _posted(value, record):
    """Where the bytes of a file come from."""
    return [(value['volumes'][n]['ids'][0], offset, length) for n, offset, length in record['parts']]


def replacement(value, record, position):
    """The same file from another saved release, proven by comparing content."""
    directory = value.get('directory')
    if not directory:
        return None
    start = max(0, position - 2048)
    window = (start, position) if position else (0, min(2048, record['size']))
    try:
        expected = b''.join(_bytes(value, record, *window))
    except StreamError:
        return None
    for number in range(1, BACKUPS):
        path = Path(directory) / (BACKUP % number)
        other = _candidate(path) if path.is_file() else None
        for candidate in other['files'] if other else []:
            if candidate['size'] != record['size'] or _posted(other, candidate) == _posted(value, record):
                continue
            try:
                if b''.join(_bytes(other, candidate, *window)) != expected:
                    continue
            except StreamError:
                continue
            return other, candidate
    return None


def _adopt(value, record, other, candidate):
    """Point the title at the replacement from now on."""
    def change(stored):
        first = len(stored['volumes'])
        stored['volumes'] += other['volumes']
        for item in stored['files']:
            if item['name'] == record['name']:
                item['parts'] = [[first + n, offset, length] for n, offset, length in candidate['parts']]
    _rewrite(value['directory'], change)


def chunks(value, record, start, stop):
    if value.get('type') == 'torrent':
        import torrentstream
        yield from torrentstream.chunks(value, record, start, stop)
        return
    position, tried, waits = start, [], 0
    while position < stop:
        try:
            for piece in _bytes(value, record, position, stop):
                yield piece
                position += len(piece)
                waits = 0
            return
        except StreamError as e:
            if not isinstance(e, Missing):
                # Nothing was sent yet: the player gets an error. Later, a short outage must not cut the file off.
                if position == start or waits == len(STREAM_WAITS):
                    raise
                time.sleep(STREAM_WAITS[waits])
                waits += 1
                continue

            found = replacement(value, record, position)
            source = _posted(*found) if found else None
            if not found or source in tried:
                if on_broken and value.get('directory'):
                    on_broken(Path(value['directory']))
                raise
            tried.append(source)
            other, candidate = found
            _adopt(value, record, other, candidate)
            value, record = dict(other, directory=value['directory']), dict(candidate, name=record['name'])


def respond(value, record, mime=None):
    size = record['size']
    start, stop, status = 0, size, 200
    if request.range and request.range.units == 'bytes' and len(request.range.ranges) == 1:
        span = request.range.range_for_length(size)
        if span is None:
            return Response(status=416, headers={'Content-Range': f'bytes */{size}'})
        start, stop = span
        status = 206
    headers = {'Accept-Ranges': 'bytes', 'Content-Length': str(stop - start), 'Cache-Control': 'private, no-store'}
    if status == 206:
        headers['Content-Range'] = f'bytes {start}-{stop - 1}/{size}'
    body = []
    if request.method != 'HEAD':
        source = chunks(value, record, start, stop)
        # The body is sent after the request ended, but still belongs to its profile.
        context = contextvars.copy_context()
        # Fetch the first piece now, so a dead release answers with an error, not a cut-off file.
        try:
            first = context.run(next, source, b'')
        except StreamError as e:
            abort(502, description=str(e))

        def stream():
            piece = first
            while piece:
                yield piece
                piece = context.run(next, source, b'')

        body = stream()
    mime = mime or mimetypes.guess_type(record['name'])[0] or 'application/octet-stream'
    return Response(body, status=status, headers=headers, mimetype=mime, direct_passthrough=True)


# Most readers need a real file. Books are small, so keep a temporary copy.
# One lock per book: a large one being copied must not hold back the others.
_book_lock = threading.Lock()
_copying = {}  # key -> [lock, users, size]


def _make_room():
    """Call with _book_lock held. Books being copied count in full and are never removed."""
    CACHE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    total = sum(slot[2] for slot in _copying.values())
    kept = []
    for folder in CACHE_DIR.iterdir():
        if folder.name in _copying or not folder.is_dir():
            continue
        try:
            size = sum(f.stat().st_size for f in folder.iterdir())
            kept.append((folder.stat().st_mtime, folder.name, folder, size))
        except OSError:
            continue
        total += size
    for _, _, folder, size in sorted(kept):
        if total <= BOOK_LIMIT:
            break
        shutil.rmtree(folder, ignore_errors=True)
        total -= size


def local_copy(value, record):
    if record['size'] > BOOK_LIMIT:
        abort(413, description='Too large to open while streaming · Use Download')
    key = hashlib.sha256(json.dumps([record, value['volumes']], sort_keys=True).encode()).hexdigest()[:32]
    folder = CACHE_DIR / key
    path = folder / record['name']
    with _book_lock:
        slot = _copying.setdefault(key, [threading.Lock(), 0, record['size']])
        slot[1] += 1
    try:
        with slot[0]:
            if not path.is_file() or path.stat().st_size != record['size']:
                with _book_lock:
                    _make_room()
                folder.mkdir(exist_ok=True)
                partial = folder / '.partial'
                try:
                    with partial.open('wb') as out:
                        for block in chunks(value, record, 0, record['size']):
                            if out.tell() + len(block) > record['size']:
                                raise StreamError('Stream exceeds expected file size')
                            out.write(block)
                        if out.tell() != record['size']:
                            raise StreamError('Incomplete streamed book')
                    partial.rename(path)
                except (StreamError, OSError) as e:
                    shutil.rmtree(folder, ignore_errors=True)
                    abort(502, description=str(e))
                finally:
                    partial.unlink(missing_ok=True)
            os.utime(folder)
    finally:
        with _book_lock:
            slot[1] -= 1
            if not slot[1]:
                _copying.pop(key, None)
    return path


# Comic archives list their pages at the end, so single pages can be read by byte range.
class RangeFile(io.RawIOBase):
    def __init__(self, value, record):
        self.value, self.record, self.position = value, record, 0

    def readable(self):
        return True

    def seekable(self):
        return True

    def tell(self):
        return self.position

    def seek(self, offset, whence=0):
        position = offset + (0, self.position, self.record['size'])[whence]
        if position < 0:
            raise OSError('Invalid position')
        self.position = position
        return position

    def readinto(self, buffer):
        stop = min(self.record['size'], self.position + len(buffer))
        if stop <= self.position:
            return 0
        data = b''.join(chunks(self.value, self.record, self.position, stop))
        buffer[:len(data)] = data
        self.position += len(data)
        return len(data)


class Remote:
    """A streamed file that is not on disk, for readers that only need parts of it.

    Deliberately not path-like: opening it as a path would copy the whole file."""
    def __init__(self, directory, value, record):
        self.value, self.record = value, record
        self.directory = Path(directory)
        self.name = record['name']

    def __str__(self):
        return str(self.directory / self.name)

    def stat(self):
        return SimpleNamespace(st_size=self.record['size'],
                               st_mtime_ns=(self.directory / MANIFEST).stat().st_mtime_ns)

    def open(self):
        return io.BufferedReader(RangeFile(self.value, self.record), 1 << 16)

    def local(self):
        return local_copy(self.value, self.record)


# ---- ffprobe access ----

_probes = {}
PROBE_BASE = 'http://127.0.0.1:8000/stream-probe/'


def probe_url(value, record):
    token = secrets.token_urlsafe(24)
    _probes[token] = value, record, profiles.current.get()
    while len(_probes) > 256:
        _probes.pop(next(iter(_probes)), None)
    return PROBE_BASE + token


def install(app):
    @app.route('/stream-probe/<token>', methods=['GET', 'HEAD'])
    def stream_probe(token):
        found = _probes.get(token)
        if request.remote_addr != '127.0.0.1' or not found:
            abort(404)
        profiles.current.set(found[2])
        value, record = found[:2]
        if value.get('type') == 'torrent':
            import torrentstream
            return torrentstream.respond(value, record)
        return respond(value, record)
