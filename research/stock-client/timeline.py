"""Merge synthetic app traces on the Mac's monotonic clock."""
import sys
from pathlib import Path

from report import read


def aligned(path):
    rows = list(read(path))
    origin = next(r['uptimeMs'] for r in rows if r['event'] == 'start')
    for row in rows:
        yield origin + row['ms'], row


def timeline(paths):
    events = [(t, p.stem, r) for p in paths for t, r in aligned(p)]
    start = min(t for t, _, _ in events)
    for t, name, r in sorted(events, key=lambda item: item[0]):
        state = ''.join(k[0].upper() if r[k] else '-' for k in
                        ('active', 'key', 'fieldResponder', 'marked'))
        print(t-start, name, state, r['phase'], r['event'], r['target'], r.get('count',''))


if __name__ == '__main__':
    timeline([Path(p) for p in sys.argv[1:]])
