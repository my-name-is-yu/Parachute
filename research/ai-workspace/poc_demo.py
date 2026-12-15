import argparse
import json
from pathlib import Path
import subprocess as sp
import time

from apps import child, find, now, page, retry, rows, state, wait
from poc import request
from trial import drive


def demo(out):
    out.mkdir()
    profile = out/"profile"
    default = profile/"Default"
    default.mkdir(parents=True)
    saved = out/"saved"
    saved.mkdir()
    (default/"Preferences").write_text(json.dumps(
        {"savefile":{"default_directory":str(saved)},"download":{"default_directory":str(saved)}}))
    socket = out/"p.sock"
    with page(out) as url, (out/"poc.log").open("w") as log:
        server=sp.Popen(["bash","poc.sh","start","--socket",socket,"--accept-shared-session",
            "com.google.Chrome","--initial-title-prefix=Parachute Lab B",
            f"--app-arg=--user-data-dir={profile}","--app-arg=--no-first-run",
            "--app-arg=--disable-background-networking","--app-arg=--window-size=740,570",
            f"--app-arg={url}/B"],stdout=log,stderr=log)
        def call(op, **payload):
            result=request(socket,{"op":op,"wid":None}|payload)
            if "error" in result or result.get("status",0):
                raise RuntimeError(f"{op}: {result}")
            return result
        def listening():
            if server.poll() is not None:
                raise RuntimeError(f"PoC launch failed; see {out/'poc.log'}")
            if not socket.exists():
                return None
            try:
                return call("list")
            except (OSError,RuntimeError):
                return None
        try:
            deadline=time.monotonic()+25
            listed=None
            while not listed and time.monotonic()<deadline:
                listed=listening()
                if not listed:
                    time.sleep(.1)
            if not listed:
                raise RuntimeError("PoC startup timed out")
            ready=retry(lambda:next((e for e in rows(out/"B.jsonl") if e["kind"]=="ready"),None))
            w=retry(lambda:next((w for w in call("list")["windows"]
                                if w["title"].startswith("Parachute Lab B")),None))
            d=listed["display"]
            x,y=w["box"]["X"]-d["x"],w["box"]["Y"]-d["y"]+ready["inset"]
            screenshot=sp.run(["bash","poc.sh","screenshot","--socket",socket,out/"virtual.png"],
                              capture_output=True,text=True,timeout=12)
            with child(out/"human.jsonl","fixture","human",0) as human, (out/"writer.log").open("w") as f:
                a=wait(out/"human.jsonl","ready",human)
                wait(out/"human.jsonl","NSWindowDidBecomeKeyNotification",human)
                a=find(a["pid"],"Parachute Workspace Human Fixture")
                retry(lambda:state(a["pid"])["front"]==a["pid"])
                writer=sp.Popen(drive(0,"human",a,a),stdout=f,stderr=f)
                try:
                    time.sleep(.25)
                    start=now()
                    call("drag",wid=w["wid"],x=x+65,y=y+90,x2=x+200,y2=y+110)
                    call("scroll",wid=w["wid"],x=x+100,y=y+90,delta=-80)
                    call("click",wid=w["wid"],x=x+100,y=y+175)
                    call("type",wid=w["wid"],value="日本語")
                    call("key",wid=w["wid"],value="cmd+s")
                    retry(lambda:call("list")["panels"])
                    routed=call("type",value="parachutepoc")
                    close=call("key",value="return")
                    end=now()
                finally:
                    writer.wait(timeout=8)
                if writer.returncode:
                    raise RuntimeError(f"A writer stopped ({writer.returncode}); see {out/'writer.log'}")
                a_rows=rows(out/"human.jsonl")
            text=[e for e in a_rows if e["kind"]=="text"]
            events=rows(out/"B.jsonl")
            files=retry(lambda:list(saved.glob("*parachutepoc*.html")))
            return {"canvas":any(e.get("ink",0)>0 and e.get("segments",0)>0 for e in events),
                    "scroll":any(e["kind"]=="wheel" and e.get("moved") for e in events),
                    "japanese":any(e.get("modelJapanese") for e in events),
                    "saved":any("Parachute Lab B" in f.read_text(errors="replace") for f in files),
                    "panelRouted":routed["panel"] and close["panel"],
                    "aExact":len(text)==48 and all(e["prefix"] for e in text),
                    "aResign":any(e["kind"]=="NSWindowDidResignKeyNotification" for e in a_rows),
                    "overlap":any(start<e["t"]<end for e in text),
                    "screen":screenshot.returncode==0,
                    "screenStatus":screenshot.stdout.strip() or screenshot.stderr.strip()}
        finally:
            try:
                call("stop")
            except (OSError,RuntimeError):
                server.terminate()
            server.wait(timeout=12)


def main():
    p=argparse.ArgumentParser()
    p.add_argument("out",type=Path)
    p.add_argument("--isolated-synthetic-vm",required=True,action="store_true")
    p.add_argument("--reps",type=int,default=3,choices=range(1,4))
    a=p.parse_args()
    root=a.out.resolve()
    root.mkdir()
    failed=False
    for i in range(1,a.reps+1):
        out=root/str(i)
        try:
            result=demo(out)
        except (RuntimeError,StopIteration,sp.SubprocessError) as e:
            result={"error":str(e)}
        (out/"result.json").write_text(json.dumps(result)+"\n")
        print(i,result,flush=True)
        failed |= not (all(result.get(k) for k in ("canvas","scroll","japanese","saved","panelRouted","aExact","overlap","screen"))
                       and not result.get("aResign"))
    return int(failed)


if __name__=="__main__":
    raise SystemExit(main())
