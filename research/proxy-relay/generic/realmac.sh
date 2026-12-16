#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
root=$(cd .. && pwd -P)

usage() {
    echo "Usage: $0 {baseline|generic|normal-chrome|typing|cdp-ws|stock-adaptive}"
}

profile=${1:-}
case "$profile" in
    -h|--help) usage; exit 0 ;;
    baseline|generic|normal-chrome|typing|cdp-ws|stock-adaptive) [[ $# == 1 ]] || { usage >&2; exit 2; } ;;
    *) usage >&2; exit 2 ;;
esac

mkdir -p "$root/.work/realmac"
logs=$(mktemp -d "$root/.work/realmac/$(date -u +%Y%m%dT%H%M%SZ)-$profile.XXXXXX")
echo "Evidence: $logs"
printf 'Profile: %s\nClient/version:\nmacOS/Chrome version:\nSetup (separate from workload):\nA marked IME/focus/cursor/order/bounds:\nB independent state -> source -> external proxy -> stable:\nFirst missing stage:\nPASS / FAIL / NOT TESTED:\n' "$profile" > "$logs/notes.txt"
echo "Use synthetic data only. Review this directory before sharing; no automatic Git operations."

if [[ $profile == stock-adaptive ]]; then
    make
    clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations \
        VideoProbe.m -framework AppKit -framework ScreenCaptureKit -framework CoreMedia \
        -framework CoreVideo -framework IOSurface -framework ApplicationServices -o "$root/.work/video-probe"
    echo "Follow STOCK-SKYDIVE-CHECKS.md; use the unmodified client, not the VM stand-in."
    python3 adaptive_probe.py "$logs/trials" --stock | tee "$logs/operator.log"
    exit
fi

jobs_to_stop=()
stock=
client=Panel
cleanup() {
    if [[ -n $stock ]]; then
        (cd "$stock" && ./stop "$client") >> "$logs/setup.log" 2>&1 || true
        for trace in "$stock"/.work/Pine*.jsonl; do
            [[ ! -f $trace ]] || cp "$trace" "$logs/"
        done
    fi
    for pid in ${jobs_to_stop[@]+"${jobs_to_stop[@]}"}; do
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    done
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

await() {
    local pid=$1 tries
    shift
    for ((tries=0; tries<60; tries++)); do
        if "$@"; then return; fi
        kill -0 "$pid" 2>/dev/null || break
        sleep 1
    done
    echo "Setup did not become ready. See $logs." >&2
    return 1
}

if [[ $profile == baseline ]]; then
    echo "Pinned 8fae161: ask the stock client to click Orchid 0 then Orchid 1. Check count 0→1→2, panel key state, and A's marked text and cursor."
    read -r -p "Pinned client (Panel for Skydive, Codex for Codex) [Panel]: " choice
    case "${choice:-Panel}" in
        Panel) client_args=(Panel) ;;
        Codex) client=Codex; client_args=(Codex panel) ;;
        *) exit 2 ;;
    esac
    runtime=$(mktemp -d "$root/.work/realmac-baseline.XXXXXX")
    mkdir -p "$runtime/research/stock-client"
    stock=$runtime/research/stock-client
    cp "$root/baseline/Display.mm" "$runtime/"
    cp "$root/baseline/research/stock-client/"* "$stock/"
    cd "$stock"
    ./screen > "$logs/display.log" 2>&1 &
    jobs_to_stop=("$!")
    await "$!" grep -q 'Pine Lab ready' "$logs/display.log"
    ./chrome > "$logs/chrome-launch.log" 2>&1 &
    jobs_to_stop=("$!" "${jobs_to_stop[@]}")
    chrome_pid=$!
    read -r -p "Confirm the disposable Chrome fixture is open; then press Return: "
    kill -0 "$chrome_pid"
    ./relay > "$logs/relay.log" 2>&1 &
    jobs_to_stop=("$!" "${jobs_to_stop[@]}")
    await "$!" test -f .work/count
    ./run "${client_args[@]}" trace virtual relay >> "$logs/setup.log" 2>&1
    read -r -p "After observing the baseline and saving evidence, press Return to close: "
    cp .work/count "$logs/final-count.txt"
    exit 0
