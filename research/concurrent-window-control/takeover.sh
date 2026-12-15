#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .work
swiftc -swift-version 6 -D LIBRARY Common.swift Probe.swift ChromeSkyLight.swift Takeover.swift -o .work/takeover
clang++ -fobjc-arc VirtualDisplay.mm -framework AppKit -framework CoreGraphics -o .work/takeover-display
exec python3 takeover_lab.py "$@"
