import argparse
from contextlib import ExitStack
from importlib import import_module
import os
from pathlib import Path
import subprocess as sp

panel = import_module("cursor-panel")


def run(args):
    with ExitStack() as stack:
        def spawn(filename, *command, **options):
            path = args.out / filename
            with path.open("x") as log:
                proc = sp.Popen(list(map(str, command)), stdout=log, **options)
            stack.callback(panel.stop, proc)
            return proc, path

        os.kill(args.client, 0)
        for pid in (args.human, args.browser):
            os.kill(pid, 0)
        with os.fdopen(os.dup(0)) as terminal:
            if not terminal.isatty():
                raise RuntimeError("Run interactively so Ctrl-C is available")
        r, w = os.pipe()
        stack.callback(os.close, r)
        stack.callback(os.close, w)
        os.set_blocking(w, False)
        writer = () if args.stage == "observe" else (w,)
        proxy, proxy_log = spawn("proxy.jsonl", args.arbiter, "proxy", args.human,
                                 args.browser, args.window, "value", args.display, stdin=r)
        ready = panel.ready(proxy_log, proxy, "ready")
        if ready["display"] != args.display or ready["key"] or ready["active"]:
            raise RuntimeError("Proxy is not inactive and non-key on the intended display")
        arbiter, arbiter_log = spawn("arbiter.jsonl", args.arbiter, "stock-tap", args.client,
                                     args.stage, *writer, pass_fds=writer)
        panel.ready(arbiter_log, arbiter, "ready")
        print(f"READY: {args.stage}, sender PID {args.client}, 30 s, Ctrl-C to stop", flush=True)
        if arbiter.wait(timeout=34):
            raise RuntimeError(f"arbiter failed; read {arbiter_log}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description="Bounded, fixture-only stock keyboard arbitration")
    cli.add_argument("arbiter", type=Path)
    cli.add_argument("client", type=int, help="opted-in stock event sender PID")
    cli.add_argument("human", type=int, help="disposable Chrome A PID")
    cli.add_argument("browser", type=int, help="disposable Chrome B PID")
    cli.add_argument("window", type=int, help="Parachute Takeover B window ID")
    cli.add_argument("display", type=int, help="extended virtual display ID")
    cli.add_argument("out", type=Path, help="existing private empty directory")
    cli.add_argument("stage", choices=["observe", "hid", "session", "annotated"])
    args = cli.parse_args()
    if min(args.client, args.human, args.browser, args.window, args.display) <= 0:
        cli.error("PIDs and IDs must be positive")
    if len({args.client, args.human, args.browser}) != 3:
        cli.error("The opted-in sender and the two fixture processes must be distinct")
    try:
        run(args)
    except KeyboardInterrupt:
        print("Stopped; fixture and taps removed.")
