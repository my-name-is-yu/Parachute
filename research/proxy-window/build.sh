#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .work
for unit in Proxy Client Events; do
  clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter "$unit.m" \
    -framework AppKit -framework ApplicationServices -o ".work/$(tr '[:upper:]' '[:lower:]' <<<"$unit")"
done
