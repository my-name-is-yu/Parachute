from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
import time,json,secrets,sys
root=Path(__file__).resolve().parent
out=root.parent/'.work'/'refresh'
out.mkdir(parents=True,exist_ok=True)
class Page(BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def do_GET(self):
        if self.path=='/current':
            content=(out/'current').read_bytes()
            mime='application/json'
        elif self.path=='/trial?role=B':
            content=(root/'task.html').read_bytes()
            mime='text/html'
        else: return self.send_error(404)
        self.send_response(200)
        self.send_header('Content-Type',mime)
        self.end_headers()
        self.wfile.write(content)
    def do_POST(self):
        n=int(self.headers.get('Content-Length','0'))
        if self.path!='/log' or not 0<n<256: return self.send_error(400)
        row=json.loads(self.rfile.read(n))
        if row.get('kind') not in ('paint','raf','click') or row.get('trial')!=json.loads((out/'current').read_text())['id']: return self.send_error(400)
        row['ms']=time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)//1000000
        with (out/'page.jsonl').open('a') as f: print(json.dumps(row),file=f)
        self.send_response(204); self.end_headers()
if len(sys.argv)>1:
    plan=[]
    for i in range(8):
        choices=[x for x in range(6) if not plan or x!=plan[-1][0]]
        plan.append([secrets.choice(choices),str(100+secrets.randbelow(900))])
    stage=dict(id=sys.argv[1],delay=int(sys.argv[2]),big='big' in sys.argv,plan=plan)
    path=out/(stage['id']+'.json')
    with path.open('x') as f: json.dump(stage,f)
    (out/'tmp').write_bytes(path.read_bytes())
    (out/'tmp').replace(out/'current')
else:
    with ThreadingHTTPServer(('127.0.0.1',0),Page) as server:
        print(server.server_port,flush=True)
        server.serve_forever()
