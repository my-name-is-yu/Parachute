#!/usr/bin/env python3
import argparse
import json
import os
import subprocess
import tempfile
from pathlib import Path

from run import HERE, WORK, build_binary, start_reading, stop


def launch_policy(dylib):
    variants = (("adhoc", False, False), ("runtime", True, False), ("runtime-debug", True, True))
    with tempfile.TemporaryDirectory(dir=WORK, prefix="launch-policy-") as directory:
        directory = Path(directory)
        source = HERE / "OwnedTarget.c"
        for name, runtime, debug in variants:
            executable = directory / name
            subprocess.run(["xcrun", "clang", str(source), "-o", str(executable)], check=True)
            sign = ["codesign", "--force", "--sign", "-"]
            if runtime:
                sign += ["--options", "runtime"]
            if debug:
                sign += ["--entitlements", str(HERE / "OwnedDebug.entitlements")]
            subprocess.run([*sign, str(executable)], check=True, capture_output=True)
            check = subprocess.run(["codesign", "--verify", "--strict", str(executable)], capture_output=True)
            check.check_returncode()
            env = os.environ.copy()
            env.pop("DYLD_INSERT_LIBRARIES", None)
            for inserted in (False, True):
                if inserted:
                    env["DYLD_INSERT_LIBRARIES"] = str(dylib)
                result = subprocess.run([str(executable)], env=env, capture_output=True, text=True, timeout=5)
                rows = result.stdout.splitlines()
                loaded = '{"kind":"owned-dylib-loaded"}' in rows
                started = '{"kind":"owned-main"}' in rows
                print(json.dumps({"kind": "launch-policy", "variant": name, "inserted": inserted,
                                  "loaded": loaded, "main": started, "exit": result.returncode,
                                  "stderr": result.stderr.strip()}), flush=True)
                if not inserted or not runtime:
                    if result.returncode or not started or loaded != inserted:
                        raise RuntimeError(f"Owned launch control failed: {name}")


def main():
    parser = argparse.ArgumentParser(description="Probe only an idle, isolated VM and the harness's own AppKit target.")
    parser.add_argument("--local", action="store_true", help="also exercise direct AppKit dispatch and cursor state")
    parser.add_argument("--launch-policy", action="store_true", help="compare launch policy on signed, owned fixtures only")
    args = parser.parse_args()
    WORK.mkdir(exist_ok=True)
    target = WORK / "boundaries"
    build_binary(HERE / "Boundaries.mm", target, ["AppKit", "IOKit"])
    dylib = WORK / "owned-load.dylib"
    subprocess.run(["xcrun", "clang", "-O2", "-dynamiclib", str(HERE / "OwnedLoad.c"), "-o", str(dylib)], check=True)
    if args.launch_policy:
        launch_policy(dylib)
        return
    env = dict(os.environ, DYLD_INSERT_LIBRARIES=str(dylib))
    subprocess.run([str(target), "inventory"], env=env, check=True, timeout=7)
    if args.local:
        build_binary(HERE.parent / "concurrent-window-control" / "VirtualDisplay.mm", WORK / "display", ["AppKit"])
        display = subprocess.Popen([str(WORK / "display"), "--persistent"], text=True, stdout=subprocess.PIPE)
        try:
            info = start_reading(display).get(timeout=6)
            if not info or info.get("kind") != "virtual":
                raise RuntimeError("Virtual display was not created")
            subprocess.run([str(target), "local", str(info["did"])], env=env, check=True, timeout=8)
        finally:
            stop(display)


if __name__ == "__main__":
    main()
