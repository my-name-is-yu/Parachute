import argparse
from contextlib import contextmanager, ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import signal
import subprocess as sp
import threading
import time

from trial import WORK, child, drive, rows, wait

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
HTML = """<!doctype html><title>Parachute Lab ROLE</title>
<style>body{margin:0}canvas{display:block;background:#eee}input{margin:15px;width:300px}</style>
<canvas width=450 height=150></canvas><input autofocus>
<script>
const canvas=document.querySelector('canvas'), input=document.querySelector('input');
const ctx=canvas.getContext('2d'); let down=false, segments=0, model='';
const log=(kind,extra={})=>fetch('/event/ROLE',{method:'POST',body:JSON.stringify(
  {kind,length:input.value.length,prefix:'123456'.repeat(8).startsWith(input.value),
   modelAgent:model==='agent',modelLiteral:model==='ka',modelJapanese:model==='日本語',...extra})});
const xy=e=>[e.offsetX,e.offsetY];
canvas.onpointerdown=e=>{down=true;segments=0;ctx.beginPath();ctx.moveTo(...xy(e));log('down')};
canvas.onpointermove=e=>{if(down){ctx.lineTo(...xy(e));ctx.stroke();segments++}};
canvas.onpointerup=()=>{down=false;const pixels=ctx.getImageData(0,0,450,150).data;
  log('stroke',{segments,ink:pixels.filter((v,i)=>i%4===3 && v>0).length})};
canvas.onwheel=e=>log('wheel',{moved:e.deltaY!==0});
input.oninput=e=>{model=input.value;log('input',{composing:e.isComposing,undo:e.inputType==='historyUndo'})};
for(const type of ['compositionstart','compositionupdate','compositionend'])
  input.addEventListener(type,e=>log(type,{japanese:e.data==='か'}));
window.onblur=()=>log('blur');
log('ready',{inset:outerHeight-innerHeight});
</script>""".encode()


@contextmanager
def page(out):
    lock = threading.Lock()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            if self.path not in ("/A", "/B"):
                self.send_error(404)
                return
            b = HTML.replace(b"ROLE", self.path[1:].encode())
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(b)))
            self.end_headers()
            self.wfile.write(b)

        def do_POST(self):
            n = int(self.headers.get("Content-Length", 0))
            if self.path not in ("/event/A", "/event/B") or not 0 < n < 2048:
                self.send_error(400)
                return
            r = json.loads(self.rfile.read(n))
            r["t"] = now()
            with lock, (out / f"{self.path[-1]}.jsonl").open("a") as f:
                f.write(json.dumps(r) + "\n")
            self.send_response(204)
            self.end_headers()

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}"
        finally:
            server.shutdown()
            thread.join()


def now():
    return time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)


def cmd(tool, *args):
    return sp.run([WORK / tool, *map(str, args)], text=True, capture_output=True, timeout=5)


def state(pid):
    r = cmd("windows", "state", pid)
    r.check_returncode()
    return json.loads(r.stdout)


def find(pid, title):
    def lookup():
        matches = [r for r in state(pid)["windows"] if r["title"].startswith(title)]
        return matches[0] if len(matches) == 1 else None
    return retry(lookup)


def retry(fn):
    for _ in range(40):
        value = fn()
        if value:
            return value
        time.sleep(.07)
    raise RuntimeError("expected state not reached")


def chrome(stack, out, role, url, quiet_flag=None):
    profile = (out / f"profile-{role}").resolve()
    (profile / "Default").mkdir(parents=True)
    (profile / "Default" / "Preferences").write_text(json.dumps(
        {"download": {"default_directory": str((out / "saved").resolve())},
         "savefile": {"default_directory": str((out / "saved").resolve())}}))
    proc = stack.enter_context(child(out / f"chrome-{role}.log", CHROME, f"--user-data-dir={profile}",
        "--no-first-run", "--no-default-browser-check", "--disable-background-networking",
        "--window-size=740,570", *([quiet_flag] if quiet_flag else [url + "/" + role])))
    if quiet_flag:
        retry(lambda: proc.poll() is None and (profile / "SingletonSocket").is_symlink())
        sp.run([CHROME, f"--user-data-dir={profile}", "--new-window", url + "/" + role],
               capture_output=True, check=True, timeout=8)
    ready = wait(out / f"{role}.jsonl", "ready", proc)
    return find(proc.pid, f"Parachute Lab {role}"), ready


