import argparse
import collections
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import time

HERE = Path(__file__).resolve().parent
PROBE = HERE / ".work" / "probe"
SYMBOLS = (
    "CoreDragStartDraggingAsync", "SampleMouseAndKeyboard", "GetDragTarget",
    "NSCoreDragCGEventBlockingProc", "SLEventSourceButtonState", "SLSCurrentInputPointerPosition",
    "SLSGetCurrentMouseButtonState", "SLSCurrentInputEventButtonState", "CGSGetCurrentMouseButtonState",
    "SLSGetCurrentCursorLocation", "CGSGetCurrentCursorLocation", "CGEventSourceButtonState",
    "GetCurrentButtonState", "GetCurrentEventButtonState", "HIGetMousePosition",
    "SLEventGetFlags", "SLEventGetType", "SLEventGetLocation",
)


def trace_hit(frame, _location, _):
    thread = frame.GetThread()
    stack = [f.GetFunctionName() or f.GetSymbol().GetName() or "?"
             for f in (thread.GetFrameAtIndex(i) for i in range(min(8, thread.GetNumFrames())))]
    drag_stack = any("CoreDrag" in s or s in ("DragInApplication", "SampleMouseAndKeyboard") for s in stack)
    if os.environ["PARACHUTE_DRAG_LLDB"] in ("session-start", "drop-snapshot"):
        drag_stack |= any("DraggingSession" in s or "NSDrag" in s for s in stack)
        drag_stack |= stack[0] in FRONT_SYMBOLS
    if drag_stack:
        trace_hits[stack[0]] += 1
        if trace_hits[stack[0]] <= 16:
            regs = " ".join(f"{r}={frame.FindRegister(r).GetValue()}" for r in ("pc", "lr", "x0", "x1"))
            stamp = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
            print(f"drag-trace ns={stamp} {regs} {' <- '.join(stack)}", flush=True)
    return False


FRONT_SYMBOLS = ("_SLPSSetFrontProcessWithOptions", "SLPSSetFrontProcess", "SetFrontProcess",
                 "TransformProcessType", "SLPSPostEventRecordTo")


def override_hit(frame, location, _):
    import lldb

    error = lldb.SBError()
    data = frame.GetThread().GetProcess().ReadMemory(state_address, 18, error)
    if error.Fail():
        print(f"drag-override state read failed: {error}", flush=True)
    elif data[16]:
        if sites[location.GetBreakpoint().GetID()] == "button":
            register = frame.FindRegister("x0")
            prior = register.GetValueAsUnsigned()
            ok = register.SetValueFromCString(str(data[17]))
            print(f"drag-override button {prior} -> {data[17]} ok={ok}", flush=True)
        else:
            bits = struct.unpack_from("<QQ", data)
            ok = all(frame.FindRegister(f"d{i}").SetValueFromCString(hex(bits[i])) for i in range(2))
            print(f"drag-override location {struct.unpack_from('<dd', data)} ok={ok}", flush=True)
    return False


def __lldb_init_module(debugger, _):
    global state_address, sites, trace_hits
    target = debugger.GetSelectedTarget()
    method = os.environ["PARACHUTE_DRAG_LLDB"]
    expected = Path(os.environ["PARACHUTE_DROP_SNAPSHOT"]).resolve() if method == "drop-snapshot" else PROBE
    if Path(str(target.GetExecutable())).resolve() != expected:
        raise RuntimeError("Unexpected debugger target")
    if method in ("observe", "session-start", "drop-snapshot"):
        trace_hits = collections.Counter()
        names = SYMBOLS if method == "observe" else FRONT_SYMBOLS if method == "drop-snapshot" else (
            "CoreDragStartDraggingAsync", "SLSNewWindow", "SLSNewWindowWithOpaqueShape",
            "SLSOrderWindow", "SLSSetWindowTags", "SLSSetWindowLevel", "SLSSetConnectionProperty",
            "SLSSetMouseFocusWindow", "SLSSetWindowHasKeyAppearance",
            "SLSRegisterConnectionNotifyProc", "CoreDragEndDragging", "CoreDragSendDropMessage",
            *FRONT_SYMBOLS,
        )
        for name in names:
            bp = target.BreakpointCreateByName(name)
            bp.SetScriptCallbackFunction(__name__ + ".trace_hit")
            print(f"drag-bp {bp.GetNumLocations()} {name}", flush=True)
        return
    if subprocess.check_output(["sw_vers", "-buildVersion"], text=True).strip() != "25G83":
        raise RuntimeError("CoreDrag return sites are only identified on build 25G83")
    listing = subprocess.check_output(["nm", str(PROBE)], text=True)
    address = int(next(line.split()[0] for line in listing.splitlines() if line.endswith(" __ZL11logicalDrag")), 16)
    state_address = target.ResolveFileAddress(address).GetLoadAddress(target)
    context = target.FindFunctions("SampleMouseAndKeyboard").GetContextAtIndex(0)
    symbol = context.GetSymbol()
    if not symbol.IsValid() or context.GetModule().GetFileSpec().GetFilename() != "HIServices":
        raise RuntimeError("HIServices sampler not found")
    address = symbol.GetStartAddress().GetLoadAddress(target)
    sites = {}
    for name, offset in (("button", 0x6f4), ("location", 0x30)):
        if method not in (name, "both"):
            continue
        bp = target.BreakpointCreateByAddress(address + offset)
        if bp.GetNumLocations() != 1:
            raise RuntimeError(f"Could not arm CoreDrag {name} return site")
        bp.SetScriptCallbackFunction(__name__ + ".override_hit")
        sites[bp.GetID()] = name
        print(f"drag-override armed {name} {address + offset:#x}", flush=True)


