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
