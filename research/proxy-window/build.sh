#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .work
clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter Proxy.m Video.m Workspace.m WorkspaceDisplay.m \
  -framework AppKit -framework ApplicationServices -framework ScreenCaptureKit \
  -framework AVFoundation -framework CoreMedia -framework QuartzCore -mmacosx-version-min=14.0 -o .work/proxy
for unit in Client Events; do
  clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter "$unit.m" \
    -framework AppKit -framework ApplicationServices -o ".work/$(tr '[:upper:]' '[:lower:]' <<<"$unit")"
done
app=".work/Parachute Proxy Lab.app"
mkdir -p "$app/Contents/MacOS"
cp Workspace-Info.plist "$app/Contents/Info.plist"
cp .work/proxy "$app/Contents/MacOS/ParachuteProxy"
codesign --force --sign - "$app"
printf 'Built %s\n' "$app"
