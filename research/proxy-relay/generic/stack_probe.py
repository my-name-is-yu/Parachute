import argparse
from contextlib import ExitStack
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import threading
import time

from video_probe import BIN, Handler, NATIVE, chosen, command, lab, now, rows, wait_for, windows


def pixels(host, path):
    command("/usr/sbin/screencapture", "-x", "-o", "-l", str(host["wid"]), path)
    color, point = map(json.loads, command(NATIVE, "stack-pixels", path).splitlines())
    return color, point


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--browser", type=Path, required=True)
    parser.add_argument("--relay", action="store_true", help="Use one manually approved normal Chrome connection")
    parser.add_argument("--human", choices=("typing", "ime"), help="Simulated physical-display A workload")
    args = parser.parse_args()
    if args.human and not args.relay:
        parser.error("--human requires --relay")
    out = args.out.resolve()
    out.mkdir()
    with ExitStack() as stack, ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.lock, server.log, server.generation = threading.Lock(), out / "page.jsonl", 0
        threading.Thread(target=server.serve_forever, daemon=True).start()
        stack.callback(server.shutdown)
        stack.enter_context(lab.child(out / "display.jsonl", BIN, "hold-large-display"))
        held = lab.wait_for(out / "display.jsonl", lambda r: r["kind"] == "display-ready")
        display = next(s for s in held["screens"] if s["id"] == held["display"])
        x, y, _, _ = display["bounds"]
        width, height = 500, 375
        assert display["bounds"][2] >= 1572 and display["bounds"][3] >= 410, display
        def placement(rank, spacing):
            return (x+32+rank*spacing, y+35, width, height)
        base = f"http://127.0.0.1:{server.server_port}/"
        profile = out / "profile"
        flags = ["--no-first-run", "--no-default-browser-check", f"--user-data-dir={profile}"]
        titles = [f"Parachute Takeover {role}" for role in ("B0", "B1", "B2", "A")]
        urls = [base+f"?role=B{i}&stack={i}" + ("&stack-input" if args.relay else "")
                for i in range(3)] + [base+"?role=A&marked"]
        chrome = stack.enter_context(lab.child(out / "chrome.log", args.browser, *flags, urls[0]))
        for index, url in enumerate(urls):
            if index:
                command(args.browser, *flags, "--new-window", url)
            wait_for(lambda: chosen(windows(), titles[index], chrome.pid), titles[index])
            frame = placement(index, 520) if index < 3 else (45, 90, 720, 650)
            command(NATIVE, "place", str(chrome.pid), titles[index], *map(str, frame))
        ids = [chosen(windows(), title, chrome.pid)["kCGWindowNumber"] for title in titles]
        if args.relay:
            port = profile / "DevToolsActivePort"
            print(f"Enable remote debugging in A at chrome://inspect/#remote-debugging; close settings, then touch '{out / 'enabled'}'.", flush=True)
            wait_for(lambda: port.exists() and (out / "enabled").exists(), "Chrome debug setting", 240)
            socket_log = out / "socket.jsonl"
            with socket_log.open("w") as output:
                peer = stack.enter_context(subprocess.Popen(
                    ["node", Path(__file__).with_name("stack_socket.mjs"), port, *urls[:3]],
                    stdin=subprocess.PIPE, stdout=output, stderr=output, text=True))
            stack.callback(peer.terminate)
            ime_setup = " Select Japanese Romaji (Hiragana) for A before continuing." if args.human == "ime" else ""
            print(f"Approve once while A is idle; dismiss Chrome's bars.{ime_setup} Then touch '{out / 'approved'}'.",
                  flush=True)
            wait_for(lambda: any(r["kind"] == "ready" for r in rows(socket_log)), "approved socket", 240)
            wait_for(lambda: (out / "approved").exists(), "bar dismissal", 240)
        if args.human == "typing":
            source = json.loads(command(lab.BIN, "ime-state"))
            restore = ["enabled" if source[key] else "disabled" for key in ("parentEnabled", "paletteEnabled")]
            stack.callback(command, lab.BIN, "ime-restore", source["current"], *restore)
            command(lab.BIN, "ime-restore", "com.apple.keylayout.ABC", *restore)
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
        for case, spacing in (("stack0", 0), ("stagger1", 1), ("separate", 520)):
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
                    for screen in held["screens"]:
                        if screen["id"] == display["id"]:
                            continue
                        left, top, sw, sh = screen["bounds"]
                        assert (frame["X"]+width <= left or frame["X"] >= left+sw or
                                frame["Y"]+height <= top or frame["Y"] >= top+sh)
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
                if args.relay:
                    conduct(out, label, hosts, counts, peer, server, args.human, chrome.pid)
                print(json.dumps(dict(case=case, rep=rep, windows=counts, order=order,
                                      front=state["front"], scale=display["pixels"][0]/display["bounds"][2])),
                      flush=True)


