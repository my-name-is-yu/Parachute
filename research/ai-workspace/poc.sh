#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ${1-} == start ]]; then
    mkdir -p .work
    clang -fobjc-arc -Wall -Wextra -Werror Drive.m -framework AppKit -framework ApplicationServices -framework Carbon -o .work/drive
    clang -fobjc-arc -Wall -Wextra -Werror Windows.m -framework AppKit -framework ApplicationServices -framework Carbon -o .work/windows
    clang++ -fobjc-arc -Wall -Wextra -Werror ../concurrent-window-control/VirtualDisplay.mm -framework AppKit -framework CoreGraphics -o .work/display
    clang -fobjc-arc -Wall -Wextra -Werror Poc.m -framework AppKit -framework ScreenCaptureKit -framework ImageIO -framework UniformTypeIdentifiers -o .work/poc-native
    clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter Fixture.m -framework AppKit -framework ApplicationServices -framework Carbon -o .work/fixture
fi
exec python3 poc.py "$@"
