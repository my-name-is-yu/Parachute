import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import shutil
import subprocess
import time

from runpy import run_path

relay = run_path(str(Path(__file__).resolve().parents[1] / "run.py"))
lab, relay_bin = relay["lab"], relay["BIN"]
extension = Path(__file__).resolve().parent / "cdp"


class Handler(lab.Handler):
    def do_GET(self):
        if self.path != "/relay-cdp":
            return super().do_GET()
        self.send_response(200)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(b"go" if self.server.events.with_name("trigger").exists() else b"wait")


def trial(out, manual):
    out.mkdir()
    profile = out.resolve() / "profile"
    flags = ["--no-first-run", "--no-default-browser-check", f"--user-data-dir={profile}",
             "--force-renderer-accessibility"]
    trigger = out / "trigger"
    lab.Handler = Handler
    lab.HTML = lab.HTML.replace(b'<meta charset="utf-8">', b'<meta charset="utf-8"><meta name="parachute-cdp-fixture">', 1)
    lab.HTML = lab.HTML.replace(b"</script>", b"""
if (role === "B") {
    const form = document.createElement("form");
    form.style = "position: fixed; top: 20%; left: 18%; padding: 24px; background: #f0d000; z-index: 100";
    form.innerHTML = '<input id="cdp-edit" autocomplete="off" aria-label="Item number"><button id="cdp-submit">Save</button><output id="cdp-result">Pending</output>';
    form.onsubmit = event => {
        event.preventDefault();
        const value = form.querySelector("input").value;
        form.querySelector("output").textContent = value;
        form.style.background = "#0080ff";
        fetch("/trial/event", {method: "POST", body: JSON.stringify({role, kind: "cdp-dom", value})});
    };
    document.body.append(form);
}
</script>""", 1)

    def rows():
        return lab.rows(out / "page.jsonl")

    def event(kind):
        return next((row for row in rows() if row["kind"] == kind), None)

    def invoke(name, *args):
        if lab.invoke(out / f"{name}.log", *map(str, args), timeout=8):
            raise RuntimeError(f"{name} failed")

    try:
        with lab.pages(out) as url, lab.child(out / "chrome.log", lab.CHROME, *flags,
                *(["chrome://extensions"] if manual else [f"--load-extension={extension}", f"{url}?role=B"])) as chrome:
            if manual:
                print(f"Load unpacked {extension} at chrome://extensions in this disposable Chrome, then open {url}?role=B.",
                      flush=True)
            deadline = time.monotonic() + (180 if manual else 12)
            while not event("cdp-installed"):
                if time.monotonic() > deadline:
                    raise RuntimeError("the extension did not reach the fixture")
                time.sleep(.1)
            subprocess.run([lab.CHROME, *flags, "--new-window", f"{url}?role=A"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=6, check=True)
            lab.wait_for(out / "page.jsonl", lambda row: row["kind"] == "ready" and row["role"] == "A")
            invoke("layout", lab.BIN, "layout", chrome.pid, "cover")
            invoke("covered", lab.BIN, "place-behind", chrome.pid, "occluded")
            if not any(row.get("occluded") for row in lab.rows(out / "covered.log")):
                raise RuntimeError("B was not fully covered")
            invoke("ime-before", lab.BIN, "ime-state")
            previous = lab.rows(out / "ime-before.log")[-1]
            with ExitStack() as stack:
                stack.callback(invoke, "ime-restore", lab.BIN, "ime-restore", previous["current"],
                               *("enabled" if previous[k] else "disabled" for k in ("parentEnabled", "paletteEnabled")))
                invoke("ime-select", lab.BIN, "ime-select", chrome.pid)
                invoke("compose", lab.BIN, "ime-key", chrome.pid, "compose")
                try:
                    marked = lab.wait_for(out / "page.jsonl", lambda row: row.get("inputType") == "insertCompositionText"
                                          and row["role"] == "A" and row["human"] == "か")
                except RuntimeError:
                    marked = None
                stack.enter_context(lab.child(out / "watch.log", relay_bin, "watch", str(chrome.pid), str(chrome.pid),
                                              "Parachute Takeover A"))
                baseline = lab.wait_for(out / "watch.log", lambda row: row["kind"] == "watch" and row["aFocused"])
                trigger.touch()
                lab.wait_for(out / "page.jsonl", lambda row: row["kind"] in ("cdp-result", "cdp-error"))
                time.sleep(.6)
                samples = [row for row in lab.rows(out / "watch.log") if row["kind"] == "watch"]
                if marked:
                    invoke("confirm", lab.BIN, "ime-key", chrome.pid, "confirm")
                    time.sleep(.2)
                commits = [row for row in rows() if row["role"] == "A" and row["kind"] == "compositionend"
                           and marked and row["received"] >= marked["received"]]
                final = event("cdp-result") or event("cdp-error")
                confirm = lab.rows(out / "confirm.log")
                result = dict(command=final, independentDOM=(event("cdp-dom") or {}).get("value"),
                              uniqueFrames=len({row["hash"] for row in rows() if row["kind"] == "cdp-frame"}),
                              sampledChanges={k: any(row[k] != baseline[k] for row in samples) for k in
                                              ("front", "focusedWindow", "aFocused", "x", "y", "z")},
                              imePrepared=bool(marked), imePreserved=bool(len(commits) == 1 and confirm and
                                  commits[0]["received"] >= confirm[-1]["t"] and commits[0]["compositionData"] == "か"))
                print(json.dumps(result), flush=True)
                (out / "result.json").write_text(json.dumps(result) + "\n")
    finally:
        if profile.is_dir():
            shutil.rmtree(profile)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--manual-extension", action="store_true")
    args = parser.parse_args()
    trial(args.out, args.manual_extension)
