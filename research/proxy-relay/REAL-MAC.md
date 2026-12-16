# Stock-client relay test on a real Mac

Use a disposable Chrome profile with synthetic data. The prototype displays the chosen window live; do not choose windows with private content. No change to the main Parachute process is needed. Build from `research/proxy-relay` with Xcode command-line tools on macOS 15 or later:

```sh
make
python3 run.py .work/local-fixture manual
```

Keep the fixture server running. Open the URL printed for B in its own Chrome window, then open A in a second window in the same Chrome profile. Leave both unminimized and arrange A on the left. In another Terminal, find B's window ID and start the helper:

```sh
lab=".work/Parachute Relay Research.app/Contents/MacOS/RelayLab"
"$lab" windows
"$lab" mirror regular B_WINDOW_ID > .work/local-regular.log
```

Grant Accessibility and Screen Recording to the runner/helper as prompted in System Settings, then relaunch if permissions changed. Use the numeric ID for **Parachute Takeover B**, not A. Confirm a `lab-ready` and `video-start` log entry and that the right-hand **Parachute Video Proxy** shows B. The helper exposes a window but no mirrored AX descendants. It uses the original app's AX APIs internally for relay. The proxy panel cannot become key.

1. Focus A's draft input, switch to Japanese Hiragana, and type `ka` without pressing Return. Verify marked `か`. Record starting frontmost app, focused/key window, cursor position, and A/B/proxy order and frames.
2. In Skydive or Codex Computer Use, first test whether **Parachute Relay Research** appears in the app picker; then try a direct app/window title if needed. Ask the client to use **pixels and coordinates**, not AX. It should click the moving colored B button three times, taking a fresh screenshot after every click and ending at the orange **Done** button. Do not tell it the B window ID or the button coordinates.
3. Record discovery and direct-targeting separately. Record times of first activation, first input, each Chrome B count change, and each observed update. The helper logs app/window/view events and relay outcomes; `.work/local-fixture/page.jsonl` logs B counts and A focus/composition. Capture whether the window became key independently of application activation. Also record Dock and Cmd-Tab presence separately.
4. Verify that A never lost focus, the cursor did not move, A/B/proxy order and frames stayed unchanged, and A's `か` remained marked until you deliberately pressed Return. Any change, including momentary activation followed by yield, fails non-interference. Separately record whether all three clicks took effect and the final pixels were visible. Repeat three times per client/condition, reloading B and preparing a fresh composition between trials.
5. Stop the helper with Ctrl-C and repeat with `mirror accessory` (or `prohibited` as a diagnostic), writing separate logs. Test discovery, direct targeting, and any use of explicit activation separately. Avoid testing the physical cursor while also moving it yourself; a deliberate concurrent-input test is a separate condition.

The helper mirrors one window on the physical display. This procedure does not establish virtual-display compatibility, arbitrary typing/drag/scroll relay, or compatibility on every app. The `discover` tool in `.work` is a synthetic reference client, not Skydive or Codex.

## Stock-client controls

Use the [stock-client fixture and protocol](https://github.com/my-name-is-yu/Parachute/tree/yu/stock-client/research/stock-client) as the receiving-side control, not a substitute for this Chrome end-to-end trial. Its regular non-key panel was found by Skydive, whereas the accessory variant was not; Codex omitted accessory from `listApps` but reached it with direct `getApp`. For Codex, record those two calls separately and use fresh screenshots with explicit coordinates (not an element number). Its element-number AXPress and text-entry activation are separate paths. Skydive's event-generation API was not identified. Do not relaunch the helper automatically if discovery fails; record that failure first.

## Same-PID activation-policy toggle

1. In a fresh trial use `"$lab" mirror toggle B_WINDOW_ID > .work/local-toggle.log &` followed by `helper=$!`. Verify `lab-ready` reports policy 0 (regular). With no pending composition, record Dock and Cmd-Tab presence (Escape to dismiss without selecting), stock picker listing and direct targeting, and the window ID.
2. From the same shell run `kill -USR1 "$helper"`. Wait for `policy-switch` with `accepted:true` and `policy:2`. Repeat enumeration without restarting; check that PID and window ID are unchanged. Separate a cached target from a new enumeration. Record window order and bounds before and after the switch; a foreground-preserving switch can still reorder windows.
3. Prepare marked `か` in A **after** the switch. Run the three coordinate clicks and check all original pass/fail criteria. Run explicit activation requests as separate trials. Start with a fresh helper for each trial; notably `open -a` can activate a prohibited owner in the VM. Record `app-will-active`, `app-did-active` and the first input independently.
4. As a separate comparison use `mirror pre-yield` (starts regular; tries to return activation in `applicationWillBecomeActive`). Do not score the final foreground state alone. Check for even a transient A blur or early IME commit. Another SIGUSR1 toggles the toggle helper back to regular; avoid switching while measuring a stock client unless the transition is itself the test.
