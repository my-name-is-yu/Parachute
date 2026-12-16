#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
app=".work/Parachute Relay Research.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations \
  Lab.m ../proxy-window/{Video,Workspace,WorkspaceDisplay}.m \
  -framework AppKit -framework ApplicationServices -framework ScreenCaptureKit -framework AVFoundation \
  -framework CoreMedia -framework QuartzCore -o "$app/Contents/MacOS/RelayLab"
codesign --force --sign - "$app"
clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter Discover.m \
  -framework AppKit -framework ApplicationServices -framework ScreenCaptureKit -o .work/discover