def main():
    parser = argparse.ArgumentParser(description="Run CoreDrag LLDB experiments on the owned probe only.")
    parser.add_argument("--method", choices=("observe", "both", "button", "location", "session-start"), required=True)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--runs", type=int, default=1)
    parser.add_argument("--chromium-snapshot", type=int)
    parser.add_argument("--modes", nargs="+", required=True)
    args = parser.parse_args()
    output = args.output.resolve()
    if output.exists() or not output.parent.is_dir() or not all(m.startswith("compare-proxy-file-") for m in args.modes):
        parser.error("Use a fresh JSONL path and disposable compare-proxy-file modes")
    if args.method != "observe" and not any("-input-" in mode for mode in args.modes):
        parser.error("An override requires an input mode")
    observation = args.method in ("observe", "session-start")
    if args.chromium_snapshot is not None and args.method != "session-start":
        parser.error("Snapshot attachment is only for passive activation tracing")
    snapshot = (Path.home() / "repos/ext" / f"chromium-{args.chromium_snapshot}" /
                "chrome-mac/Chromium.app/Contents/MacOS/Chromium") if args.chromium_snapshot is not None else None
    if snapshot and not snapshot.is_file():
        parser.error("Disposable Chromium snapshot executable is missing")
    runner_env = dict(os.environ, PARACHUTE_DRAG_TRACE=args.method if observation else "override")
    command = [sys.executable, "-B", str(HERE / "run.py"), "--runs", str(args.runs), "--modes",
               *args.modes, "--output", str(output)]
    if snapshot:
        runner_env["PARACHUTE_DROP_TRACE"] = "1"
        command += ["--chromium-snapshot", str(args.chromium_snapshot), "--trace-chromium-drag"]
    observed = set()
    failure = False
    expected = args.runs * sum(args.method == "observe" or "-input-" in mode for mode in args.modes)
    with output.with_suffix(".runner.log").open("x") as log, subprocess.Popen(
            command, env=runner_env, stdout=log, stderr=subprocess.STDOUT) as runner:
        try:
            while runner.poll() is None and len(observed) < expected:
                time.sleep(.05)
                if not output.exists():
                    continue
                for line in output.read_text().splitlines():
                    try:
                        row = json.loads(line)
                    except ValueError:
                        continue
                    if row.get("kind") != "proxy-file-trace-ready":
                        continue
                    pid = row["destinationPID"] if snapshot else row["pid"]
                    if pid in observed:
                        continue
                    observed.add(pid)
                    comm = subprocess.check_output(["ps", "-p", str(pid), "-o", "comm="], text=True)
                    if comm.strip() != str(snapshot or PROBE):
                        raise RuntimeError(f"Refusing to attach to PID {pid}: wrong disposable executable")
                    detail = f"{output.stem}-{row['mode']}-{row['trial']}.lldb.log"
                    attach = ["sudo", "-n", "env", "TERM=dumb",
                              f"PARACHUTE_DRAG_LLDB={'drop-snapshot' if snapshot else args.method}",
                              f"PARACHUTE_DROP_SNAPSHOT={snapshot or ''}",
                              "xcrun", "lldb", "-b", "-p", str(pid), "-o",
                              f'command script import "{__file__}"']
                    if snapshot:
                        attach += ["-o", "script lldb.debugger.SetAsync(True)", "-o", "process continue",
                                   "-o", "script import time; time.sleep(9); "
                                   "p = lldb.debugger.GetSelectedTarget().GetProcess(); "
                                   "p.Stop() if p.GetState() == lldb.eStateRunning else None; p.Detach()"]
                    else:
                        attach += ["-o", "process continue"]
                    with output.with_name(detail).open("x") as debugger_log:
                        result = subprocess.run(attach, stdout=debugger_log, stderr=subprocess.STDOUT, timeout=16)
                    trace = output.with_name(detail).read_text()
                    marker = "drag-bp 1 " if snapshot else "drag-trace " if observation else " ok=True"
                    failure |= result.returncode != 0 or marker not in trace or "ok=False" in trace
                    print(f"{row['mode']} #{row['trial']}: LLDB exit={result.returncode}", flush=True)
        except (KeyboardInterrupt, OSError, RuntimeError, subprocess.SubprocessError):
            runner.send_signal(2)
            raise
        status = runner.wait()
    print(f"Drag trial runner exit={status}; LLDB trace PIDs {len(observed)}/{expected}", flush=True)
    return int(status != 0 or failure or len(observed) != expected)


if __name__ == "__main__":
    sys.exit(main())