def focus(target):
    if state(target["pid"])["front"] == target["pid"]:
        return
    cmd("windows", "front", target["pid"], target["title"]).check_returncode()
    retry(lambda: state(target["pid"])["front"] == target["pid"])


def place(target, display):
    prefix = target["title"]
    retry(lambda: not cmd("windows", "place", target["pid"], prefix,
                          display["x"] + 50, display["y"] + 65).returncode)
    def placed():
        matches = [w for w in state(target["pid"])["windows"] if w["wid"] == target["wid"]]
        return matches[0] if len(matches)==1 and on_display(matches[0],display) else None
    return retry(placed)


def move_human(a):
    retry(lambda: not cmd("windows", "place", a["pid"], a["title"], 120, 100).returncode)
    return find(a["pid"],a["title"])


def on_display(target, d):
    b = target["box"]
    return (d["x"] <= b["X"] and b["X"] + b["Width"] <= d["x"] + d["width"] and
            d["y"] <= b["Y"] and b["Y"] + b["Height"] <= d["y"] + d["height"])


def input_command(mode, op, target, front, x=100, y=100):
    return drive(mode, op, target, front) + [target["title"], str(x), str(y)]


def post(mode, op, target, front, x=100, y=100):
    before = now()
    r = sp.run(input_command(mode, op, target, front, x, y), capture_output=True, text=True, timeout=5)
    return {"op":op, "status":r.returncode, "observation":r.stdout.strip(), "t":before}


def save(mode, b, a, out, write_page=True):
    posts = [post(mode, "save", b, a)]
    time.sleep(.4)
    s = state(b["pid"])
    known = {b["wid"]}
    candidates = [r for r in s["windows"] if r["wid"] not in known and r["title"] in ("Save", "Save As")]
    if not write_page:
        return {"appeared":bool(s["sheets"] or candidates),"before":s,"posts":posts}
    target = candidates[0] if len(candidates) == 1 else b
    for op in ("select", "text", "return"):
        posts.append(post(mode, op, target, a))
    def written():
        return any(p.is_file() and "Parachute Lab B" in p.read_text(errors="replace")
                   for p in (out / "saved").glob("agent*.html"))
    deadline = time.monotonic() + 1.5
    while not written() and time.monotonic() < deadline:
        time.sleep(.1)
    return {"appeared":bool(s["sheets"] or candidates),"before":s,"after":state(b["pid"]), "posts":posts,
            "wrote":written()}


def chrome_trial(out, mode, human, display, only_drag=False, skip_new=False):
    with page(out) as url, ExitStack() as stack:
        b, ready = chrome(stack, out, "B", url)
        b = place(b, display)
        if human == "chrome":
            a, _ = chrome(stack, out, "A", url)
            # Explicitly put A on the principal display before observing.
            a = move_human(a)
        else:
            proc = stack.enter_context(child(out / "human.jsonl", "fixture", "human", 0))
            a = wait(out / "human.jsonl", "ready", proc) | {"title":"Parachute Workspace Human Fixture"}
        focus(b if mode == 0 else a)
        foreground = a if mode else b
        baseline = state(a["pid"])
        started = now()
        with (out / "human-post.log").open("w") as log:
            writer = None if not mode else sp.Popen(input_command(0,"human",a,a), stdout=log, stderr=log)
            try:
                time.sleep(.25)
                y = ready["inset"]
                posts = [post(mode, "drag", b, foreground, 60, y + 65)]
                if not only_drag:
                    posts += [post(mode,"field",b,foreground,100,y+175),
                              post(mode,"text",b,foreground)]
                    save_result = save(mode, b, foreground, out)
                    if not skip_new:
                        posts.append(post(mode,"new",b,foreground))
                else:
                    save_result = {}
            finally:
                human_status = writer.wait(timeout=8) if writer else None
        time.sleep(.4)
        last = state(a["pid"])
        bs = state(b["pid"])
        br = rows(out / "B.jsonl")
        ar = rows(out / ("A.jsonl" if human == "chrome" else "human.jsonl"))
        actual = [r for r in ar if r["kind"] == ("input" if human == "chrome" else "text")]
        return {"mode":mode,"human":human,"posts":posts,"save":save_result,"humanStatus":human_status,
                "aExact":[r["length"] for r in actual if r["prefix"]] == list(range(1,49)) and len(actual)==48,
                "aReceived":len(actual),
                "aBlur":any(r["t"]>=started and r["kind"] in ("blur","NSWindowDidResignKeyNotification") for r in ar),
                "aLayoutEvent":any(r["t"]>=started and r["kind"] in
                                   ("NSWindowDidMoveNotification","NSWindowDidResizeNotification") for r in ar),
                "aUnchanged":all(last[k]==baseline[k] for k in ("front","pointer","focus","windows")),
                "stroke":any(r["kind"]=="stroke" and r["ink"]>20 and r["segments"]>=2 for r in br),
                "model":any(r["kind"]=="input" and r["modelAgent"] for r in br),
                "new":[{"title":r["title"],"bounds":r["box"],"onDisplay":on_display(r,display)} for r in bs["windows"]
                       if not only_drag and r["wid"]!=b["wid"] and r["title"].startswith("New Tab")]}


