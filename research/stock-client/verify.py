"""Replay the tile geometry against the recorded event stream."""
from pathlib import Path
from report import read


def check(path):
    rows = list(read(path))
    assert rows[0]['event'] == 'start'
    assert all(a['ms'] <= b['ms'] for a, b in zip(rows, rows[1:]))
    layout = None
    pending = None
    hits = []
    for row in rows:
        if row['event'] == 'frame':
            layout = row['tiles']
            assert sorted(layout) == ['Moon','Rain','Star','Sun']
        if row['event'] == 'down' and row['target'] == 'mirror':
            assert pending is None
            column = (row['x'] - 20) // 105
            assert 0 <= column < 4 and 173 <= row['y'] < 235
            pending = layout[column]
        if row['event'] == 'hit' and row['target'] in layout:
            assert row['target'] == pending
            hits.append(pending)
            pending = None
    assert pending is None
    def events(kind):
        return [r for r in rows if r['event'] == kind]

    if path.stem == 'sky-accessory':
        assert not hits and not events('down') and not events('axLabel')
        assert not events('axPress') and rows[-1]['visible']
    else:
        assert hits == ['Moon', 'Star']
        frames = events('frame')
        assert frames[0]['tiles'].index('Star') != frames[1]['tiles'].index('Star')
        downs = events('down')
        sky = path.stem.startswith('sky-')
        assert all(r['near'] == sky for r in downs)
        assert all(r['active'] == sky for r in downs)
        assert all(r['key'] == (path.stem == 'sky-window') for r in downs)
        expected = {'codex-window':['standard','Echo'], 'codex-panel':['Echo'],
                    'codex-accessory':['Echo']}
        assert [r['target'] for r in events('axPress')] == expected.get(path.stem, [])
        if path.stem.endswith('-window'):
            assert len(events('keyDown')) == len(events('keyUp')) == 6
            assert events('change')[-1]['match']
            assert all(r['key'] and r['active'] for r in events('keyDown'))
        if path.stem == 'codex-window':
            assert len(events('axSet')) == 1 and not events('change')[0]['match']
        if path.stem in ('codex-window','sky-panel'):
            assert events('drag') and events('wheel')
        if path.stem == 'codex-floating':
            assert not downs[0]['visible'] and events('up')[0]['visible']
    print(path.name, hits)


if __name__ == '__main__':
    for path in sorted(Path(__file__).with_name('evidence').glob('*.jsonl')):
        check(path)
