import argparse
import json
from pathlib import Path
from runpy import run_path
import threading

lab = run_path(str(Path(__file__).resolve().parents[1] / "run.py"))["lab"]


class Handler(lab.Handler):
    def do_GET(self):
        if self.path != "/debugger-trigger":
            return super().do_GET()
        self.send_response(200)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(b"go" if self.server.events.with_name("attach").exists() else b"wait")


def make_extension(directory, fixture):
    directory.mkdir()
    manifest = dict(manifest_version=3, name="Parachute Debugger Fixture", version="1.0",
                    permissions=["debugger"], host_permissions=["http://127.0.0.1/*"],
                    background={"service_worker": "worker.js"},
                    content_scripts=[{"matches": ["http://127.0.0.1/*"], "js": ["fixture.js"]}])
    (directory / "manifest.json").write_text(json.dumps(manifest))
    exact = json.dumps(fixture)
    (directory / "fixture.js").write_text(f"""
if (location.href === {exact}) {{
  const poll = setInterval(async () => {{
    if (await fetch("/debugger-trigger").then(response => response.text()) !== "go") return;
    clearInterval(poll);
    await chrome.runtime.sendMessage("attach-fixture");
  }}, 250);
}}
""")
    (directory / "worker.js").write_text(f"""
chrome.runtime.onMessage.addListener((message, sender) => {{
  if (message !== "attach-fixture" || sender.url !== {exact} || sender.frameId !== 0) return;
  const target = {{tabId: sender.tab.id}};
  const report = fields => fetch(new URL("/trial/event", sender.url), {{
    method: "POST", body: JSON.stringify({{role: "B", ...fields}})
  }});
  chrome.debugger.attach(target, "1.3").then(
    () => report({{kind: "extension-attached"}}),
    error => report({{kind: "extension-error", error: String(error)}})
  );
}});
chrome.debugger.onDetach.addListener((target, reason) =>
  fetch(new URL("/trial/event", {exact}), {{
    method: "POST", body: JSON.stringify({{role: "B", kind: "extension-detached", reason}})
  }})
);
""")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    out = parser.parse_args().out
    out.mkdir()
    lab.Handler = Handler
    lab.HTML = lab.HTML.replace(b"</script>", b"""
const reportViewport = () => fetch("/trial/event", {method: "POST", keepalive: true,
  body: JSON.stringify({role, kind: "viewport", height: innerHeight, visualHeight: visualViewport.height,
    focused: document.hasFocus()})});
for (const event of ["resize", "focus", "blur", "pageshow"]) addEventListener(event, reportViewport);
reportViewport();
</script>""", 1)
    with lab.pages(out) as url:
        make_extension(out / "extension", f"{url}?role=B")
        print(f"A: {url}?role=A\nB: {url}?role=B", flush=True)
        try:
            threading.Event().wait()
        except KeyboardInterrupt:
            pass
