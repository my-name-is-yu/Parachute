"""Export event classes and focus flags only, within the synthetic task."""
import csv,json,sys
out=csv.writer(sys.stdout,lineterminator='\n')
out.writerow('trial ms event cue active key responder marked'.split())
for arg in sys.argv[1:]:
    name,path,start,end=arg.split(':')
    with open(path) as f:
        origin=json.loads(next(f))['uptimeMs']
        for line in f:
            r=json.loads(line)
            t=origin+r['ms']
            if int(start)<=t<=int(end) and r['event'] in ('cue','move','down','wheel','keyDown','keyUp','state','composition','change'):
                out.writerow([name,t,r['event'],r['target'] if r['event']=='cue' else '',*[int(r[k]) for k in ['active','key','fieldResponder','marked']]])