def pids():
    return {int(x) for x in sp.run(["pgrep","-x","TextEdit"], capture_output=True, text=True).stdout.split()}


@contextmanager
def textedit(out):
    document = out / ("ParachuteTextEdit" + str(now()) + ".txt")
    document.write_text("disposable sample text for drag selection\n")
    previous = pids()
    sp.run(["open","-n","-a","TextEdit",str(document.resolve())], check=True)
    started = retry(lambda:pids()-previous)
    if len(started) != 1:
        raise RuntimeError("separate TextEdit PID not uniquely identified")
    pid = started.pop()
    try:
        yield find(pid,document.stem)
    finally:
        if pid in pids():
            os.kill(pid, signal.SIGTERM)
            retry(lambda:pid not in pids())


def text_state(b):
    r = cmd("windows","text-state",b["pid"],b["title"])
    return json.loads(r.stdout) if not r.returncode else {}


def textedit_trial(out, mode, display):
    with textedit(out) as b, child(out / "human.jsonl","fixture","human",0) as proc:
        b = place(b,display)
        a = wait(out / "human.jsonl","ready",proc) | {"title":"Parachute Workspace Human Fixture"}
        focus(b if mode == 0 else a)
        front = a if mode else b
        baseline = state(a["pid"])
        t = now()
        posts = []
        with (out / "human-post.log").open("w") as log:
            writer = sp.Popen(input_command(0,"human",a,a),stdout=log,stderr=log) if mode else None
            try:
                time.sleep(.25)
                before = text_state(b)
                xy = before.get("xy")
                if xy is None:
                    raise RuntimeError("TextEdit document text area not found")
                x, y = xy[0] - b["box"]["X"], xy[1] - b["box"]["Y"]
                posts.append(post(mode,"drag",b,front,x+9,y+10))
                selection = text_state(b)
                posts.append(post(mode,"text",b,front))
                typed = text_state(b)
                posts.append(post(mode,"undo",b,front))
                undone = text_state(b)
                posts.append(post(mode,"new",b,front))
                time.sleep(.3)
                new_doc = next((r for r in state(b["pid"])["windows"] if r["title"].startswith("Untitled")),None)
                save_result = {}
                if new_doc:
                    posts.append(post(mode,"text",new_doc,front))
                    save_result = save(mode,new_doc,front,out,write_page=False)
            finally:
                status = writer.wait(timeout=8) if writer else None
        e = rows(out / "human.jsonl")
        h = [r for r in e if r["kind"]=="text"]
        last = state(a["pid"])
        return {"mode":mode,"selection":selection,"typed":typed,"undo":undone,"new":new_doc,
                "text":typed.get("hasAgent",False),
                "restoredUndo":bool(typed.get("hasAgent") and undone.get("length")==before.get("length")
                                    and undone.get("selected")==selection.get("selected") and not undone.get("hasAgent")),
                "aExact":[r["length"] for r in h if r["prefix"]]==list(range(1,49)) and len(h)==48,
                "aBlur":any(r["kind"]=="NSWindowDidResignKeyNotification" and r["t"]>=t for r in e),
                "aUnchanged":all(last[k]==baseline[k] for k in ("front","pointer","focus","windows")),
                "posts":posts,"humanStatus":status,"save":save_result}


