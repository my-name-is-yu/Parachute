import argparse
from contextlib import ExitStack
import hashlib
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import threading

from video_probe import BIN, Handler, NATIVE, chosen, command, lab, wait_for, windows


HERE = Path(__file__).resolve().parent
COMMIT = "ff6790f"

class PhaseHandler(Handler):
    def do_GET(self):
        if not self.server.full_chain:
            return super().do_GET()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write((HERE / "phase3-fixture.html").read_bytes())


def extension(out):
    out.mkdir()
    for name in ("manifest.json", "options.html", "options.js", "transplant.js", "worker.js",
                 "workspace-router.js", "workspace-main.js", "workspace-bridge.js"):
        directory = ("research/ai-workspace/evidence/fixture-debugger"
                     if name.startswith("workspace-") else "ChromeEngine")
        (out / name).write_bytes(subprocess.check_output(
            ["git", "show", f"{COMMIT}:{directory}/{name}"], cwd=HERE))
    return hashlib.sha256(str(out).encode()).hexdigest()[:32].translate(
        str.maketrans("0123456789abcdef", "abcdefghijklmnop"))


def attest(chrome, profile, ext, port):
    args = command("ps", "-ww", "-p", str(chrome.pid), "-o", "command=").strip()
    assert f"--user-data-dir={profile}" in args and f"--load-extension={ext}" in args
    assert "--remote-debugging-port=0" in args and chrome.poll() is None
    rows = command("/usr/sbin/lsof", "-nP", "-a", "-p", str(chrome.pid), "-iTCP", "-sTCP:LISTEN")
    assert any("127.0.0.1:" + port + " (LISTEN)" in line for line in rows.splitlines())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--browser", type=Path, required=True)
    parser.add_argument("--full-chain", action="store_true", help="Run CDP-simulated A workloads")
    args = parser.parse_args()
    out = args.out.resolve()
    assert out.is_relative_to(HERE.parent / ".work")
    out.mkdir()
    ext, profile = out / "ChromeEngine", out / "profile"
    ext_id = extension(ext)
    with ExitStack() as stack, ThreadingHTTPServer(("127.0.0.1", 0), PhaseHandler) as server:
        server.lock, server.generation = threading.Lock(), 0
        server.full_chain = args.full_chain
        server.log = out / "page.jsonl"
        threading.Thread(target=server.serve_forever, daemon=True).start()
        stack.callback(server.shutdown)
        display_log = out / "display.jsonl"
        stack.enter_context(lab.child(display_log, BIN, "hold-display"))
        held = lab.wait_for(display_log, lambda r: r["kind"] == "display-ready")
        display = next(s for s in held["screens"] if s["id"] == held["display"])
        dest = display["bounds"][0]+58, display["bounds"][1]+88, 610, 500
        base = f"http://127.0.0.1:{server.server_port}/"
        fixture_b, fixture_a = base+"?role=B&parking", base+"?role=A&marked"
        flags = ["--no-first-run", "--no-default-browser-check", "--force-renderer-accessibility",
                 "--use-mock-keychain",
                 f"--user-data-dir={profile}", f"--load-extension={ext}", "--remote-debugging-port=0"]
        chrome = stack.enter_context(lab.child(Path("/dev/null"), args.browser, *flags, fixture_b))
        b = wait_for(lambda: chosen(windows(), "Parachute Takeover B", chrome.pid), "owned B window", 35)
        port_file = profile / "DevToolsActivePort"
        wait_for(port_file.exists, "DevToolsActivePort")
        port, endpoint = port_file.read_text().splitlines()
        assert port.isdigit() and endpoint.startswith("/devtools/browser/")
        attest(chrome, profile, ext, port)
        command(args.browser, f"--user-data-dir={profile}", "--new-window", fixture_a)
        a = wait_for(lambda: chosen(windows(), "Parachute Takeover A", chrome.pid), "owned A window")
        attest(chrome, profile, ext, port)
        prefs = wait_for(lambda: extension_entry(profile, ext_id, ext), "installed extension profile entry")
        evidence = {"pid": chrome.pid, "profile": str(profile.relative_to(HERE.parent)),
                    "b": b["kCGWindowNumber"], "a": a["kCGWindowNumber"], "extension": ext_id,
                    "extensionName": prefs["manifest"]["name"], "listenerOwned": True}
        (out / "identity.json").write_text(json.dumps(evidence)+"\n")
        print(json.dumps(evidence), flush=True)
        node = stack.enter_context(lab.child(out / "probe.jsonl", "node", HERE / "phase3_live.mjs",
                                             port_file, fixture_b, NATIVE, str(chrome.pid), ext_id,
                                             *map(str, dest), fixture_a, BIN, str(held["display"]),
                                             str(int(args.full_chain))))
        return node.wait(timeout=250)


def extension_entry(profile, ext_id, path):
    for file in ("Preferences", "Secure Preferences"):
        try:
            settings = json.loads((profile / "Default" / file).read_text())["extensions"]["settings"]
            entry = settings[ext_id]
            if Path(entry["path"]).resolve() == path:
                if "manifest" not in entry:
                    entry["manifest"] = json.loads((path / "manifest.json").read_text())
                return entry
        except (FileNotFoundError, KeyError, ValueError):
            pass


if __name__ == "__main__":
    raise SystemExit(main())
