from contextlib import ExitStack
import json
from pathlib import Path
from queue import Empty, Queue
import re
import subprocess as sp
import sys
from threading import Thread
import time

from lab import Handler, HTML, ThreadingHTTPServer

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ime_retry import compose_a, debugger_page_events


URL = "http://127.0.0.1:49317/trial?role=F&canvas-probe=1"
TITLE = "Parachute Debugger F"
POINT = "120,246,c"
RECORD = """<script>
for (const kind of ["mousedown","mousemove","mouseup"]) ink.addEventListener(kind, e => {
  const box = ink.getBoundingClientRect();
  emit("canvas-event", {event:kind, x:e.clientX, y:e.clientY, local:[e.clientX-box.x,e.clientY-box.y],
    buttons:e.buttons, trusted:e.isTrusted, meta:e.metaKey, pageTime:performance.now()});
});
if (location.search.includes("boundary=1")) {
  ink.addEventListener("pointerdown", e => {
    ctx.clearRect(0,0,100,110);
    ink.setPointerCapture(e.pointerId);
  });
  for (const kind of ["pointerdown","pointermove","pointerup","gotpointercapture","lostpointercapture"])
    document.addEventListener(kind, e => {
      const box = ink.getBoundingClientRect();
      const inside = e.clientX >= box.left && e.clientX < box.right && e.clientY >= box.top && e.clientY < box.bottom;
      emit("pointer-trace", {event:kind,x:e.clientX,y:e.clientY,inside,canvas:e.target===ink,
        buttons:e.buttons,button:e.button,captured:ink.hasPointerCapture(e.pointerId),
        pageTime:performance.now()});
      });
  ink.addEventListener("mousemove", e => {
    if (e.clientX === 100 && e.clientY === 201)
      emit("reentry-ink", {painted:ctx.getImageData(e.offsetX,e.offsetY,1,1).data[3] !== 0});
  });
  addEventListener("keydown", e => emit("key-trace", {key:e.key,code:e.code,composing:e.isComposing}));
}
let prior = performance.now();
let gaps = [];
function sample(t) {
  if (t >= prior) gaps.push(t-prior);
  prior = t;
  if (gaps.length === 30) { emit("raf", {gaps,pageTime:t}); gaps = []; }
  requestAnimationFrame(sample);
}
requestAnimationFrame(sample);
</script>"""


class CanvasHandler(Handler):
    def do_GET(self):
        if self.path == "/canvas-command":
            try:
                command = self.server.commands.get(timeout=1)
            except Empty:
                command = "wait"
            self.reply(command)
        elif self.path in ("/trial?role=F&canvas-probe=1", "/trial?role=F&canvas-probe=1&boundary=1"):
            self.reply(HTML + RECORD, "text/html")
        else:
            super().do_GET()


def clock():
    return time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)


def call(*args):
    return sp.check_output(args, text=True, timeout=8).strip()


def apple(app, *lines):
    return call("osascript", "-e", f'tell application "{app}"',
                *(part for line in lines for part in ("-e", line)), "-e", "end tell")


def keys(*lines):
    return apple("System Events", *lines)


def mouse(*args):
    call("./cross-park-laqd26lb/mouse", *args)


def rows(path):
    return [json.loads(row) for row in path.read_text().splitlines() if row.endswith("}")]


def wait(test, limit=10):
    until = time.monotonic() + limit
    while time.monotonic() < until:
        if result := test():
            return result
        time.sleep(.05)
    raise RuntimeError("Gate timed out")


def start(stack, path, *command):
    process = sp.Popen(command, stdout=stack.enter_context(path.open("w")), stderr=sp.STDOUT)
    def stop():
        if process.poll() is None:
            process.terminate()
        process.wait(timeout=5)
    stack.callback(stop)


def windows(pid):
    return {int(k):tuple(map(int,(x,y,w,h))) for k,h,w,x,y in re.findall(
        r'CG (\d+) \{\s+Height = (\d+);\s+Width = (\d+);\s+X = "?(-?\d+)"?;\s+Y = "?(-?\d+)"?;',
        call("./engine-workspace-state", pid))}


