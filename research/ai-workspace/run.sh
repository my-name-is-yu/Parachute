#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .work
clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter Fixture.m -framework AppKit -framework ApplicationServices -framework Carbon -o .work/fixture
clang -fobjc-arc -Wall -Wextra -Werror Drive.m -framework AppKit -framework ApplicationServices -framework Carbon -o .work/drive
clang++ -fobjc-arc -Wall -Wextra -Werror ../concurrent-window-control/VirtualDisplay.mm -framework AppKit -framework CoreGraphics -o .work/display
exec python3 trial.py "$@"
