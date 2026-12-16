#!/bin/sh
set -eu
sw_vers
csrutil status
for app in /System/Applications/TextEdit.app /System/Library/CoreServices/Finder.app; do
    printf '\n%s\n' "$app"
    codesign -dv --verbose=4 "$app" 2>&1 | awk '/Identifier=|flags=|Platform identifier=|TeamIdentifier=/'
    codesign -d --entitlements - "$app" 2>&1
done
