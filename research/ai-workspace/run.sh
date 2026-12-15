#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .work
clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter Fixture.m -framework AppKit -framework ApplicationServices -framework Carbon -o .work/fixture
clang -fobjc-arc -Wall -Wextra -Werror Drive.m -framework AppKit -framework ApplicationServices -framework Carbon -o .work/drive
clang -fobjc-arc -Wall -Wextra -Werror Windows.m -framework AppKit -framework ApplicationServices -framework Carbon -o .work/windows
clang -fobjc-arc -Wall -Wextra -Werror InputSource.m -framework Foundation -framework Carbon -o .work/input-source
clang++ -fobjc-arc -Wall -Wextra -Werror ../concurrent-window-control/VirtualDisplay.mm -framework AppKit -framework CoreGraphics -o .work/display
if [[ ${1-} == apps ]]; then
    shift
    exec python3 apps.py "$@"
fi
if [[ ${1-} == followup ]]; then
    shift
    exec python3 followup.py "$@"
fi
if [[ ${1-} == fronting ]]; then
    shift
    exec python3 fronting.py "$@"
fi
exec python3 trial.py "$@"