fi

case "$profile" in
    generic) echo "Watch moving controls on the live proxy; check independent B state and A isolation." ;;
    normal-chrome) echo "Watch Chrome expose B's AX WebArea at runtime; check a B click and unchanged A/B geometry." ;;
    typing) echo "Compare coordinate typing and AX text entry; activation, early IME commit, or unchanged B text fails." ;;
    cdp-ws) echo "Observe setup separately, then test fully covered B: updated pixels, AI-window Cmd-click, typing and once-only submit. Check A isolation and pointer restoration." ;;
esac

if ! make all > "$logs/build.log" 2>&1; then
    echo "Build failed. See $logs/build.log." >&2
    exit 1
fi
app="$root/.work/Parachute Live Relay.app"
bin="$app/Contents/MacOS/RelayLab"
flags=()

if [[ $profile != generic ]]; then
    read -r -p "Existing held Parachute display ID (Return to create one): " display
    if [[ -z $display ]]; then
        "$bin" hold-display > "$logs/display.log" 2>&1 &
        jobs_to_stop=("$!")
        await "$!" grep -q '"display-ready"' "$logs/display.log"
        display=$(sed -nE 's/.*"display":([0-9]+).*/\1/p' "$logs/display.log" | head -1)
    fi
    [[ $display =~ ^[1-9][0-9]*$ ]] || { echo "Invalid display ID." >&2; exit 2; }
    flags+=("--reuse-display=$display")
    echo "Workspace display: $display. Keep it extended and leave human windows off it."
fi

case "$profile" in
    normal-chrome) flags+=(--chrome-ax-enhanced) ;;
    typing) flags+=(--chrome-ax-enhanced --ax-text-proxy --key-diagnostics) ;;
    cdp-ws)
        echo "In disposable normal Chrome enable remote debugging at chrome://inspect/#remote-debugging and close the settings tab."
        read -r -p "Absolute path to that user-data directory's DevToolsActivePort: " port_file
        [[ $port_file == /* && -r $port_file ]] || { echo "Port file is not readable at that absolute path." >&2; exit 2; }
        read -r -p "Exact selected HTTP(S) URL in B: " url
        [[ $url == http://* || $url == https://* ]] || { echo "An HTTP(S) fixture is required." >&2; exit 2; }
        flags+=(--chrome-cdp-ws "--cdp-port-file=$port_file" "--cdp-target-url=$url"
            "--cdp-tab-display=$display" --agent-cursor-warp --video-freshness --intent-trace)
        echo "Explicitly approve when idle, then manually dismiss the bar. Only then start the workload."
        ;;
esac

read -r -p "Arrange disposable B and A; then press Return to list eligible windows: "
if ! windows=$("$bin" windows 2> "$logs/windows-error.log"); then
    echo "Window listing failed. Grant Screen Recording to the terminal, then retry." >&2
    exit 1
fi
printf '%s\n' "$windows"
read -r -p "Window ID of B (never A): " wid
[[ $wid =~ ^[1-9][0-9]*$ ]] || { echo "Invalid window ID." >&2; exit 2; }
if ! printf '%s\n' "$windows" | grep -E '"wid":[[:space:]]*'"$wid"'[[:space:]]*[,}]' > "$logs/window-b.jsonl"; then
    echo "B is not in the window listing." >&2
    exit 2
fi

echo "Launching Parachute Live Relay. Quit that helper normally before removing the display."
echo "If permissions-required appears, grant the app Accessibility and Screen Recording and rerun."
echo "Watch readiness and action logs in $logs/relay.log."
open -g -n -W --stdout "$logs/relay.log" --stderr "$logs/relay.log" "$app" --args generic "$wid" ${flags[@]+"${flags[@]}"}
if ! grep -q '"lab-ready"' "$logs/relay.log"; then
    echo "Helper exited before readiness. See $logs/relay.log." >&2
    exit 1
fi
