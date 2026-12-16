#!/usr/bin/env python3
import argparse
import json
import os
import subprocess

from run import HERE, WORK, build_binary, start_reading, stop


def main():
    parser = argparse.ArgumentParser(description="Probe only an idle, isolated VM and the harness's own AppKit target.")
    parser.add_argument("--local", action="store_true", help="also exercise direct AppKit dispatch and cursor state")
    args = parser.parse_args()
    WORK.mkdir(exist_ok=True)
    target = WORK / "boundaries"
    build_binary(HERE / "Boundaries.mm", target, ["AppKit", "IOKit"])
    dylib = WORK / "owned-load.dylib"
    subprocess.run(["xcrun", "clang", "-O2", "-dynamiclib", str(HERE / "OwnedLoad.c"), "-o", str(dylib)], check=True)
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