def menu_item(folder, label, name):
    path = folder / f"{name}.png"
    time.sleep(.35)
    call("/usr/bin/perl","-e","alarm 5; exec @ARGV","/usr/sbin/screencapture",
         "-x","-R","420,195,1180,415",str(path))
    result = sp.run(["./cross-park-laqd26lb/ocr",str(path),"420","195","1180","415"],
                    capture_output=True,text=True,check=True,timeout=8)
    labels = result.stdout
    for line in labels.splitlines():
        if label in line:
            return line.split()[0]
    raise RuntimeError(f"Missing {label}: {labels}")


def main():
    folder, human, route = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
    boundary = route == "cdp" and sys.argv[4:] == ["boundary"]
    native_variants = sys.argv[4:] if route == "native" else []
    if route not in ("cdp","native"):
        raise ValueError("Use cdp or native")
    folder.mkdir()
    events = folder / "events.jsonl"
    pid = call("pgrep","-x","Google Chrome")
    physical = (850,110,640,540)
    virtual = (-1268,44,640,540)

    def find(frame):
        return next((wid for wid, bounds in windows(pid).items() if bounds == frame), None)

    def human_events():
        return list(debugger_page_events(rows(human)))

    def post():
        keys("key code 40","delay 0.2","key code 0")
        return 0

    def mark():
        return compose_a(events=human_events, focused=lambda: human_events()[-1].get("focused"),
            focus=lambda: mouse(POINT),
            select_abc=lambda: call("./pause-input-source","restore","com.apple.keylayout.ABC","1","0"),
            clear=lambda: keys("key code 53",'keystroke "a" using command down',"key code 51"),
            select_japanese=lambda: call("./pause-input-source","japanese"),
            post_keys=post, emit=lambda **r: log("ime", r))

    def marks_since(since):
        return [r for r in human_events() if r["ns"] >= since and
                r["kind"] in ("compositionupdate","compositionend","blur")]

    def stage(name, wid, variant=None):
        with ExitStack() as stack:
            capture = folder / (name + ".frames")
            start(stack, capture, "./canvas-window-probe","capture",str(wid))
            wait(lambda: rows(capture), 7)
            begin = clock()
            if route == "cdp":
                server.commands.put(name)
                result = wait(lambda: next((r for r in rows(events) if r.get("phase") == name and
                                           r.get("kind") == "canvas-dispatched"),None))
                if result.get("error"):
                    raise RuntimeError(result)
            else:
                with (folder / (name+".native")).open("w") as output:
                    sp.run(["./canvas-window-probe","native",str(wid),"87", *([variant] if variant else [])],
                           stdout=output,check=True,timeout=6)
            time.sleep(.25)
            log("trial",dict(kind="phase", phase=name, window=wid, begin=begin, end=clock()))

    def move(name, previous):
        cap = folder / (name + ".physical")
        with ExitStack() as stack:
            start(stack,cap,"/usr/bin/perl","-e","alarm 17; exec @ARGV","./physical-frames")
            start(stack,folder / (name+".timeline"),"./chrome-display-timeline",pid)
            start(stack,folder / (name+".appearance"),"/usr/bin/log","stream","--level","debug","--style","ndjson",
                "--predicate",'process == "WindowServer" AND subsystem == "com.apple.SkyLight" AND '
                '(eventMessage CONTAINS "SetWindowHasKeyAppearance" OR eventMessage CONTAINS "SetWindowHasMainAppearance")')
            wait(lambda: any(l.startswith("ready ") for l in cap.read_text().splitlines()))
            mouse("1305,14,c","1354,225")
            if name == "park":
                mouse(menu_item(folder, "Park Chrome Window (5s delay)", "park-menu"))
                item = menu_item(folder,TITLE,"park-item")
            else:
                mouse(menu_item(folder,TITLE,"restore-menu"))
                item = menu_item(folder,"Restore Chrome Window (5s delay)","restore-item")
            mouse(item+",c")
            gate = mark()
            log("trial",dict(kind="move-start", phase=name, mark=gate))
            target = virtual if name == "park" else physical
            if name == "park" and native_variants:
                wid = wait(lambda: previous not in windows(pid) and
                           next((box["window"] for box in relay_state()
                                 if box["window"] not in existing), None), 10)
            else:
                wid = wait(lambda: previous not in windows(pid) and find(target),10)
            if name == "park":
                wait(lambda: any(target["window"] == wid for target in relay_state()),6)
            time.sleep(.45)
            assert not any(r["kind"] in ("compositionend","blur") for r in marks_since(gate)), marks_since(gate)
            log("trial",dict(kind="move-end", phase=name, window=wid, frame=windows(pid)[wid], mark=gate))
            return wid, gate

    def log(channel, row):
        with events.open("a") as output:
            print(json.dumps(dict(ns=clock(),channel=channel,**row),ensure_ascii=False),file=output)

    def relay_state():
        state = call(sys.executable,"-B","engine-multi-probe.py")
        return [{"window":int(wid)} for wid in re.findall(r"'window': (\d+)",state)]

    with ThreadingHTTPServer(("127.0.0.1",49317),CanvasHandler) as server:
        server.commands = Queue()
        server.record = log
        Thread(target=server.serve_forever,daemon=True).start()
        existing = set(windows(pid))
        apple("Google Chrome",'activate','repeat with w in (get every window)',
            f'if title of w is "{TITLE}" or title of w is "Parachute Auth Fixture" then close w','end repeat',
            'make new window','set bounds of front window to {850,110,1490,650}',
            f'set URL of active tab of front window to "{URL + ("&boundary=1" if boundary else "")}"')
        old = wait(lambda: find(physical))
        if route == "cdp":
            wait(lambda: any(r.get("kind") == "canvas-ready" for r in rows(events)),7)
        mouse("925,275,c",POINT)
        if native_variants:
            parked, _ = move("park",old)
            for variant in native_variants:
                gate = mark()
                stage(variant,parked,variant)
                log("trial",dict(kind="mark-readback", phase=variant, events=marks_since(gate)))
            keys("key code 36")
            return
        if boundary:
            gate = mark()
            call("./cross-app-position", pid, str(old), str(virtual[0]), str(virtual[1]))
            try:
                wait(lambda: windows(pid).get(old) == virtual)
                log("trial",dict(kind="boundary-placement",window=old, frame=virtual, events=marks_since(gate)))
                keys("key code 36")
                with ExitStack() as stack:
                    start(stack, folder / "boundary.timeline", "./chrome-display-timeline", pid)
                    start(stack, folder / "boundary.appearance", "/usr/bin/log", "stream", "--level", "debug",
                        "--style", "ndjson", "--predicate",
                        'process == "WindowServer" AND eventMessage CONTAINS "SetWindowHasKeyAppearance"')
                    wait(lambda: any(r["kind"] == "ready" for r in rows(folder / "boundary.timeline")))
                    for variant in ("boundary-none","boundary-left","boundary-left","boundary-none"):
                        gate = mark()
                        events_before = len(rows(events))
                        start_ns = clock()
                        server.commands.put(variant)
                        result = wait(lambda: next((r for r in rows(events)[events_before:] if r.get("phase") == variant and
                                                   r.get("kind") == "canvas-dispatched"),None))
                        if result.get("error"):
                            raise RuntimeError(result)
                        time.sleep(.25)
                        type_at = clock()
                        keys("key code 42")
                        time.sleep(.3)
                        log("trial",dict(kind="boundary-result", phase=variant, window=old, gate=gate,
                                         start=start_ns, typeAt=type_at, end=clock(), events=marks_since(gate),
                                         nextInA=[e for e in human_events() if e["ns"]>=type_at and e.get("kind") in ("keydown","input")]))
                        keys("key code 36")
            finally:
                call("./cross-app-position", pid, str(old), str(physical[0]), str(physical[1]))
                wait(lambda: windows(pid).get(old) == physical)
                server.commands.put("stop")
            return
        gate = mark()
        stage("before",old)
        log("trial",dict(kind="mark-readback", phase="before", events=marks_since(gate)))
        parked, gate = move("park",old)
        stage("parked",parked)
        log("trial",dict(kind="mark-readback", phase="parked", events=marks_since(gate)))
        restored, gate = move("restore",parked)
        stage("restored",restored)
        log("trial",dict(kind="mark-readback", phase="restored", events=marks_since(gate)))
        keys("key code 36")
        time.sleep(.25)
        log("trial",dict(kind="return-readback",events=marks_since(gate)))
        server.commands.put("stop")


if __name__ == "__main__":
    main()
