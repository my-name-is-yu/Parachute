#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .work
swiftc -swift-version 6 Common.swift Fixture.swift -o .work/fixture
swiftc -swift-version 6 Common.swift Probe.swift -o .work/probe
swiftc -swift-version 6 -D LIBRARY Common.swift Probe.swift DisplayProbe.swift -o .work/display-probe
clang++ -fobjc-arc -framework AppKit -framework CoreGraphics VirtualDisplay.mm -o .work/virtual-display
exec python3 capture.py "$@"
