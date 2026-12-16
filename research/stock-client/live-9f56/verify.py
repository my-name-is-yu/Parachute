"""Replay this Mac's observations. Assertions apply to these samples only."""
import json
from pathlib import Path

root = Path(__file__).resolve().parent


def records(name):
    return [json.loads(line) for line in (root / (name + '.jsonl')).read_text().splitlines()]


def select(rows, kind):
    return [r for r in rows if r.get('kind') == kind]


def actions(name):
    return select(records(name), 'generic-relay')


def control(name):
    rows = records(name + '-control')
    return [(rows[0]['uptimeMs'] + r['ms'], r) for r in rows]


for name in ['cli', 'standalone', 'sky', 'forced', 'native', 'typing']:
    rows = records(name)
    launch, = select(rows, 'lab-ready')
    video, = select(rows, 'video-start')
    assert launch['display'] and launch['policy'] == 0 and not launch['key']
    assert video['error'] == 0 and video['origin'] != launch['wid']
    inputs = select(rows, 'lab-app-input')
    assert [i['type'] for i in inputs] == [1, 2] * 3
    assert all(i['window'] == launch['wid'] for i in inputs)
    press = actions(name)
    assert [r['role'] for r in press] == ['AXButton', 'AXLink', 'AXButton']
    assert all(r['operation'] == 'AXPress' and r['status'] == 0 and not r['focusChanged'] for r in press)
    counts = select(rows, 'count')
    assert [r['clicks'] for r in counts] == [1, 2, 3]
    assert all(r['role'] == 'B' and not r['focused'] for r in counts)
    assert len(select(rows, 'generic-hit-fallback')) == 6
    for i, (hit, response) in enumerate(zip(press, counts)):
        assert inputs[2*i]['t'] < inputs[2*i+1]['t'] <= hit['t']
        assert abs(hit['t'] - response['received']) < 200_000_000
        if i < 2:
            assert response['received'] < inputs[2*i+2]['t']
    print(name, '3 proxy releases, 3 AXPress, 3 DOM increments')

for name in ['hitonly', 'normal']:
    rows = records(name)
    assert select(rows,'generic-unsupported')[0]['reason'] == 'no verified window hit'
    assert not actions(name) and not select(rows,'count')

first = actions('sky')[0]['t'] / 1e6
before = [r for t,r in control('sky') if t < first][-1]
after = [r for t,r in control('sky') if t > first and r['event']=='keyDown'][:2]
assert len(after) == 2
assert all(r['marked'] and r['active'] and r['key'] and r['fieldResponder'] for r in [before]+after)

times = [r['t']/1e6 for r in actions('typing')]
during = [r for t,r in control('typing') if times[0] <= t <= times[-1]]
assert all(r['key'] and r['active'] and r['fieldResponder'] for r in during)
assert sum(r['event']=='keyDown' for r in during) == 33
assert [r['marked'] for r in during if r['event']=='composition'] == [False,True]
assert all(any(0 < t-x < 250 and r['event']=='keyDown' and r['fieldResponder']
               for t,r in control('typing')) for x in times)
print('typing: 33 keydowns, marked off/on, next key within 250 ms after each relay')

assert [r['status'] for r in actions('navigation')] == [-25206,0]
assert any(r['role']=='C' for r in select(records('navigation'),'ready'))
assert all(select(records('extra'), 'click-'+s) for s in ('bag','review','fare','canvas'))
for name in ['extra','gestures']:
    assert any(r.get('seat')=='51' for r in records(name))
for name in ['extra2','gestures']:
    assert any(r['operation']=='scroll' for r in select(records(name),'generic-unsupported'))
for name in ['extra','extra2']:
    rows = records(name)
    key = next(r for r in select(rows,'lab-app-input') if r['type']==10)
    assert key['window']==0 and select(rows,'app-did-active')[0]['t'] < key['t']
    assert not any(r['operation']=='AXValue' for r in actions(name))
print('navigation, form actions and negative controls verified')
