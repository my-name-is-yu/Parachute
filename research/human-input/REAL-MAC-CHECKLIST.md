# Physical Mac follow-up: human cursor and gesture continuity

## Safety and setup

- Start from the [VM reproduction](RESULTS.md#reproduce). Use a spare Mac or isolated login with disposable Chrome profiles, local fixtures and synthetic text/files only. No stock-binary modifications, TCC database edits, SIP changes, or device seizure. Record macOS build, Chrome and stock versions, connection type for each mouse/trackpad and display layout/scales. Use normal Accessibility/Input Monitoring/Screen Recording grants. Do not conflate synthetic Quartz events with physical HID input.
- Start with native physical input plus passive logging; never block stock stop controls. Assign a second observer an out-of-band stop (SSH or another device) before any experiment that changes cursor association. Keep trial deadlines. Exercise normal stop and kill-while-held on the test target before any longer trial; confirm both movement and a fresh native click/drag afterward. If the usual stop path becomes unavailable, end the experiment; do not continue the stock test.

## Repeatable acceptance sequence

1. Put Chrome A's fixture on the physical screen and an independently counted nonactivating target on V. With A focused, physically hover the line, drag-select `青い空に白い雲が流れる`, and release. Confirm fixture anchor 4 / focus 15 left-to-right. Run an equivalent right-to-left drag and log reversed offsets. Record three native runs before measuring any experimental route.
2. During a held drag, interleave three confirmed AI clicks on V, then lift. Repeat three times with a mouse, then a trackpad, for each safe experimental path. Score exact text and offsets, three counted actions, no unexpected app/key-window/DOM blur, no lost mouse-up or extra tracking, and whether the cursor artwork stays continuous. The existing runner is a **synthetic** calibration; a physical-input adapter must be independently tested, not assumed from its VM results.
3. While Chrome is accepting input, record Japanese marked text before, during and after the overlap. It must not commit or cancel before the intentional Return. Separately test caret navigation and text selection across lines or near a scroll edge. Measure the inverse native-human arm before any route that intercepts human input.
4. Increase gesture complexity one axis per arm: one pressed button each; concurrent drags; hold without motion across AI clicks; hover link/tooltip while AI moves; Finder copy of a synthetic file; window move/resize; menu, Dock, popup and Space changes; sustained two-finger scroll and momentum; then pinch/rotate. Compare hover enter/leave ordering and gesture phase/continuation. Do not infer system capability from web content or a cooperative panel.
5. Repeat with negative display origins, a mixed Retina/non-Retina seam, displays above/below, differing refresh rates and hot-plug. Compare identical travel at slow/fast speeds and direction reversals against native mouse/trackpad acceleration. Inspect screenshots/high-speed video for invisible frames, hotspot displacement, wrong arrow/I-beam/resize/drag shape, and whether the pointer crosses seams smoothly.
6. Re-run with unmodified stock Skydive only after the synthetic/real-device controls. Log first AI ingress, each target action, cursor movement and stock stop or steering behavior without attempting to prevent a stock stop. Treat pause or loss of user control as a failed coexistence arm. Repeat with and without human activity; report these separately from the synthetic data.

## Commands for a fresh real-Mac run

From the repository root, after granting Input Monitoring and (where needed) Accessibility and Screen Recording:

```sh
ROOT="$PWD"
OUT="$HOME/parachute-physical-$(date +%Y%m%d-%H%M%S)"
mkdir -m 700 "$OUT"
sw_vers > "$OUT/os.txt"
system_profiler SPDisplaysDataType > "$OUT/displays.txt"
swiftc "$ROOT/research/human-input/PhysicalPointer.swift" -o "$OUT/physical-pointer"
```

Keep the same `ROOT` and `OUT` in each terminal. Serve the disposable Chrome fixture with timestamped DOM readback (leave this terminal running):

```sh
PYTHONPATH="$ROOT/research/human-input" python3 -B -u -c '
import functools, http.server, json
from run import Page
class Rows:
    def append(self, row):
        print(json.dumps(row, ensure_ascii=False))
http.server.ThreadingHTTPServer(("127.0.0.1", 8765), functools.partial(Page, rows=Rows())).serve_forever()
' > "$OUT/dom.jsonl"
```

In a second terminal, open Chrome in a disposable profile, drag its window onto the physical display and bring it to the front:

```sh
open -na "Google Chrome" --args --user-data-dir="$OUT/chrome-profile" --no-first-run --app=http://127.0.0.1:8765/
```

- **Trackpad momentum:** Focus the fixture, then run `"$OUT/physical-pointer" 30 > "$OUT/momentum-01.jsonl"` and perform three two-finger flicks over **Scroll check**, lifting cleanly after each. Compare `scrollPhase`, `momentumPhase` and `pointDelta` in the HID log to DOM wheel/scroll and visible continuation. Repeat while the AI uses the owned proxy; reject cancellation or overlap deltas absent in the matched human-only baseline.
- **Acceleration, Retina and seams:** Run `"$OUT/physical-pointer" 45 > "$OUT/seams-01.jsonl"` and, in another terminal, `screencapture -v -V 20 -D 1 "$OUT/seams-01.mov"`. Do slow and fast passes of equal physical travel, reversals, and arrow/I-beam/resize transitions. Repeat with separate fresh logs for mouse vs trackpad, Retina ↔ non-Retina, negative X and above/below origins, different refresh rates and hot-plug. The observer records bounds/scales at startup: collect a new ready row after changing the layout. Its deltas are Quartz event data, not raw physical travel; use a marked surface and external high-speed video for acceleration and cursor-frame judgments (screen recording may omit cursor artwork). Repeat with three records per cell.
- **Forced-exit drill:** Stop the manual fixture before the synthetic watchdog test. With no buttons held and physical cursor on the main display, run the command below. The runner kills **its own** probe mid-drag, invokes recovery and checks a fresh fixture click; require `forcedRecoveryVerified: true` and `recovery-exit` code 0. Then physically move, click, drag and release; require no stuck button or unexpected window/Space change. During a separate real-device trial, Ctrl-C the passive observer while physically dragging, then verify the native gesture completes; that only tests passive-recorder teardown. Do not deliberately kill stock Skydive or its helpers.

```sh
python3 -B "$ROOT/research/human-input/run.py" --runs 1 --modes hold --output "$OUT/forced-exit.jsonl"
```

### Phases 14–16: stock Skydive is observe-only

Use an extended virtual display, not a mirrored display. If none exists, run these in a separate terminal and keep the helper running until cleanup:

```sh
xcrun clang++ -fobjc-arc "$ROOT/research/concurrent-window-control/VirtualDisplay.mm" -framework AppKit -o "$OUT/display"
"$OUT/display" --persistent | tee "$OUT/virtual.jsonl"
```

Set `DISPLAY_ID` to the `did` in the virtual-display record and `CLIENT_PID` to the **independently verified event sender/helper** (not just an app-name match). The [CursorIngress procedure](../ai-workspace/HANDOFF.md#real-mac-distinguish-skydive-cursor-ingress) describes identifying the sender. Do not filter, re-post, restore against, or attach to stock Skydive:

```sh
EVIDENCE="$ROOT/research/ai-workspace/evidence"
swiftc -parse-as-library -O "$EVIDENCE/WorkspaceInput.swift" -o "$OUT/fixture"
swiftc -parse-as-library -O "$EVIDENCE/PointerArbiter.swift" -o "$OUT/arbiter"
CELL=hover
RUN=01
LOG="$OUT/stock-$CELL-$RUN"
mkdir -m 700 "$LOG"
python3 -B "$EVIDENCE/stock-pointer-arbiter.py" "$OUT/arbiter" "$OUT/fixture" "$DISPLAY_ID" "$CLIENT_PID" "$LOG" observe
```

Wait for `READY`. Correlate `eventTime`, source PID and target across `arbiter.jsonl`, `proxy.jsonl`, and the fixture DOM log. Run `"$OUT/physical-pointer" 25 > "$LOG/physical.jsonl"` from another terminal for each fresh cell. The kit expires after 30 seconds. Release all buttons and verify normal physical input after each trial. Keep stock stop and steering available; a pause or intervention is a measured coexistence failure, not something to suppress.

Use three interleaved trials per cell and input device: human alone, AI alone (parked human cursor), P with a cooperative no-warp proxy, and stock Skydive observed with the same human task. The stock arm is **not** the VM's filtered S emulation. If a cooperative physical-input P fixture is unavailable, mark P on real hardware unmeasured rather than substituting HID synthesis. Use the [comparison reproduction commands](COMPARISON.md) to calibrate the synthetic path separately, with stock Skydive stopped and hands off the hardware.

| Cell | Human task on the physical display | AI task / evidence |
|---|---|---|
| `idle`, `hover`, `select` | Park on text, trace the broad hover path, or drag-select Japanese text in Chrome and TextEdit | Click or drag on the owned canvas on V. Record tracking transitions, shared button samples, focus and TextEdit AX ranges at intermediate steps. |
| `capture`, `chrome-thumb`, `textedit-thumb` | Drag Chrome's capture square or native scrollbar thumb outside the window and release; also repeat with the TextEdit scrollbar | Drag through and outside the owned proxy bounds. Record capture acquisition/loss, scroll offsets during the hold, and both releases. |
| `chrome-text`, `finder-chrome`, `finder-text` | Drag Chrome's synthetic text to TextEdit, or drag a disposable `ParachuteFile.txt` to the Chrome file well or TextEdit | Drag in the owned canvas on V. Record Chrome drag events, exact file bytes or TextEdit's inserted path, and lack of any receiver telemetry. |
| `ai-chrome`, `ai-text`, `ai-finder` | Keep moving along the same Chrome hover path without clicking | AI drags one synthetic file from V to the Chrome file well, a disposable TextEdit document, or an empty disposable Finder folder. Compare AI native-alone to stock-overlap and to an owned no-warp attempt. Record destination callbacks where available, exact destination readback, both sides' next operations, and whether human motion pulled the drag off target. |
| `warp-geometry` | Park and hover on Chrome text | Observe stock moves that stay within the human window, exit it on the same display, or cross to V **only if the normal stock workflow offers that destination**. Record extra tracking and real cursor frames; leave unsupported targets unmeasured. |

For the stock canvas cells, ask Skydive to click, drag and scroll only on the **Workspace AI Proxy** lower canvas. For the cross-app AI cells, use only the disposable destinations above. Correlate per-waypoint coordinates, button state, deepest target, focus, extra/missing events, and independent next clicks on both sides. Record a timeout, pause, or failed drop as such even if the cursor returned to its final position. Shut down the fixture and display helper after completing the observations.

## Evidence and stop criteria

### Japanese IME: physical baseline gate

1. In the same login, enable Japanese – Kana and select its Hiragana mode in the input menu **after focusing each receiving document**. Record macOS build, physical keyboard model/layout (ANSI or JIS), source ID, and focused window. On JIS, record whether the physical かな key was used.
2. Start the owned control with `xcrun clang++ -fobjc-arc TextLab.mm -framework AppKit -framework ApplicationServices -o "$OUT/textlab"` and `"$OUT/textlab" "$OUT/physical-ime.ndjson" ime` from `research/human-input`. With the view key and first responder, physically type the Kana keys at the `3` and `E` positions, pause, Return, the key at `4`, then Return. Verify marked `あ` → `あい`, commit `あい` after the first Return, marked next `う`, then exact committed suffix `あいう`. Require all boundaries in the owned callback log, three fresh trials.
3. Repeat physical solo in unmodified TextEdit and Chrome (the fixture's IME field), three fresh documents per app. Record Chrome composition/input callbacks and TextEdit AX value, selected range and any available AX marked range. If TextEdit does not expose a marked boundary, record a timestamped screen capture showing marked text before Return and its disappearance on commit; do not use an AX suffix alone as proof.
4. Only with verified 3/3 solo baselines, repeat the sequence with B stationary, B1 doing two ordinary proxy-local strokes and B2 doing two native OS drags, three trials each. Record the second stroke's release relative to each marked update and commit, including whether a commit occurs before physical Return, and verify the next character. Do not queue A or restore focus mid-test. Report an unverified baseline as undetermined, not as a B-induced failure.

- Finder copy gate: use a disposable file to check Finder-to-Finder and the TextEdit document proxy icon into Finder, three physical repetitions each. Verify the destination filename and bytes as well as the intact source. The Phase 23 VM synthetic native baselines were 2/3 and 1/3 respectively. Require a 3/3 exact native control for the owned-proxy source before interpreting no-warp Finder results; a copy callback is not readback.

- Keep monotonic timestamps at device/tap (where available), logical-pointer update, recipient event and first changed frame. For physical input-to-photon, use timestamped video or a hardware trigger; ScreenCaptureKit callback is not a scanout measurement. Record matched point/hotspot errors, drops and duplicates, p50/p95 latency, hover/shape/focus discrepancies, both completion rates, CPU/RSS and machine load. Report the median and range of at least three interleaved runs per route.
- Keep DOM and OS focus/button samples distinct. Log input and momentum phases rather than reconstructing them from wheel distance. Test raw IOHID monitor availability with an attached opted-in device; `python3 -B boundaries.py` inventories symbols and inert virtual-device creation without sending reports. If a signed test configuration or entitlement is unavailable, record that gate; observing an export, altering SIP, or detecting a generic pointer service does not establish interception privileges or pre-WindowServer delivery.
- Stop immediately on a misplaced or stuck button, missing input, accidental interaction outside the fixture, unwanted focus/Space change, or repeated tap disablement. Verify cursor position/visibility, no stuck button, and a native click and drag after cleanup. Record the exact failure and discard setup-invalid trials rather than quietly treating them as successes.
