import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
from queue import Empty, Queue
import sys
from threading import Thread
from urllib.parse import urlsplit
import time


HTML = """<!doctype html><meta charset=utf-8><title>Parachute Debugger Fixture</title>
<style>
html,body{margin:0}
button,input,canvas{position:absolute;left:12px}
button{top:30px;width:110px;height:32px}
input{top:72px;width:235px;height:28px}
canvas{top:120px;background:#dfe}
</style>
<button id="counter">0</button><input id="entry" autofocus>
<canvas id="ink" width=220 height=110></canvas>
<div style="height:1700px"></div>
<div id="actions" style="position:absolute;top:245px;left:12px;display:grid;gap:4px">
<a id="blank" href="?role=N" target="_blank">Fixture new tab</a>
<a id="popup" href="?role=N">Fixture popup</a>
<a id="alertButton" href="#">Fixture alert</a>
<a id="confirmButton" href="#">Fixture confirm</a>
<a id="leave" href="?role=D">Fixture beforeunload</a>
<label>Fixture open <input id="openFile" type="file" style="position:static"></label>
<a id="save" href="#">Fixture save picker</a>
<a id="download" href="/fixture-download" download>Fixture download</a>
</div>
<script>
const role = new URL(location.href).searchParams.get("role");
document.title = "Parachute Debugger " + role;
if (["O1", "O2", "O3"].includes(role)) {
  const marker = document.createElement("div");
  marker.style.cssText = "position:fixed;inset:32px 0 0;z-index:9999;pointer-events:none;font:24px monospace";
  document.body.append(marker);
  const channel = Number(role[1]) - 1;
  setInterval(() => {
    const ticks = Math.floor(performance.now() / 125);
    const rgb = [32, 32, 32];
    rgb[channel] = 96 + (ticks * (channel + 3) % 149);
    marker.style.background = "rgb(" + rgb.join(",") + ")";
    marker.textContent = role + ": " + ticks;
  }, 125);
}
const emit = (kind, fields={}) => fetch("/page-result",{method:"POST",keepalive:true,
  body:JSON.stringify({role,kind,focused:document.hasFocus(),viewport:[innerWidth,innerHeight],...fields})}).catch(()=>{});
for (const kind of ["focus","blur","visibilitychange","resize","compositionstart","compositionupdate",
                    "compositionend","keydown","input"]) {
  addEventListener(kind, e=>emit(kind,{value:entry.value,key:e.key,marked:e.data,
    composing:e.isComposing,visibility:document.visibilityState}),true);
}
counter.onclick = () => {counter.textContent = Number(counter.textContent)+1;
  emit("click",{count:Number(counter.textContent)});};
const ctx = ink.getContext("2d");
for (const kind of ["mousedown","mousemove","mouseup"])
  ink.addEventListener(kind,e=>{
    if(e.buttons & 1) ctx.fillRect(e.offsetX,e.offsetY,4,4);
    emit(kind,{buttons:e.buttons,x:e.offsetX,y:e.offsetY});
  });
setInterval(()=>{ctx.clearRect(120,0,100,20);ctx.fillText(String(performance.now()),120,12);},125);
if (["M","F","N"].includes(role)) {
  ink.style.background = "#ff00ff";
  ink.style.width = "min(500px, 90vw)";
  ink.style.height = "min(300px, 80vh)";
}
if (role !== "B") actions.remove();
else {
  if (location.search.includes("workspace")) {
    const frame = document.createElement("iframe");
    frame.src = "/workspace-frame";
    frame.style = "position:absolute;top:370px;left:12px;width:590px;height:72px";
    document.body.append(frame);
  }
  popup.onclick = e => {
    e.preventDefault();
    const handle = window.open(popup.href, "", "popup,width=500,height=380");
    emit("window-open-return", {hasHandle:handle !== null});
  };
  alertButton.onclick = e => { e.preventDefault(); alert("Fixture alert"); emit("dialog-return",{type:"alert"}); };
  confirmButton.onclick = e => { e.preventDefault(); emit("dialog-return",{type:"confirm",accepted:confirm("Fixture confirm")}); };
  let leaving = false;
  leave.onclick = () => { leaving = true; };
  addEventListener("beforeunload", e => {
    if (!leaving) return;
    leaving = false;
    emit("beforeunload", {stickyActivation:navigator.userActivation.hasBeenActive});
    e.preventDefault();
    e.returnValue = true;
  });
  save.onclick = async e => {
    e.preventDefault();
    try { await showSaveFilePicker({suggestedName:"parachute-fixture.txt"}); emit("save-return",{accepted:true}); }
    catch (error) { emit("save-return",{error:error.name}); }
  };
  addEventListener("scroll", () => emit("scroll",{y:scrollY}), {passive:true});
}
if (role === "A" && location.search.includes("race")) {
  const anchor = document.createElement("a");
  anchor.href = "/human-download";
  anchor.download = "parachute-human-fixture.txt";
  anchor.textContent = "Human download";
  anchor.style = "position:absolute;top:245px;left:12px";
  anchor.onclick = () => emit("human-download");
  document.body.append(anchor);
}
emit("load",{url:location.href,bounds:[screenX,screenY,outerWidth,outerHeight]});
</script>"""

