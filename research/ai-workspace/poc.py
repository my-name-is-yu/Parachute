import argparse
import base64
import json
import math
import os
from pathlib import Path
import signal
import socket
import subprocess as sp
from tempfile import TemporaryDirectory

from apps import child, cmd, input_command, on_display, retry, state, wait


def request(path, payload):
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(15)
        conn.connect(str(path))
        conn.sendall(json.dumps(payload).encode()+b"\n")
        with conn.makefile("rb") as stream:
            line=stream.readline()
            if not line:
                raise RuntimeError("workspace closed the connection without a reply")
            return json.loads(line)


def all_state(pid):
    r = cmd("windows", "all", pid)
    r.check_returncode()
    return json.loads(r.stdout)


def eligible(pid, display):
    current = all_state(pid)
    all_rows = [w for w in current["windows"] if w["layer"]==0 and on_display(w,display)]
    own = [w for w in all_rows if w["pid"]==pid]
    client_panels = [w for w in own if w["title"] in ("Save","Save As","Open")]
    service = [w for w in all_rows if w["owner"]=="Open and Save Panel Service" and
               any(w["title"]==p["title"] and w["box"]==p["box"] for p in client_panels)]
    if len(service)==1:
        own = [w for w in own if not any(w["box"]==p["box"] and w["title"]==p["title"] for p in service)]
    foreign_display = [w for w in current["windows"] if w["pid"]==pid and w["layer"]==0
                       and w["title"] and not on_display(w,display)]
    return current["front"], own, service, foreign_display


def dispatch(payload, pid, display, path):
    op = payload["op"]
    if op == "screenshot":
        path = path / "capture.png"
        try:
            r = cmd("poc-native","capture",display["did"],path)
            if r.returncode:
                raise RuntimeError(r.stderr.strip() or f"SCK capture failed ({r.returncode}); check Screen Recording")
            return {"png":base64.b64encode(path.read_bytes()).decode()}
        finally:
            path.unlink(missing_ok=True)
    front, own, service, foreign_display = eligible(pid,display)
    if op=="list":
        return {"display":display,"pid":pid,"front":front,"windows":own,"panels":service,
                "offDisplay":foreign_display}
    if op not in ("click","drag","scroll","type","key"):
        raise ValueError("unknown operation")
    if len(service)>1 and payload["wid"] is None:
        raise ValueError("ambiguous service panels; specify --wid")
    candidates = service or own
    if payload["wid"] is not None:
        candidates = [w for w in own+service if w["wid"]==payload["wid"]]
    x,y=payload.get("x"),payload.get("y")
    if x is not None:
        x,y=x+display["x"],y+display["y"]
        candidates=[w for w in candidates if w["box"]["X"]<=x<w["box"]["X"]+w["box"]["Width"] and
                    w["box"]["Y"]<=y<w["box"]["Y"]+w["box"]["Height"]]
    if len(candidates)!=1:
        raise ValueError("no unique target; inspect list and specify --wid")
    w=candidates[0]
    if w["pid"]==front or pid==front:
        raise RuntimeError("AI app is already foreground; refusing background input")
    xy=(0,0) if x is None else (x-w["box"]["X"],y-w["box"]["Y"])
    raw=input_command(4,{"type":"unicode","key":"combo"}.get(op,op),w,{"pid":front},*xy)
    if op=="drag":
        raw += [f"{payload['x2']-payload['x']},{payload['y2']-payload['y']}"]
    elif op=="scroll":
        raw += [str(payload["delta"])]
    elif op in ("type","key"):
        raw += [payload["value"]]
    r=sp.run(raw,capture_output=True,text=True,timeout=8)
    return {"status":r.returncode,"wid":w["wid"],"pid":w["pid"],"panel":w in service,
            "observation":json.loads(r.stdout) if r.stdout.strip() else None}


def stop(signum, frame):
    raise KeyboardInterrupt


