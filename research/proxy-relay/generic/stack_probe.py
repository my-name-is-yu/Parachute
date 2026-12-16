import argparse
from contextlib import ExitStack
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import threading
import time

from video_probe import BIN, Handler, NATIVE, chosen, command, lab, now, rows, wait_for, windows


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--browser", type=Path, required=True)
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir()
    with ExitStack() as stack, ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.lock, server.log, server.generation = threading.Lock(), out / "page.jsonl", 0
        threading.Thread(target=server.serve_forever, daemon=True).start()
        stack.callback(server.shutdown)
        stack.enter_context(lab.child(out / "display.jsonl", BIN, "hold-display"))
        held = lab.wait_for(out / "display.jsonl", lambda r: r["kind"] == "display-ready")
        display = next(s for s in held["screens"] if s["id"] == held["display"])
        x, y, _, _ = display["bounds"]
        width, height = 500, 375
        def placement(rank, spacing):
            return (x+32+rank*spacing, y+35, width, height)
        base = f"http://127.0.0.1:{server.server_port}/"
        profile = out / "profile"
        flags = ["--no-first-run", "--no-default-browser-check", f"--user-data-dir={profile}"]
        titles = [f"Parachute Takeover {role}" for role in ("B0", "B1", "B2", "A")]
        urls = [base+f"?role=B{i}&stack={i}" for i in range(3)] + [base+"?role=A&marked"]
        chrome = stack.enter_context(lab.child(out / "chrome.log", args.browser, *flags, urls[0]))
        for index, url in enumerate(urls):
            if index:
                command(args.browser, *flags, "--new-window", url)
            wait_for(lambda: chosen(windows(), titles[index], chrome.pid), titles[index])
            frame = placement(index, 365) if index < 3 else (45, 90, 720, 650)
            command(NATIVE, "place", str(chrome.pid), titles[index], *map(str, frame))
        ids = [chosen(windows(), title, chrome.pid)["kCGWindowNumber"] for title in titles]
        time.sleep(.5)
        initial = windows()
        order = [w["kCGWindowNumber"] for w in initial["rows"] if w["kCGWindowNumber"] in ids[:3]][::-1]
        assert len(order) == 3
        hosts = []
        for i, wid in enumerate(ids[:3]):
            path = out / f"proxy-{i}.jsonl"
            stack.enter_context(lab.child(path, BIN, "generic", str(wid),
                                          f"--reuse-display={display['id']}", "--video-freshness"))
            hosts.append(lab.wait_for(path, lambda r: r["kind"] == "lab-ready"))
        for case, spacing in (("stack0", 0), ("stagger1", 1), ("partial", 365)):
            for rep in range(1, 4):
                for rank, wid in enumerate(order):
                    command(NATIVE, "place", str(chrome.pid), titles[ids.index(wid)],
                            *map(str, placement(rank, spacing)))
                time.sleep(.6)
                state = windows()
                actual = [w for w in state["rows"] if w["kCGWindowNumber"] in ids]
                assert [w["kCGWindowNumber"] for w in actual if w["kCGWindowNumber"] != ids[3]][::-1] == order
                for rank, wid in enumerate(order):
                    frame = next(w["kCGWindowBounds"] for w in actual if w["kCGWindowNumber"] == wid)
                    assert tuple(frame[k] for k in ("X","Y","Width","Height")) == placement(rank, spacing), frame
                label = f"{case}-{rep}"
                start = now()
                with ExitStack() as sampling:
                    samplers = [sampling.enter_context(lab.child(out / f"{label}-{i}.log", NATIVE,
                                "window-samples", str(host["wid"]), "3", out / f"{label}-{i}"))
                                for i, host in enumerate(hosts)]
                    for proc in samplers:
                        assert proc.wait(timeout=15) == 0
                end = now()
                counts = []
                for i in range(3):
                    captured = rows(out / f"{label}-{i}.log")
                    colors = [r["colors"][i] for r in captured if "colors" in r]
                    arrivals = sum(start <= r["t"] <= end and r["kind"] == "video-frame" and r.get("queued")
                                   for r in rows(out / f"proxy-{i}.jsonl"))
                    counts.append(dict(wid=ids[i], arrivals=arrivals, samples=len(colors),
                                       distinct=len(set(colors)), values=colors))
                print(json.dumps(dict(case=case, rep=rep, windows=counts, order=order,
                                      front=state["front"], scale=display["pixels"][0]/display["bounds"][2])),
                      flush=True)


if __name__ == "__main__":
    main()
