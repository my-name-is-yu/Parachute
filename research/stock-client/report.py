"""Read one isolated run. Route labels describe callbacks, never client intent."""
import json
import sys
from collections import Counter
from pathlib import Path


def read(path):
    with path.open('rb') as stream:
        for line in stream:
            if line.endswith(b'\n'):
                yield json.loads(line)


def report(rows):
    rows = list(rows)
    counts = Counter()
    last = None
    for r in rows:
        event, target = r['event'], r['target']
        counts[event, target] += 1
        state = ''.join(k[0].upper() if r[k] else '-' for k in
                        ('active', 'key', 'visible', 'space', 'editing', 'marked'))
        details = ''
        if 'near' in r:
            details = 'cursor<4pt' if r['near'] else 'cursor>=4pt'
        if 'match' in r:
            details = 'match' if r['match'] else 'other'
        if 'tiles' in r:
            details = ' '.join(r['tiles'])
        if event in ('drag', 'wheel', 'axLabel') and last == (event, state):
            continue
        print(f"{r['ms']:>8} {state} {event} {target} {details}".rstrip())
        last = event, state
    hits = [r['target'] for r in rows if r['event'] == 'hit']
    frames = [r['tiles'] for r in rows if r['event'] == 'frame']
    changes = [r['match'] for r in rows if r['event'] == 'change']
    downs = [r for r in rows if r['event'] == 'down']
    print('hits', hits, 'last field match', changes[-1] if changes else 'unobserved')
    if len(frames) >= 2 and 'Moon' in hits:
        print('Star columns', [f.index('Star') + 1 for f in frames])
    if downs:
        print('downs', len(downs), {k:sum(r[k] for r in downs)
                                     for k in ('active','key','visible','near')})
    print('A active / K key / V visible / S current Space / E editor / M marked')
    for event in ('down','up','drag','wheel','keyDown','keyUp','axLabel','axPress','axSet','hit','change'):
        print(event, {t: n for (e,t),n in counts.items() if event == e})


if __name__ == '__main__':
    arg = sys.argv[1] if len(sys.argv) > 1 else 'Sky'
    if arg in ('Sky','Codex','Control','Panel'):
        folder = Path(__file__).parent / '.work'
        path = max(folder.glob(f'Pine{arg}-*.jsonl'), key=lambda p:p.stat().st_mtime_ns, default=None)
        if path is None:
            sys.exit('No run for ' + arg)
    else:
        path = Path(arg)
    print(path.name)
    report(read(path))
