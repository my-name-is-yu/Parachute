import argparse
import json
from pathlib import Path
import sys
from time import sleep

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / "concurrent-window-control"))

from takeover_lab import BIN, child, invoke, rows, trial, wait_for

PROXY = ROOT / ".work" / "proxy"
CLIENT = ROOT / ".work" / "client"


def smoke(out, pid, occluded, proxy_options=()):
    identity = rows(out / "identify.jsonl")[-1]
    if occluded:
        if invoke(out / "placement.jsonl", BIN, "place-behind", pid, "occluded"):
            raise RuntimeError("occlusion placement failed")
        if not rows(out / "placement.jsonl")[-1]["occluded"]:
            raise RuntimeError("B is not completely occluded")
    with child(out / "proxy.jsonl", PROXY, str(identity["b"]), *proxy_options) as process:
        ready = wait_for(out / "proxy.jsonl", lambda r: r["kind"] == "ready")
        proxy = str(ready["pid"])
        if invoke(out / "find.log", CLIENT, "find", proxy, "AXButton", "Fixture increment"):
            raise RuntimeError("independent AX client cannot see dynamic button")
        with child(out / "watch.jsonl", BIN, "watch", pid):
            baseline = wait_for(out / "watch.jsonl", lambda r: r["kind"] == "watch" and r["aFocused"])
            with child(out / "human.jsonl", BIN, "human", pid) as human:
                start = wait_for(out / "human.jsonl", lambda r: r["kind"] == "human-key" and r["i"] == 3)
                status = invoke(out / "press.log", CLIENT, "hit" if occluded else "press", proxy,
                                "AXButton", "Fixture increment")
                wrote = invoke(out / "set.log", CLIENT, "set", proxy, "AXTextField", "Fixture text", "12345")
                human.wait(timeout=8)
            sleep(0.2)
        proxy_alive = process.poll() is None
    page = rows(out / "page.jsonl")
    a = sorted((r for r in page if r["role"] == "A" and r["kind"] == "input"), key=lambda r: r["seq"])
    human_keys = [r for r in rows(out / "human.jsonl") if r["kind"] == "human-key"]
    watch = [r for r in rows(out / "watch.jsonl") if r["t"] >= start["t"]]
    effects = [next((r["received"] for r in page if r["role"] == "B" and r.get(key) == value), 0)
               for key, value in [("clicks", 1), ("value", "12345")]]
    result = dict(proxyAlive=proxy_alive, click=status == 0 and effects[0] > 0, value=wrote == 0 and effects[1] > 0,
                  overlap=all(start["t"] <= t <= human_keys[-1]["t"] for t in effects),
                  aExact=[r["human"] for r in a] == ["a" * n for n in range(1, 49)],
                  noBlur=not any(r["role"] == "A" and r["kind"] == "blur" and r["received"] >= start["t"] for r in page),
                  noDrift=bool(watch) and all(r["aFocused"] and all(r[k] == baseline[k] for k in ("z", "x", "y", "front"))
                                              for r in watch))
    print(out.name, json.dumps(result), flush=True)
    (out / "result.json").write_text(json.dumps(result) + "\n")
    return all(result.values())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--occluded", action="store_true")
    parser.add_argument("--pass-through", action="store_true")
    parser.add_argument("--native-hit", action="store_true")
    args = parser.parse_args()
    options = [flag for enabled, flag in ((args.pass_through, "--pass-through"), (args.native_hit, "--native-hit")) if enabled]
    raise SystemExit(not trial(args.out, lambda out, pid: smoke(out, pid, args.occluded, options),
                               force=False, enhanced=True, cover=args.occluded))
