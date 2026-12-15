#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# != 2 || $2 != --allow-synthetic-hid ]]; then
  echo "Usage: bash reproduce-2.sh OUTPUT_DIR --allow-synthetic-hid (isolated GUI only)" >&2
  exit 2
fi
out=$1
mkdir "$out"
bash build.sh
run() {
  local name=$1
  shift
  local status=0
  python3 "$@" > "$out/$name.log" 2>&1 || status=$?
  printf '%s exit=%s\n' "$name" "$status" | tee -a "$out/status.log"
}
for n in 1 2 3; do
  run "same-$n" smoke.py "$out/same-$n"
  run "hit-$n" smoke.py "$out/hit-$n" --occluded
  run "pass-$n" smoke.py "$out/pass-$n" --occluded --pass-through
  run "native-$n" smoke.py "$out/native-$n" --occluded --native-hit
  run "both-$n" smoke.py "$out/both-$n" --occluded --pass-through --native-hit
done
for variant in 'first ax click' 'first pid click' 'no-first pid click' 'first hid click' 'no-first hid click' \
               'first pid right' 'first pid hover' 'first pid drag' 'first pid scroll' 'first pid key' \
               'bridge pid click' 'pass pid hover'; do
  read -r panel route op <<< "$variant"
  name="receive-$panel-$route-$op"
  run "$name" matrix.py "$out/$name" "$panel" "$route" "$op"
done
for method in selected focus-selected focus-value insert webkit; do
  run "safari-text-$method" heldout.py "$out/safari-text-$method" safari --text-method "$method"
done
for route in pid sky; do
  for op in click double right drag hover scroll key shortcut; do
    name="origin-$route-$op"
    run "$name" matrix.py "$out/$name" origin "$route" "$op"
  done
done
run origin-hid-control matrix.py "$out/origin-hid-control" origin hid-control click
for app in chrome safari-baseline safari textedit; do
  for n in 1 2 3; do
    name="holdout-$app-$n"
    run "$name" heldout.py "$out/$name" "$app"
  done
done
