#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .work
swiftc -swift-version 6 Common.swift Fixture.swift -o .work/fixture
swiftc -swift-version 6 Common.swift Probe.swift -o .work/probe
swiftc -swift-version 6 -D LIBRARY Common.swift Probe.swift SkyLight.swift -o .work/skylight
swiftc -swift-version 6 -D LIBRARY Common.swift Probe.swift Relay.swift -o .work/relay
exec python3 run.py "$@"
