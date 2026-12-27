"""Range-safe streaming from torrents managed by qBittorrent."""
import json
import mimetypes
import os
from pathlib import Path
import time

from flask import Response, request
import profiles
import qbt

TIMEOUT = 60
STALL = 60
POLL = .5
SEED = Path('/seed')


def _decode(raw, pos=0, depth=0):
    if depth > 64 or pos >= len(raw): raise ValueError('Invalid torrent metadata')
    c = raw[pos:pos+1]
    if c == b'i':
        end = raw.index(b'e', pos); return int(raw[pos+1:end]), end+1
    if c in (b'l', b'd'):
        out = [] if c == b'l' else {}
        pos += 1
        while raw[pos:pos+1] != b'e':
            item, pos = _decode(raw, pos, depth+1)
            if c == b'l': out.append(item)
            else:
                value, pos = _decode(raw, pos, depth+1); out[item] = value
        return out, pos+1
    return qbt._read_string(raw, pos)


def metadata(raw):
    if len(raw) > 32 << 20: raise ValueError('Torrent metadata too large')
    root, end = _decode(raw)
    if end != len(raw): raise ValueError('Invalid torrent metadata')
    info = root[b'info']; piece = info[b'piece length']
    if type(piece) is not int or piece <= 0 or b'pieces' not in info: raise ValueError('Unsupported torrent metadata')
    name = info.get(b'name.utf-8', info.get(b'name')).decode('utf-8')
    entries = info.get(b'files')
    if entries is None: entries = [{b'length':info[b'length'], b'path':[name.encode()]}]; prefix = ''
    else: prefix = name + '/'
    result = {}; offset = 0
    for entry in entries:
        length = entry[b'length']
        if type(length) is not int or length < 0: raise ValueError('Invalid file size')
        path = prefix + '/'.join(part.decode('utf-8') for part in (entry.get(b'path.utf-8') or entry[b'path']))
        if path in result: raise ValueError('Duplicate torrent path')
        result[path] = (offset, length)
        offset += length
    if len(info[b'pieces']) != ((offset + piece - 1) // piece) * 20: raise ValueError('Invalid piece table')
    return piece, result


def prepare(raw, digest, rows, extensions):
    piece, entries = metadata(raw)
    files = []
    for index, row in enumerate(rows):
        name = row.get('name', '')
        if name not in entries or Path(name).suffix.lower() not in extensions: continue
        offset, size = entries[name]
        if size != row.get('size'): raise ValueError('Torrent file size mismatch')
        # Unique, flat names are required by the library manifest.
        safe = f'{index:05d} {Path(name).name}'
        if '\\' in safe or '\x00' in safe: raise ValueError('Unsafe torrent path')
        files.append(dict(name=safe, size=size, index=row.get('index', index), offset=offset, source=name))
    if not files: raise RuntimeError('Torrent contains no supported files.')
    return dict(type='torrent', hash=digest, piece_length=piece, files=files, volumes=[])


def enable(digest, info):
    current = qbt.request('info', hash=digest) or info or {}
    for flag, action in (('seq_dl', 'sequential'), ('f_l_piece_prio', 'firstlast')):
        for _ in range(3):
            if current.get(flag):
                break
            qbt.request(action, hash=digest)
            current = qbt.request('info', hash=digest) or current


def _wanted(value, name):
    for record in value.get('files') or []:
        source = record.get('source') or ''
        if name == source or name.endswith('/' + source) or source.endswith('/' + name):
            return True
    return False


_preferred = {}
PREFER_FOR = 60


def prefer(value, record):
    """Ask qBittorrent for the file being read, and skip files the library will not open.

    Players ask for many ranges of one file: the priorities are only sent again after a while."""
    key = value.get('hash'), record.get('source')
    if time.monotonic() - _preferred.get(key, -PREFER_FOR) < PREFER_FOR:
        return
    try:
        rows = qbt.request('files', hash=value['hash'])
        chosen, skipped = [], []
        source = record.get('source') or ''
        for index, row in enumerate(rows):
            name = row.get('name') or ''
            ident = str(row.get('index', index))
            if name == source or name.endswith('/' + source):
                chosen.append(ident)
            elif not _wanted(value, name):
                skipped.append(ident)
        if skipped:
            qbt.request('fileprio', hash=value['hash'], id='|'.join(skipped), priority=0)
        if chosen:
            qbt.request('fileprio', hash=value['hash'], id='|'.join(chosen), priority=7)
        # One file of a torrent is read at a time, so an earlier choice no longer holds.
        for old in [k for k in _preferred if k[0] == key[0]]:
            del _preferred[old]
        if len(_preferred) >= 256:
            _preferred.clear()
        _preferred[key] = time.monotonic()
    except Exception:
        pass


def engine_stats():
    """Live torrent engine totals for Admin. qBittorrent is the swarm client."""
    try:
        rows = qbt.request('list')
    except Exception:
        return dict(available=False, torrents=0, download=0, upload=0, downloaded=0, size=0, items=[])
    items = []
    download = upload = downloaded = size = 0
    for row in rows:
        speed_down, speed_up = int(row.get('dlspeed') or 0), int(row.get('upspeed') or 0)
        have, total = int(float(row.get('progress') or 0) * int(row.get('size') or 0)), int(row.get('size') or 0)
        download += speed_down
        upload += speed_up
        downloaded += have
        size += total
        items.append(dict(name=row.get('name') or '', state=row.get('state') or '', progress=float(row.get('progress') or 0),
                          size=total, downloaded=have, dlspeed=speed_down, upspeed=speed_up))
    return dict(available=True, torrents=len(rows), download=download, upload=upload, downloaded=downloaded, size=size, items=items)


def reannounce(digest):
    """Ask the trackers for more peers. Playback waits either way, so a failure is ignored."""
    try:
        qbt.request('reannounce', hash=digest)
    except Exception:
        pass


def _path(info, record):
    root = SEED.resolve()
    content = Path(info.get('content_path') or '')
    relative = Path(record['source'])
    if not content.is_absolute() or relative.is_absolute() or '..' in relative.parts or '\\' in str(relative): raise ValueError('Unsafe torrent path')
    if not content.resolve().is_relative_to(root): raise ValueError('Unsafe torrent path')
    candidates = [content] if content.is_file() else [content / relative, content.parent / relative]
    for path in candidates:
        resolved = path.resolve()
        if resolved.is_relative_to(root) and path.is_file() and not path.is_symlink(): return resolved
    raise FileNotFoundError('Torrent file not yet available')


def chunks(value, record, start, stop):
    """Yield the requested bytes once qBittorrent has verified those pieces."""
    if not profiles.uses_host():
        raise FileNotFoundError('Torrent streaming is not shared')
    prefer(value, record)
    deadline = time.monotonic() + 60
    nudged = False
    position = start
    piece = value['piece_length']
    offset = record['offset']
    while position < stop:
        try:
            info = qbt.request('info', hash=value['hash'])
            states = qbt.request('pieces', hash=value['hash'])
            index = (offset + position) // piece
            ready = index
            while ready < len(states) and ready * piece < offset + stop and states[ready] == 2:
                ready += 1
            available = min(stop, ready * piece - offset)
            if info and available > position:
                path = _path(info, record)
                with path.open('rb') as handle:
                    handle.seek(position)
                    while position < available:
                        data = handle.read(min(256 * 1024, available - position))
                        if not data:
                            raise OSError('Incomplete torrent file')
                        yield data
                        position += len(data)
                deadline, nudged = time.monotonic() + 60, False
                continue
        except (OSError, ValueError, KeyError, TypeError, FileNotFoundError):
            pass
        if time.monotonic() >= deadline:
            raise TimeoutError('Torrent playback stalled')
        if not nudged and deadline - time.monotonic() < 40:
            nudged = True
            reannounce(value['hash'])
        time.sleep(POLL)


def respond(value, record, mime=None):
    if not profiles.uses_host(): return Response(status=403)
    prefer(value, record)
    size = record['size']; start, stop, status = 0, size, 200
    if request.range and request.range.units == 'bytes' and len(request.range.ranges) == 1:
        span = request.range.range_for_length(size)
        if span is None: return Response(status=416, headers={'Content-Range':f'bytes */{size}'})
        start, stop = span; status = 206
    headers = {'Accept-Ranges':'bytes', 'Content-Length':str(stop-start), 'Cache-Control':'private, no-store'}
    if status == 206: headers['Content-Range'] = f'bytes {start}-{stop-1}/{size}'
    mime = mime or mimetypes.guess_type(record['name'])[0] or 'application/octet-stream'
    if request.method == 'HEAD': return Response(status=status, headers=headers, mimetype=mime)
    # Players commonly request the entire remaining track. Wait only for the
    # first piece, then advance the read boundary as qBittorrent verifies more.
    progressive = not request.range or (status == 206 and (request.range.ranges[0][1] is None or stop-start > 1024*1024))
    piece = value['piece_length']
    offset = record['offset']
    def available(states, position):
        index = (offset + position) // piece
        while index < len(states) and index * piece < offset + stop and states[index] == 2:
            index += 1
        return min(stop, index * piece - offset)

    deadline = time.monotonic() + TIMEOUT
    nudged = False
    while True:
        try:
            info = qbt.request('info', hash=value['hash'])
            states = qbt.request('pieces', hash=value['hash'])
            end = available(states, start)
            if info and (end == stop or progressive and end > start):
                f = _path(info, record).open('rb', buffering=0)
                def body():
                    position, limit = start, end
                    with f:
                        f.seek(position)
                        while position < stop:
                            until, nudge = time.monotonic() + STALL, time.monotonic() + STALL / 4
                            while position >= limit:
                                now = time.monotonic()
                                if now >= until:
                                    raise TimeoutError('Torrent playback stalled')
                                if nudge and now >= nudge:
                                    nudge = 0
                                    reannounce(value['hash'])
                                time.sleep(POLL)
                                # A busy qBittorrent may miss one poll; that must not end playback.
                                try:
                                    limit = available(qbt.request('pieces', hash=value['hash']), position)
                                except Exception:
                                    pass
                            data = f.read(min(limit - position, 256*1024))
                            if not data:
                                raise OSError('Incomplete torrent file')
                            position += len(data)
                            yield data
                response = Response(body(), status=status, headers=headers, mimetype=mime)
                response.call_on_close(f.close)
                return response
        except Exception: pass
        if not nudged and deadline - time.monotonic() < TIMEOUT - 15:
            nudged = True
            reannounce(value['hash'])
        if time.monotonic() >= deadline: return Response(status=503, headers={'Retry-After':'2', 'Cache-Control':'private, no-store'})
        time.sleep(min(POLL, max(0, deadline-time.monotonic())))
