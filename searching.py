"""Ask all sources at once, never wait for a slow one, and remember answers for a moment."""
import threading
import time
from concurrent.futures import wait

import profiles
import providers
import telemetry

# Separate from the pool for metadata, so slow indexers cannot hold anything else up.
_pool = profiles.Pool(32)
_lock = threading.Lock()
_tasks = {}
KEEP = 1800
LIMIT = 500


def _submit(key, work):
    """One request per question: a running or recent one is shared."""
    with _lock:
        now = time.monotonic()
        entry = _tasks.get(key)
        if entry:
            started, future = entry
            if not future.done() or (now - started < KEEP and not future.exception() and providers.references_live(future.result())):
                return future
        for old in [k for k, (at, f) in _tasks.items() if f.done() and now - at >= KEEP]:
            del _tasks[old]
        while len(_tasks) >= LIMIT:
            del _tasks[next(iter(_tasks))]
        future = _pool.submit(lambda: list(work()))
        _tasks[key] = now, future
        return future


def forget():
    with _lock:
        _tasks.clear()


def collect(jobs, seconds):
    """Run (name, key, work) jobs. Returns their rows and the names that failed or were too slow.

    A slow request keeps running, so asking again shortly after gets its answer."""
    futures = {}
    for name, key, work in jobs:
        futures.setdefault(_submit(key, lambda work=work, name=name: telemetry.query(name, work)), name)
    done, _ = wait(futures, timeout=seconds)
    rows, failed, slow = [], [], []
    for future, name in futures.items():
        if future not in done:
            slow.append(name)
        elif future.exception():
            print(name, type(future.exception()).__name__, flush=True)
            failed.append(name)
        else:
            rows.extend(dict(row) for row in future.result())
    return rows, list(dict.fromkeys(failed)), list(dict.fromkeys(slow))
