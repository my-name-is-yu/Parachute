#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .work
swiftc -swift-version 6 -D LIBRARY Common.swift Probe.swift ChromeSkyLight.swift Takeover.swift -o .work/takeover
swiftc -swift-version 6 Common.swift Fixture.swift -o .work/fixture
swiftc -swift-version 6 Common.swift Probe.swift -o .work/probe
swiftc -swift-version 6 -D LIBRARY Common.swift Probe.swift DisplayProbe.swift -o .work/display-probe
clang++ -fobjc-arc VirtualDisplay.mm -framework AppKit -framework CoreGraphics -o .work/takeover-display
exec python3 takeover_lab.py "$@"