def input_source(*args):
    r = cmd("input-source",*args)
    if not r.stdout:
        r.check_returncode()
    return json.loads(r.stdout)


def ime_trial(out, mode, display, local=False):
    with page(out) as url, ExitStack() as stack:
        b, ready = chrome(stack,out,"B",url)
        b = place(b,display)
        a, _ = chrome(stack,out,"A",url)
        a = move_human(a)
        focus(a)
        baseline = state(a["pid"])
        original = input_source("state")
        try:
            selected = input_source("japanese")
            time.sleep(.65)
            selected = input_source("state") | {"requestStatus":selected["status"]}
            posts = [post(0,"compose",a,a)]
            time.sleep(.25)
            a_mark = any(r["kind"]=="compositionupdate" and r["japanese"] for r in rows(out/"A.jsonl"))
            client = []
            if local:
                proc = stack.enter_context(child(out / "client.jsonl","fixture","ime-client",display["did"]))
                wait(out / "client.jsonl","client-confirmed",proc)
                client = [r for r in rows(out / "client.jsonl") if r["kind"].startswith("client-")]
            else:
                posts += [post(mode,"field",b,a,100,ready["inset"]+175), post(mode,"compose",b,a)]
            time.sleep(.25)
            a_still_marked = not any(r["kind"]=="compositionend" for r in rows(out/"A.jsonl"))
            b_mark = any(r["kind"]=="compositionupdate" and r["japanese"] for r in rows(out/"B.jsonl"))
            if not local:
                posts.append(post(mode,"return",b,a))
            posts.append(post(0,"return",a,a))
            time.sleep(.3)
            last = state(a["pid"])
        finally:
            restored = input_source("restore",original["current"],int(original["parent"]),int(original["palette"]))
        ar, br = rows(out/"A.jsonl"), rows(out/"B.jsonl")
        return {"original":original,"selected":selected,"restored":restored,
                "aMarked":a_mark,"aUncommittedDuringB":a_mark and a_still_marked,"bMarked":b_mark,
                "aConfirmed":any(r["kind"]=="compositionend" and r["japanese"] for r in ar),
                "bConfirmed":any(r["kind"]=="compositionend" and r["japanese"] for r in br),
                "bLiteral":any(r["kind"]=="input" and r["modelLiteral"] for r in br),
                "aChanged":[k for k in ("front","focus","pointer","windows") if baseline[k]!=last[k]],
                "client":client,"posts":posts}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--isolated-synthetic-vm", action="store_true", required=True)
    parser.add_argument("--human", choices=("fixture","chrome"), default="fixture")
    parser.add_argument("--mode", type=int, choices=(0,3,4,5,6), default=4)
    parser.add_argument("--reps", type=int, choices=range(1,4), default=3)
    parser.add_argument("--drag-only", action="store_true")
    parser.add_argument("--skip-new", action="store_true")
    parser.add_argument("--target", choices=("chrome","textedit","ime","ime-client"), default="chrome")
    args = parser.parse_args()
    args.out.mkdir()
    with child(args.out / "display.jsonl","display",150) as process:
        display = wait(args.out / "display.jsonl","virtual",process)
        for i in range(1,args.reps+1):
            path = args.out / f"rep-{i}"
            path.mkdir()
            (path / "saved").mkdir()
            try:
                if args.target=="chrome":
                    result = chrome_trial(path,args.mode,args.human,display,args.drag_only,args.skip_new)
                elif args.target=="textedit":
                    result = textedit_trial(path,args.mode,display)
                else:
                    result = ime_trial(path,args.mode,display,args.target=="ime-client")
            except (RuntimeError,sp.SubprocessError) as error:
                result = {"error":str(error)}
            (path / "result.json").write_text(json.dumps(result,indent=2)+"\n")
            print(path.name, {k:v for k,v in result.items() if k not in ("posts","save")}, flush=True)


if __name__ == "__main__":
    main()