def place_initial(pid, display, title_prefix):
    windows=[w for w in state(pid)["windows"] if w["title"] and w["title"].startswith(title_prefix)]
    if not windows:
        return False
    pending=[w for w in windows if not on_display(w,display)]
    for w in pending:
        cmd("windows","place",pid,w["title"],display["x"]+50,display["y"]+65)
    return not pending


def serve(args):
    path=args.socket.resolve()
    signal.signal(signal.SIGTERM,stop)
    os.umask(0o077)
    with socket.socket(socket.AF_UNIX) as server, TemporaryDirectory(dir=path.parent) as scratch:
        scratch=Path(scratch)
        server.bind(str(path))
        try:
            prior_front=all_state(os.getpid())["front"]
            prior_focus=state(prior_front)["focus"]
            with child(scratch/"display.jsonl","display","--persistent") as process:
                display=wait(scratch/"display.jsonl","virtual",process)
                r=sp.run([Path(".work/poc-native"),"launch",args.app,*args.app_arg],capture_output=True,text=True,timeout=10)
                if r.returncode:
                    raise RuntimeError(r.stderr.strip() or f"launch failed ({r.returncode})")
                pid_value, started = r.stdout.split()
                pid=int(pid_value)
                try:
                    retry(lambda:place_initial(pid,display,args.initial_title_prefix))
                    server.listen(1)
                    print(json.dumps({"socket":str(path),"pid":pid,"display":display}),flush=True)
                    while True:
                        conn,_=server.accept()
                        with conn,conn.makefile("rb") as data:
                            conn.settimeout(10)
                            finish=False
                            try:
                                payload=json.loads(data.readline(65536))
                                finish=payload["op"]=="stop"
                                result={"stopping":True} if finish else dispatch(payload,pid,display,scratch)
                            except (ValueError,KeyError,TypeError,OSError,RuntimeError,sp.SubprocessError) as e:
                                result={"error":str(e)}
                            try:
                                conn.sendall(json.dumps(result).encode()+b"\n")
                            except OSError:
                                pass
                            if finish:
                                break
                finally:
                    try:
                        if prior_focus and state(pid)["front"]==pid:
                            cmd("windows","front",prior_front,prior_focus)
                    finally:
                        terminated=cmd("poc-native","terminate",pid,started)
                        terminated.check_returncode()
        finally:
            path.unlink()


def main():
    p=argparse.ArgumentParser()
    sub=p.add_subparsers(dest="op",required=True)
    for name in ("start","stop","list","screenshot","click","drag","scroll","type","key"):
        s=sub.add_parser(name)
        s.add_argument("--socket",type=Path,required=True)
        if name=="start":
            s.add_argument("app")
            s.add_argument("--app-arg",action="append",default=[])
            s.add_argument("--initial-title-prefix",default="")
            s.add_argument("--accept-shared-session",required=True,action="store_true")
        elif name=="screenshot":
            s.add_argument("output",type=Path)
        elif name not in ("list","stop"):
            s.add_argument("--wid",type=int)
            if name in ("click","drag","scroll"):
                s.add_argument("x",type=float)
                s.add_argument("y",type=float)
            if name=="drag":
                s.add_argument("x2",type=float)
                s.add_argument("y2",type=float)
            if name=="scroll":
                s.add_argument("delta",type=int)
            if name in ("type","key"):
                s.add_argument("value")
    args=p.parse_args()
    if args.op=="start":
        try:
            return serve(args)
        except KeyboardInterrupt:
            return
    if any(not math.isfinite(v) for v in vars(args).values() if isinstance(v,float)):
        p.error("coordinates must be finite")
    payload={k:v for k,v in vars(args).items() if k not in ("socket","output")}
    result=request(args.socket,payload)
    if "png" in result:
        args.output.write_bytes(base64.b64decode(result["png"]))
        result={"captured":str(args.output)}
    print(json.dumps(result))
    return int("error" in result or result.get("status",0)!=0)


if __name__=="__main__":
    raise SystemExit(main())
