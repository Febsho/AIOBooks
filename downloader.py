"""The built-in Usenet downloader: fetch an NZB, repair it with PAR2 and unpack it."""
import os
import re
import shutil
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET
from concurrent.futures import FIRST_COMPLETED, wait
from pathlib import Path

import profiles
import server
import streaming

WORKERS = 10
_RECOVERY = re.compile(r'\.vol\d+[+-]\d+\.par2', re.I)
_ARCHIVE = re.compile(r'\.(?:rar|zip|7z|7z\.001|zip\.001)$', re.I)
_LATER_PART = re.compile(r'\.part0*(?:[2-9]|[1-9]\d+)\.rar$', re.I)


class DownloadError(RuntimeError):
    pass


def password(nzb):
    if b'<!ENTITY' in nzb:
        return ''
    try:
        root = ET.fromstring(nzb)
    except ET.ParseError:
        return ''
    return next((x.text or '' for x in root.findall('{*}head/{*}meta') if x.get('type') == 'password'), '')


def _name(posted, index):
    name = Path(posted.replace('\\', '/')).name.lstrip('.-')
    name = re.sub(r'[\x00-\x1f]', ' ', name).encode()[-200:].decode(errors='ignore')
    return name or 'file-%d' % index


def _fetch(entry, index, folder, pool, progress):
    """Write one posted file. Returns the number of missing articles."""
    ids = iter(entry['ids'])
    pending, missing, written, expected = set(), 0, {}, 0
    handle = path = None
    try:
        while True:
            for message_id in ids:
                pending.add(pool.submit(streaming._download, message_id))
                if len(pending) >= WORKERS * 2:
                    break
            if not pending:
                if not handle:
                    return len(entry['ids'])
                # An NZB can lack an article without listing it, so compare with the posted size too.
                return missing or int(sum(written.values()) < expected)
            done, pending = wait(pending, return_when=FIRST_COMPLETED)
            for future in done:
                try:
                    data, offset, size, posted = future.result()
                except streaming.Missing:
                    missing += 1
                    continue
                if not handle:
                    path = folder / _name(posted, index)
                    if path.exists():
                        path = folder / ('%d-%s' % (index, path.name))
                    handle = path.open('wb')
                if offset < 0 or size > 100 << 30 or offset + len(data) > size:
                    raise DownloadError('Invalid article offsets')
                handle.seek(offset)
                handle.write(data)
                written[offset], expected = len(data), max(expected, size)
            progress(len(done))
    finally:
        for future in pending:
            future.cancel()
        if handle:
            handle.close()


def _run(command, folder, update):
    """Run a tool while still honouring Cancel."""
    with tempfile.TemporaryFile() as log:
        process = subprocess.Popen(command, cwd=folder, stdin=subprocess.DEVNULL, stdout=log, stderr=log)
        deadline = time.monotonic() + 3600
        try:
            while process.poll() is None:
                update.check()
                if time.monotonic() > deadline:
                    raise DownloadError('Repair or extraction took too long')
                time.sleep(.5)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
        return process.returncode


def _repair(raw, update):
    sets = sorted((p for p in raw.iterdir() if p.suffix.lower() == '.par2'), key=lambda p: p.stat().st_size)
    if not sets:
        return False
    update(90, 'Repairing with PAR2')
    files = ['./' + p.name for p in raw.iterdir() if p.is_file()]
    return _run(['par2', 'repair', '-q', './' + sets[0].name, *files], raw, update) == 0


def _archives(raw, extensions):
    files = sorted(p for p in raw.iterdir() if p.is_file() and not p.is_symlink())
    named = [p for p in files if _ARCHIVE.search(p.name) and not _LATER_PART.search(p.name)]
    if named:
        return named
    # Obfuscated posts often lose the extension.
    for path in files:
        if path.suffix.lower() not in extensions | {'.par2'}:
            with path.open('rb') as handle:
                if handle.read(4) == b'Rar!':
                    return [path]
    return []


def download(nzb, folder, extensions, update):
    """Put the book files of an NZB into the empty folder."""
    entries = streaming.parse_nzb(nzb)
    if not entries or len(entries) > 5000:
        raise DownloadError('Invalid NZB file')
    streaming.pools()
    recovery = [e for e in entries if _RECOVERY.search(e['subject'])]
    main = [e for e in entries if e not in recovery]
    total = max(1, sum(len(e['ids']) for e in main))
    fetched = 0

    def progress(count):
        nonlocal fetched
        fetched += count
        update(min(89, int(89 * fetched / total)), '%d of %d parts' % (min(fetched, total), total))

    with tempfile.TemporaryDirectory(dir=server.download_dir(), prefix='.aio-work-') as work:
        raw, out = Path(work, 'raw'), Path(work, 'out')
        raw.mkdir()
        out.mkdir()
        with profiles.Pool(WORKERS) as pool:
            missing = sum(_fetch(e, i, raw, pool, progress) for i, e in enumerate(main))
            if missing:
                if not recovery:
                    repaired = _repair(raw, update)
                else:
                    total += sum(len(e['ids']) for e in recovery)
                    for i, e in enumerate(recovery, len(main)):
                        _fetch(e, i, raw, pool, progress)
                    repaired = _repair(raw, update)
                if not repaired:
                    raise DownloadError('%d articles missing on Usenet and PAR2 could not repair them' % missing)
        archives = _archives(raw, extensions)
        for archive in archives:
            update(92, 'Extracting archive')
            if _run(['unar', '-quiet', '-force-rename', '-password', password(nzb),
                     '-output-directory', str(out), str(archive)], raw, update):
                raise DownloadError('Archive is damaged or password protected')
        found = 0
        root = Path(work).resolve()
        for path in sorted([*raw.rglob('*'), *out.rglob('*')]):
            if (path.suffix.lower() in extensions and not path.is_symlink() and path.is_file()
                    and path.resolve().is_relative_to(root)):
                update.check()
                shutil.move(path, folder / ('%05d %s' % (found, path.name)))
                found += 1
        if not found:
            raise DownloadError('NZB complete, but no supported book files found')
