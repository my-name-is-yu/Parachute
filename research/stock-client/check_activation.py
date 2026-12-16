"""Assertions for the captured runs, not hardcoded expectations for new trials."""
from pathlib import Path
from timeline import aligned

base = Path(__file__).parent / 'activation'


def load(name):
    rows = list(aligned(base / (name + '.jsonl')))
    assert all(a[0] <= b[0] for a,b in zip(rows, rows[1:]))
    return rows


def select(rows, kind):
    return [(t,r) for t,r in rows if r['event'] == kind]


physical = load('physical')
virtual = load('virtual')
codex = load('codex')
assert not select(load('describe'), 'down')
assert not any(r['key'] for _,r in physical)
a, b = [t for t,r in select(physical,'NSApplicationDidBecomeActiveNotification')]
enter = select(physical,'enter')[0][0]
echo, moon, star = [t for t,r in select(physical,'down')]
assert select(physical,'axLabel')[0][0] < a < enter < echo < b < moon < star
assert any(echo < t < b for t,r in select(physical,'NSApplicationDidResignActiveNotification'))
print('physical activation to enter, press, repeat press (ms)',enter-a,echo-a,moon-b)
for rows in (virtual, codex):
    assert not any(r['active'] or r['key'] for _,r in rows)
    assert not select(rows,'outside')
    assert all(r['contained'] and r['near'] == (rows is virtual) for t,r in select(rows,'down'))
    assert {r['target'] for t,r in select(rows,'hit')} == {'Echo','Moon','Star'}
    frames = select(rows,'frame')
    assert frames[0][1]['tiles'].index('Star') != frames[1][1]['tiles'].index('Star')
assert select(virtual,'down')[-1][0] - select(virtual,'enter')[0][0] >= 3000
assert [r['target'] for t,r in select(codex,'axPress')] == ['Echo']


def check_relay(rows, file):
    report = [line.split() for line in (base/file).read_text().splitlines()]
    assert [(e[1], int(e[2])) for e in report] == [
        ('read',0),('press',0),('read',1),('press',1),('read',2)]
    assert all(e[-1] == 'false' for e in report)
    assert [r['count'] for t,r in select(rows,'readback')] == [0,1,2]
    requests = select(rows,'request')[-2:]
    assert [r['count'] for t,r in requests] == [0,1]
    for i, (start,r) in enumerate(requests):
        end = select(rows,'readback')[i+1][0]
        assert start <= int(report[2*i+1][0]) <= int(report[2*i+2][0]) <= end
        print(file, i, 'request to panel readback (ms)',end-start)


check_relay(codex,'codex-chrome.txt')

def check_overlap(panel, control, phase):
    downs = [t for t,r in select(panel,'down') if r['phase'] == phase]
    assert len(downs) >= 2
    before = max(t for t,r in control if t < downs[0] and r['marked'])
    keys = [t for t,r in select(control,'keyDown') if t > downs[-1]][:2]
    assert len(keys) == 2
    after = keys[-1]
    assert all(r['active'] and r['key'] and r['fieldResponder'] and r['marked']
               for t,r in control if before <= t <= after)
    assert all(not r['active'] and not r['key'] and r['contained']
               for t,r in panel if downs[0] <= t <= downs[-1])
    print(phase, 'control marked, clicks, next keys', before, downs, keys)


human, control = load('human'), load('control')
check_overlap(human,control,'human')
check_relay(human,'sky-chrome.txt')
check_overlap(human,control,'relay')