WORKSPACE_FRAME = """<!doctype html><meta charset=utf-8>
<a href="/trial?role=N" target="_blank">Frame tab</a>
<a href="/trial?role=N" id="proxy">Frame popup</a>
<script>
const emit = (kind, fields) => fetch("/page-result", {method:"POST", keepalive:true,
  body:JSON.stringify({role:"frame", kind, ...fields})});
proxy.onclick = event => {
  event.preventDefault();
  history.pushState({}, "", "/workspace-frame#spa");
  const child = window.open("", "fixture-popup");
  emit("proxy", {handle:!!child, readableLocation:typeof child?.location?.href, spa:location.hash});
  if (!child) return;
  child.location = "/workspace-target";
  setTimeout(() => child.postMessage({probe:42}, location.origin), 650);
  setTimeout(() => { child.close(); emit("proxy-close", {closed:child.closed}); }, 1300);
};
</script>"""

WORKSPACE_TARGET = """<!doctype html><meta charset=utf-8>
<title>Workspace target</title><body style="background:magenta">
<script>
addEventListener("message", event => fetch("/page-result", {method:"POST", keepalive:true,
  body:JSON.stringify({role:"target", kind:"proxy-message", data:event.data, origin:event.origin,
    trusted:event.isTrusted, source:!!event.source, opener:!!window.opener})}));
</script>"""

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, body, mime="text/plain"):
        data = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", mime + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path.startswith("/trial?role="):
            self.reply(HTML, "text/html")
        elif self.path == "/fixture-download":
            self.reply("Parachute synthetic download")
        elif urlsplit(self.path).path == "/ai-download":
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Disposition", 'attachment; filename="parachute-ai-fixture.txt"')
            self.send_header("Content-Length", "8193")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            self.wfile.write(b"A" * 8192)
            self.wfile.flush()
            time.sleep(12)
            self.wfile.write(b"I")
        elif self.path == "/human-download":
            self.reply("Parachute synthetic human download")
        elif self.path == "/workspace-frame":
            self.reply(WORKSPACE_FRAME, "text/html")
        elif self.path == "/workspace-target":
            self.reply(WORKSPACE_TARGET, "text/html")
        elif self.path == "/debugger-next":
            try:
                command = self.server.commands.get(timeout=6)
            except Empty:
                command = "wait"
            try:
                if command != "wait" and (gate := getattr(self.server, "gate", None)):
                    if not gate(command, self.reply):
                        self.reply("wait")
                else:
                    self.reply(command)
            except (BrokenPipeError, ConnectionResetError):
                pass
        else:
            self.send_error(404)

    def do_POST(self):
        if self.path not in ("/debugger-result", "/page-result"):
            self.send_error(404)
            return
        length = int(self.headers.get("Content-Length", "0"))
        if not 0 < length < 4096:
            self.send_error(400)
            return
        row = json.loads(self.rfile.read(length))
        self.server.record(self.path, row)
        self.reply("ok")


def add_preflight_arguments(parser):
    parser.add_argument("--preflight", type=Path)
    parser.add_argument("--inventory", type=Path)


def serve_commands(server, args, url):
    server.commands = Queue()
    if args.preflight:
        sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
        from chrome_trial_live import Rejected, dispatch_fixture_command

        def gate(command, deliver, channel="sent"):
            def send(raw, send_ns):
                server.record(channel, {"op": json.loads(raw)["op"], "send_ns": send_ns})
                deliver(raw)

            try:
                expected = json.loads(args.preflight.read_text())
                dispatch_fixture_command(expected, args.inventory.resolve(), command, send)
            except (BrokenPipeError, ConnectionResetError):
                raise
            except (Rejected, OSError, ValueError, KeyError, TypeError):
                server.record("refused", {})
                return False
            return True

        server.gate = gate
    Thread(target=server.serve_forever, daemon=True).start()
    print(url, flush=True)
    try:
        for line in sys.stdin:
            command = line.strip()
            if args.preflight:
                if command == "stop":
                    break
                gate(command, server.commands.put, "issued")
            else:
                server.record("issued", {"op": command})
                server.commands.put(command)
                if command == "stop":
                    break
    finally:
        server.shutdown()


def validate_preflight_arguments(parser, args):
    if bool(args.preflight) != bool(args.inventory):
        parser.error("--preflight and --inventory must be supplied together")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("port", nargs="?", default=0, type=int)
    add_preflight_arguments(parser)
    args = parser.parse_args()
    validate_preflight_arguments(parser, args)
    with args.output.open("x") as log, ThreadingHTTPServer(("127.0.0.1", args.port), Handler) as server:
        server.record = lambda channel, row: print(json.dumps({"ns": time.clock_gettime_ns(time.CLOCK_UPTIME_RAW),
            "channel": channel, **row}), file=log, flush=True)
        serve_commands(server, args, f"http://127.0.0.1:{server.server_port}/trial?role=A")


if __name__ == "__main__":
    main()
