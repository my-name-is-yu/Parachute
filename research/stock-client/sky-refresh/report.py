"""Join relay delivery and independent captures by monotonic time (milliseconds)."""
import sys,json,csv
from pathlib import Path
base=Path(sys.argv[1])
page=list(map(json.loads,(base/'page.jsonl').read_text().splitlines()))
frames=[line.split() for line in (base/'frames.txt').read_text().splitlines()]
events=[]
for line in open(sys.argv[2]):
    if not any(k in line for k in ('window-input','generic-relay','lab-app-input')): continue
    r=json.loads(line)
    if r.get('type',1)==1: events.append(r)
out=csv.writer(sys.stdout,lineterminator='\n')
out.writerow('trial step down active key hit op status click dom B P'.split())
for i,row in enumerate(page):
    if row['kind']!='click':continue
    t=row['ms']
    matches=[e for e in events if t-400<e['t']//1000000<=t+2]
    def last(kind):
        return next((e for e in reversed(matches) if e['kind']==kind),{})
    w=last('window-input')
    a=last('lab-app-input')
    g=last('generic-relay')
    n=row['step']+1
    next_rows=page[i+1:]
    end=next((p['ms'] for p in next_rows if p['kind']=='click' or p['trial']!=row['trial']),t+4000)
    dom=next((p['ms'] for p in next_rows if p['kind']=='paint' and p['step']==n and p['trial']==row['trial']),None)
    def first(src):
        return next((int(f[0]) for f in frames if f[1]==src and int(f[2])==n and t<=int(f[0])<end),None)
    out.writerow([row['trial'],n,w['t']//1000000 if w else None,w.get('active'),w.get('keyWindow'),
        bool(a and a['handler']==a['under']==a['window']),g.get('operation'),g.get('status'),t,dom,first('B'),first('P')])
