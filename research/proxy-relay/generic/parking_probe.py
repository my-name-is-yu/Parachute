import argparse
from contextlib import ExitStack
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import threading

from video_probe import BIN, Handler, NATIVE, chosen, command, lab, rows, wait_for, windows


HERE = Path(__file__).resolve().parent
TRANSPLANT = "6e7e488:ChromeEngine/transplant.js"


def extension(out):
    out.mkdir()
    (out / "manifest.json").write_text(json.dumps(dict(
        manifest_version=3, name="Parking probe", version="1.0", permissions=["debugger", "tabs"],
        background={"service_worker": "worker.js"},
        content_scripts=[{"matches": ["http://127.0.0.1/*"], "js": ["wake.js"]}])))
    (out / "wake.js").write_text('chrome.runtime.sendMessage("wake");\n')
    (out / "worker.js").write_text(command("git", "-C", HERE, "show", TRANSPLANT) + """
function usableWindow(window) {
  return window && !["minimized", "fullscreen"].includes(window.state);
}
function webURL(value) {
  const url = URL.parse(value);
  return !!url && ["http:", "https:"].includes(url.protocol) && !url.username && !url.password;
}
chrome.runtime.onMessage.addListener((_message, _sender, respond) => respond());
globalThis.detaches = [];
chrome.debugger.onDetach.addListener((target, reason) => detaches.push({target, reason}));
""")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--browser", type=Path, required=True)
    parser.add_argument("--manual", action="store_true", help="Install extension and approve normal Chrome manually")
    parser.add_argument("--press", action="store_true", help="Compare press cleanup methods instead of earlier stop cases")
    parser.add_argument("--adaptive", action="store_true", help="Run pixel-selected strokes after each evacuation")
    args = parser.parse_args()
    if args.adaptive and args.press:
        parser.error("--adaptive and --press are mutually exclusive")
    out = args.out.resolve()
    out.mkdir()
    extension(out / "extension")
    with ExitStack() as stack, ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.lock, server.generation = threading.Lock(), 0
        server.log = out / "page.jsonl"
        threading.Thread(target=server.serve_forever, daemon=True).start()
        stack.callback(server.shutdown)
        display_log = out / "display.log"
        stack.enter_context(lab.child(display_log, BIN, "hold-display"))
        held = lab.wait_for(display_log, lambda r: r["kind"] == "display-ready")
        display = next(s for s in held["screens"] if s["id"] == held["display"])
        dest = (display["bounds"][0]+58, display["bounds"][1]+88, 610, 500)
        base = f"http://127.0.0.1:{server.server_port}/"
        a, b = base+"?role=A", base+"?role=B"+("&adaptive" if args.adaptive else "")
        profile = out / "profile"
        flags = ["--no-first-run", "--no-default-browser-check", "--force-renderer-accessibility",
                 f"--user-data-dir={profile}"]
        if not args.manual:
            flags += [f"--load-extension={out / 'extension'}", "--remote-debugging-port=0"]
        chrome = stack.enter_context(lab.child(out / "chrome.log", args.browser, *flags, b))
        wait_for(lambda: rows(server.log), "B fixture")
        command(args.browser, *flags, "--new-window", a)
        for role, frame in (("A", (40, 95, 720, 660)), ("B", (800, 105, 610, 500))):
            title = "Parachute Takeover " + role
            wait_for(lambda: chosen(windows(), title, chrome.pid), title)
            command(NATIVE, "place", str(chrome.pid), title, *map(str, frame))
        if args.manual:
            print(f"In disposable Chrome load unpacked {out / 'extension'}, close settings, reload A to wake"
                  " the extension, enable remote debugging, then close settings.", flush=True)
        port = profile / "DevToolsActivePort"
        wait_for(lambda: port.exists(), "DevToolsActivePort", 180)
        result = stack.enter_context(lab.child(out / "probe.jsonl", "node", HERE / "parking_probe.mjs",
                                               port, b, str(chrome.pid), NATIVE, *map(str, dest),
                                               str(int(args.manual)), BIN, str(display["id"]),
                                               "adaptive" if args.adaptive else "press" if args.press else "stop"))
        print(f"Trace: {out / 'probe.jsonl'}; approve once if normal Chrome prompts.", flush=True)
        if args.adaptive:
            print(f"After \"dismiss-bar\" in trace, dismiss automation bar and touch '{out / 'operator-dismissed'}'.",
                  flush=True)
        status = result.wait(timeout=380 if args.adaptive else 180)
        if status:
            raise SystemExit(status)


if __name__ == "__main__":
    main()
