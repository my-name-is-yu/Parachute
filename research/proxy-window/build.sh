#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .work
clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter Proxy.m Video.m \
  -framework AppKit -framework ApplicationServices -framework ScreenCaptureKit \
  -framework AVFoundation -framework CoreMedia -framework QuartzCore -o .work/proxy
for unit in Client Events; do
  clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter "$unit.m" \
    -framework AppKit -framework ApplicationServices -o ".work/$(tr '[:upper:]' '[:lower:]' <<<"$unit")"
done
