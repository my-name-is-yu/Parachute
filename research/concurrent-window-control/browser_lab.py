import pathlib
import sys
import time

from run import FIXTURE, ROOT, child, invoke, wait_for


if len(sys.argv) not in (2, 3) or (len(sys.argv) == 3 and sys.argv[2] != "--force-ax"):
    raise SystemExit("usage: bash browser.sh NEW_EVIDENCE_DIRECTORY [--force-ax]")
out = pathlib.Path(sys.argv[1]).resolve()
out.mkdir(parents=True, exist_ok=False)
profile = ROOT / ".work" / f"chromium-{time.monotonic_ns()}"
chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
flags = ["--no-first-run", "--no-default-browser-check", "--disable-background-networking",
         f"--user-data-dir={profile}", (ROOT / "browser-fixture.html").as_uri()]
if len(sys.argv) == 3:
    flags.insert(0, "--force-renderer-accessibility")
with child(out / "chrome-start.log", chrome, *flags) as browser:
    time.sleep(2)
    if browser.poll() is not None:
        raise SystemExit("disposable Chrome exited")
    with child(out / "A.jsonl", FIXTURE, "A"):
        wait_for(out / "A.jsonl", lambda row: row["kind"] == "ui" and row["key"])
        result = invoke(out / "chrome-ax.jsonl", ROOT / ".work/browser-probe", str(browser.pid))
        print((out / "chrome-ax.jsonl").read_text(), end="")
        raise SystemExit(result)
