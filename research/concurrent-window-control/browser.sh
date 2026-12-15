#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .work
swiftc -swift-version 6 Common.swift Fixture.swift -o .work/fixture
swiftc -swift-version 6 -D LIBRARY Common.swift Probe.swift BrowserProbe.swift -o .work/browser-probe
exec python3 browser_lab.py "$@"
