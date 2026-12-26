"""The built-in Usenet downloader: fetch an NZB, repair it with PAR2 and unpack it."""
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
_PAR2 = re.compile(r'\.par2(?:\.|$)', re.I)
_ARCHIVE = re.compile(r'\.(?:rar|zip|7z|7z\.001|zip\.001)$', re.I)
_LATER_PART = re.compile(r'\.part0*(?:[2-9]|[1-9]\d+)\.rar$', re.I)
_SUBJECT = re.compile(r'"([^"]+)"')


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


def _subject_name(entry, index):
    subject = entry.get('subject') or ''
    found = _SUBJECT.search(subject)
    return _name(found[1] if found else subject, index)


def _placeholder(folder, entry, index):
    """PAR2 can rebuild a file only when the posted name is present."""
    path = folder / _subject_name(entry, index)
    if path.exists():
        path = folder / ('%d-%s' % (index, path.name))
    path.write_bytes(b'')
    return path


def _article(message_id):
    """Fetch one article, retrying a miss once so a second connection can fill it."""
    try:
        return streaming._download(message_id)
    except streaming.Missing:
        return streaming._download(message_id)


def _fetch(entry, index, folder, pool, progress):
    """Write one posted file. Returns the number of missing articles."""
    ids = iter(entry['ids'])
    pending, missing, written, expected = {}, 0, {}, 0
    handle = path = None
    try:
        while True:
            for message_id in ids:
                pending[pool.submit(_article, message_id)] = message_id
                if len(pending) >= WORKERS * 2:
                    break
            if not pending:
                if handle and expected:
                    handle.truncate(expected)
                elif not handle:
                    _placeholder(folder, entry, index)
                    return missing or len(entry['ids'])
                # An NZB can lack an article without listing it, so compare with the posted size too.
                return missing or int(sum(written.values()) < expected)
            done, _ = wait(pending, return_when=FIRST_COMPLETED)
            for future in done:
                pending.pop(future, None)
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
    """Run a tool while still honouring Cancel. Returns the exit code and the tool output."""
    with tempfile.TemporaryFile() as log:
        try:
            process = subprocess.Popen(command, cwd=folder, stdin=subprocess.DEVNULL, stdout=log, stderr=log)
        except FileNotFoundError:
            raise DownloadError(command[0] + ' is not installed') from None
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
        log.seek(0)
        return process.returncode, log.read().decode('utf-8', 'replace')[-1500:]


def _repair(raw, update):
    files = [p for p in raw.iterdir() if p.is_file()]
    sets = sorted((p for p in files if p.suffix.lower() == '.par2'), key=lambda p: (_RECOVERY.search(p.name) is not None, p.stat().st_size))
    if not sets:
        return False, 'No PAR2 files were posted with this release'
    update(90, 'Repairing with PAR2')
    names = ['./' + p.name for p in files]
    last = ''
    for par in sets:
        code, last = _run(['par2', 'repair', './' + par.name, *names], raw, update)
        if code == 0:
            return True, last
    return False, last or 'PAR2 could not repair the missing articles'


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
            missing = 0
            for i, entry in enumerate(main):
                missing += _fetch(entry, i, raw, pool, progress)
            if missing:
                update(89, 'Fetching PAR2 recovery files')
                if recovery:
                    total += sum(len(e['ids']) for e in recovery)
                    for i, entry in enumerate(recovery, len(main)):
                        _fetch(entry, i, raw, pool, progress)
                repaired, detail = _repair(raw, update)
                if not repaired:
                    extra = [e for e in entries if _PAR2.search(e['subject']) and e not in recovery and e not in main]
                    for i, entry in enumerate(extra, len(main) + len(recovery)):
                        _fetch(entry, i, raw, pool, progress)
                    if extra:
                        repaired, detail = _repair(raw, update)
                if not repaired:
                    reason = '%d articles missing on Usenet and PAR2 could not repair them' % missing
                    if detail:
                        reason += ' · ' + ' '.join(detail.split())[:180]
                    raise DownloadError(reason)
        archives = _archives(raw, extensions)
        for archive in archives:
            update(92, 'Extracting archive')
            code, detail = _run(['unar', '-quiet', '-force-rename', '-password', password(nzb),
                                 '-output-directory', str(out), str(archive)], raw, update)
            if code:
                later = next((p.name for p in raw.iterdir() if _LATER_PART.search(p.name)), archive.name)
                raise DownloadError((later + ' could not be repaired') if missing else 'Archive is damaged or password protected')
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