def conduct(out, label, hosts, counts, peer, server, human, pid):
    old = []
    for i, host in enumerate(hosts):
        _, point = pixels(host, out / f"{label}-{i}-old.png")
        old.append(point)
    started = now()
    server.generation += 1
    generation = server.generation
    with ExitStack() as workload:
        if human:
            wait_for(lambda: any(r["role"] == "A" and r["kind"] == "draft-reset" and
                                 r["generation"] == generation for r in rows(server.log)), "A draft reset")
            frame = chosen(windows(), "Parachute Takeover A", pid)["kCGWindowBounds"]
            view = next(r for r in reversed(rows(server.log)) if r["role"] == "A" and r["kind"] == "viewport")
            top = frame["Y"] + frame["Height"] - view["height"]
            command(NATIVE, "focus", str(frame["X"]+72), str(top+27))
            watch = out / f"{label}-watch.jsonl"
            workload.enter_context(lab.child(watch, BIN, "watch", str(pid), str(hosts[0]["pid"]),
                                             "Parachute Takeover A"))
            lab.wait_for(watch, lambda r: r["kind"] == "watch" and r["aFocused"])
            started_human = now()
            workload.enter_context(lab.child(out / f"{label}-human.jsonl", NATIVE, "human-work", human,
                                             *map(str,(frame["X"],top,view["width"],view["height"]))))
            wait_for(lambda: any(r["role"] == "A" and r["kind"] == "human" and r["t"] >= started_human
                                 and r["composing"] == (human == "ime") for r in rows(server.log)), "A live input", 4)
        dispatch(out, label, hosts, counts, peer, server, old, started, generation)


def dispatch(out, label, hosts, counts, peer, server, old, started, generation):
    admitted = set()
    for attempt in range(6):
        for i, host in enumerate(hosts):
            if i in admitted or len(set(counts[i]["values"][2:])) < 2:
                continue
            _, point = pixels(host, out / f"{label}-{i}-target-{attempt}.png")
            if point["x"] < 0 or abs(point["x"]-old[i]["x"]) + abs(point["y"]-old[i]["y"]) < .008:
                continue
            frame = host["frame"]
            peer.stdin.write(json.dumps(dict(slot=i,generation=generation,
                x=point["x"]*frame[2], y=frame[3]*(1-point["y"])))+"\n")
            peer.stdin.flush()
            counts[i]["targetSeen"] = point["t"]
            admitted.add(i)
        if len(admitted) == 3:
            break
        time.sleep(.12)
    for i in admitted:
        wait_for(lambda: any(r["kind"] == "sent" and r["slot"] == i and r["generation"] == generation
                 for r in rows(out / "socket.jsonl")), f"{label} dispatch {i}")
    trail = [r for r in rows(server.log) if r["t"] >= started and r.get("generation") == generation]
    for i, count in enumerate(counts):
        page = [r for r in trail if r["role"] == f"B{i}"]
        paint = next((r["t"] for r in page if r["kind"] == "stack-target-paint"), None)
        presses = [r for r in page if r["kind"] == "stack-pointer" and r["type"] == "pointerdown"]
        count.update(admitted=i in admitted, presses=len(presses), hits=sum(r["hit"] for r in presses),
                     moves=sum(r.get("type") == "pointermove" and r["buttons"] == 1 for r in page),
                     clicks=sum(r["kind"] == "stack-click" for r in page),
                     paintToProxyMs=(count["targetSeen"]-paint)/1e6 if i in admitted and paint else None)


if __name__ == "__main__":
    main()
