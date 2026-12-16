import argparse
from contextlib import ExitStack
from importlib import import_module
import os
from pathlib import Path
import subprocess as sp

panel = import_module("cursor-panel")


def run(args):
    owned = args.stage != "observe"
    with ExitStack() as stack:
        def spawn(filename, *command, fds=()):
            path = args.out / filename
            with path.open("x") as log:
                proc = sp.Popen(list(map(str, command)), stdout=log, pass_fds=fds, start_new_session=True)
            stack.callback(panel.stop, proc)
            return proc, path

        reader, writer = (), ()
        if owned:
            r, w = os.pipe()
            os.set_blocking(w, False)
            stack.callback(os.close, r)
            stack.callback(os.close, w)
            reader, writer = (r,), (w,)
        os.kill(args.client, 0)
        proxy, proxy_log = spawn("proxy.jsonl", args.fixture, "proxy", args.display, *reader, fds=reader)
        ready = panel.ready(proxy_log, proxy, "ready")
        assert ready["display"] == args.display and ready["pid"] == proxy.pid
        x, y, _, _ = ready["content"]
        mode = f"stock-filter-{args.stage}" if owned else "stock-observe"
        arbiter, arbiter_log = spawn("arbiter.jsonl", args.arbiter, mode, args.client, 0, proxy.pid,
                                     ready["wid"], x, y, 0, 0, *writer, fds=writer)
        panel.ready(arbiter_log, arbiter, "ready")
        print(f"READY: {mode}, client PID {args.client}, proxy WID {ready['wid']}, 30 s, Ctrl-C to stop",
              flush=True)
        if arbiter.wait(timeout=34):
            raise RuntimeError(f"arbiter failed; read {arbiter_log}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description="Opt-in, 30-second stock pointer probe on a fresh virtual fixture")
    cli.add_argument("arbiter", type=Path)
    cli.add_argument("fixture", type=Path)
    cli.add_argument("display", type=int)
    cli.add_argument("client", type=int)
    cli.add_argument("out", type=Path, help="existing empty output directory")
    cli.add_argument("stage", choices=["observe", "hid", "session", "annotated"])
    args = cli.parse_args()
    if args.client <= 0 or args.display <= 0:
        cli.error("client PID and display ID must be positive")
    try:
        run(args)
    except KeyboardInterrupt:
        print("Stopped; fixture and taps removed.")
