# Live relay: real-Mac handoff

Run on a disposable Chrome profile/window with synthetic content. Do not choose a window containing private or live-account data. Keep the [stock-client baseline](../baseline/README.md) available and run it separately if the live relay fails.

```sh
cd research/proxy-relay/generic
make windows
make run WID=12345
```

Choose the numeric ID for the exact Chrome B title printed by `make windows` (not A, and not a tab title in another window). In System Settings → Privacy & Security, add and enable `../.work/Parachute Live Relay.app` in Accessibility and Screen & System Audio Recording, then relaunch. The regular helper is **Parachute Live Relay**; it publishes **Parachute Video Proxy**. Check `../.work/generic-real-mac.log` for the missing grant under `permissions-required`, or for `lab-ready` (nonzero display ID, policy 0) and `video-start`. A missing display is a stop, not an automatic move to the physical display. The helper does not move B; visible, covered and virtual-display targets are separate tests. Keep B unminimized and restart the helper after resizing B.

1. On the physical display focus A and prepare marked Japanese `か`. Note the active app, key window, cursor and A/B/proxy order and bounds.
2. Ask stock Skydive to list or directly target **Parachute Live Relay**, read the **Parachute Video Proxy** pixels, and coordinate-click a harmless button, then another control selected from the updated picture. Do not provide AX element numbers, the real window ID or coordinates. Repeat with Codex using coordinate clicks.
3. Record picker vs direct targeting, app activation vs panel key, Chrome state and updated pixels, whether A was ever blurred, and whether `か` remained marked until deliberate Return. Record cursor and window geometry independently. Record `generic-hit`, `generic-hit-fallback`, `generic-relay` and `generic-unsupported`; an AX success status alone is not evidence that the page changed.
4. Quit the helper before switching conditions or ending the trial. When the helper owns the virtual display, quitting releases it. Do not place human windows there.

Use `make run WID=12345 FLAGS='--read-only'` to isolate discovery and capture; `--native-input` removes the inactive PID bridge without changing AX targeting; `--physical` isolates display placement; `--hit-only` disables the bounded geometry fallback; `--extra` enables experimental wheel/slider/text handling (off by default). The baseline isolates the renderer and coordinate relay as a pair, using its original single-button AX readback instead of ScreenCaptureKit. Unsupported hits do not forward raw events to Chrome.

For a control page, run `python3 ../run.py ../.work/local-mixed manual --mixed` in a separate terminal and open the printed B URL. The three colored controls change position after each successful activation. The automated VM coverage harness is only for an isolated GUI session: it switches input sources, moves the cursor and posts diagnostic keys to its disposable Chrome instance.

## Hypotheses for the real Mac

Run one change at a time in a disposable profile. In the commands below, substitute B's window ID, the holder's display ID, and an absolute pairing path. Keep geometry fallback enabled.

| Hypothesis | Repro and command | Observe |
|---|---|---|
| AX on already-running Chrome | Use Chrome without forced accessibility; run `make run WID=12345 FLAGS=--chrome-ax-enhanced`. | A missing WebArea becomes available, then a proxy click changes B's DOM. Check A's frame, focus and marked text. |
| Reuse avoids layout changes | Start `make hold-display` **before** arranging A/B, then `make run WID=12345 FLAGS=--reuse-display=71`. | Opening and closing the proxy leaves A/B frames and order unchanged. Keep the holder alive throughout. |
| Codex writes through AX | With A composing, compare `make run WID=12345 FLAGS="--reuse-display=71 --key-diagnostics"` with the same command plus `--ax-text-proxy`. | Request the same text entry. Check B's value, `generic-ax-text-write` versus app-level `window=0` key logs, activation and A's IME. |
| Zero-height scroll destination | In B, find a below-viewport destination with width but zero AX height. Run `make run WID=12345 FLAGS="--reuse-display=71 --chrome-gestures --chrome-zero-height-scroll"`; compare without the last flag. | B's DOM `scrollTop` changes without moving the pointer or focusing B. Record the actual AX candidate height. |
| Stale capture while covered | Cover B completely and click once using `make run WID=12345 FLAGS="--reuse-display=71 --video-freshness --intent-trace"`. Compare with B exposed. | Find the first missing stage: DOM, B capture, stream, or proxy screenshot. Do not retry an unconfirmed click. |
| CDP bypasses stale capture, but attachment may alter A | Pair a disposable-profile extension to B as below and run `make run WID=12345 FLAGS="--reuse-display=71 --chrome-cdp --cdp-pairing=/absolute/pair.json --intent-trace"`. | Check DOM → CDP frame → proxy screenshot while B is covered. Capture A/B before and after attach: banner, viewport heights, focus and marked text. |
| Restore the cursor before the next agent action | Run `make run WID=12345 FLAGS="--reuse-display=71 --agent-cursor-warp"`, then repeat with `--agent-cursor-warp-hid` added if needed. Alternate physical pointer moves with stock Skydive proxy clicks; compare flag-off. | Three clicks change B and the cursor returns to the latest human point. Match the logged `source` PID to Skydive or its posting helper. Check whether Skydive's own UI follows the warp, plus A's focus/IME and frames. Stop if another app's input is intercepted. |

## Experimental Chrome gestures

`make run WID=12345 FLAGS=--chrome-gestures` opts into Chrome wheel and range-input relay without enabling experimental text input. Wheel relay prefers scrollbar/page operations when advertised, then tries `AXScrollToVisible` on a directional offscreen control in the verified viewport. This can jump to that control rather than scrolling by the wheel's exact delta; pages without a reachable AX destination can still do nothing. Range drags can resolve a uniquely hit slider within B and perform one AX increment/decrement per gesture. This is not absolute thumb positioning or drag-to-select text. No raw events are posted to Chrome B.

In the VM, run `python3 coverage.py ../.work/chrome-gestures --chrome-gestures` from this directory after building (use a new output directory). With a virtual proxy and two windows in the same Chrome instance, the DOM range changed from 50 to 51 and `document.scrollingElement.scrollTop` changed from 0 to 185, both 3/3. A retained marked Japanese `か` until deliberate Return in 3/3, with no sampled changes in focus, cursor, window geometry or order. This is a research-client trial, not stock Skydive or Codex verification.

## VM standalone launch

Build before granting permissions. System Settings granted both permissions to the standalone bundle after administrator authorization. Ad-hoc signatures use the executable's hash, so after changing the binary you may need to remove and re-add the bundle to both lists. An unchanged `make run` now reuses the built bundle instead of compiling and signing it again.

In an isolated VM, run `python3 coverage.py ../.work/standalone --standalone` from this directory. This invokes `make run` for each disposable Chrome fixture and checks the selected window's capture stream, DOM and A's marked text. The sender uses AX bounds to get test coordinates, not the proxy AX tree. The relay host is the standalone bundle, not the CLI host.

`--selection-drag` also attempts to resolve drag endpoints in the same AX text field using `AXRangeForPosition` and sets `AXSelectedTextRange` only if it gets two distinct, in-bounds offsets. It does not focus B or forward raw events.

In the final VM batch, all three standalone launches started live capture on the virtual display. Chrome DOM effects: button and checkbox 3/3 each, link 2/3, text field and text area 3/3 each, wheel 3/3 (`scrollTop` 0 → 180), range drag 3/3 (50 → 51), and selection drag 0/3. A retained marked `か` until Return in 2/2 runs with confirmed composition; the other run did not establish it. No A blur or sampled focus, cursor, window order or geometry change was recorded in that batch. In the initial post-grant batch, a separate macOS UserNotificationCenter process took focus during one run and interrupted A's composition; the final batch does not establish that system prompts cannot interfere.

## Chrome without a restart

Try `make run WID=12345 FLAGS=--chrome-ax-enhanced` with an already-running Chrome. Wait for `runtime-ax-web` with `available: true` before attempting a page control. If `runtime-ax-request` already reports `before: true`, no attribute was set. The request is opt-in and applies to Chrome's AX application (not just window B). It is not automatically reset on exit; persistence beyond the probe's five-second window is unmeasured. `--chrome-ax-manual` is a separate comparator, not a fallback.

On Chrome 159 in the VM, `python3 generic/runtime_ax.py .work/runtime-ax` from the parent directory compared normal Chrome windows in a disposable profile without the force-accessibility switch. The enhanced request returned `-25208` but read back true, exposed B's WebArea after about 2.0–2.2 seconds, and enabled an actual proxy click in 3/3. The manual request returned `-25205`; manual and no-write control did not expose WebArea in the polling window (0/3 each). The mixed-client discovery path and geometry fallback remain unchanged.

`--key-diagnostics` reports the gate state around app-level key events without recording typed characters. It does not bypass the active-app and target checks. `--chrome-gestures --chrome-zero-height-scroll` opts into trying directional, horizontally overlapping zero-height AX scroll destinations. For stale video diagnosis, `--video-freshness` adds sampled capture hashes and renderer-enqueue times. A queued frame is not proof of WindowServer presentation; compare with an external capture of the proxy and the target DOM timestamp.

## Reuse the workspace display

Start `make hold-display` before starting or arranging the windows you want to preserve. Leave it running in a separate terminal and use the ID printed in its `display-ready` event:

```sh
make run WID=12345 FLAGS=--reuse-display=71
```

This reuses a live Parachute workspace display instead of adding another display on each launch. It rejects an unavailable, mirrored, or main display and does not move the panel to a physical screen as a fallback. If the holder quits, the display is removed and existing windows may react to that topology change. Do not quit or restart it while preserving the human layout matters. Starting the holder after laying out the windows does **not** prevent the initial display-add resize.

`--restore-cursor` is a separate opt-in experiment for native clicks on the virtual proxy. It returns the cursor to a recent position sampled outside the workspace, after the proxy finishes handling mouse-up. It neither hides the initial cursor move nor promises that window ordering is unchanged. Use PID coordinate input when the client can send it without moving the physical pointer.

## Codex typing: pixel-only versus text accessibility

1. Keep the same workspace display and Chrome B page for both runs. Pick a visible, non-password field in B and reset its value before each run. In Chrome A, establish marked Japanese text and leave A frontmost.
2. First use `make run WID=12345 FLAGS="--reuse-display=71 --key-diagnostics"`. Then repeat with `--ax-text-proxy` appended. If using `--chrome-ax-enhanced` to expose Chrome's WebArea, use it for both runs and wait for WebArea before starting.
3. In unmodified Codex Computer Use, ask **“Type X into the field on the proxy window”** in both runs. Do not prescribe a coordinate or ask it to use AX. On each run, also ask it to click a nearby button using the video and check that the live image updates.
4. Record B's resulting value, A's marked-text/focus state before pressing Return, and whether the helper became frontmost or the panel became key. Capture `app-will-active`, `app-did-active`, `window-key`, `lab-app-input` and `generic-key-gate` (key-event window number; `0` is app-level), and `generic-ax-text-write` (attribute, route, acceptance; no text payload). A successful non-activating AX path has a B value change and an accepted write without A's composition ending or key/focus changing. Note whether Codex tried AX, sent keys, or could not find the field.

The flag exposes editable text leaves at their mapped positions, not buttons or a copy of Chrome's tree. Secure text fields are excluded. Discovery runs on demand; it uses the generic bounded AX scan and exposes up to 48 fields, so a complex page may not expose all its fields. `AXFocused` is tracked on the proxy only, not forwarded to Chrome. Neither text AX writes nor the existing click path are allowed to target the human's currently focused window. An AX surface available to a test process does not imply Codex will choose it for typing.

To reproduce the external AX write and separate pixel regression in the VM, run from `research/proxy-relay` with fresh output directories:

```sh
make -C generic
python3 generic/session_probe.py .work/ax-text ax-text
python3 generic/session_probe.py .work/ax-text-off ax-text-off --reps 1
python3 run.py .work/ax-text-pixels pixels --mixed --variants regular-generic-ax-text-proxy --routes pid --reps 1
```

## Chrome scroll with zero-height destinations

Use a long page where the destination below the viewport has a nonzero width but zero AX height. With B behind A, compare the same proxy wheel gesture under `make run WID=12345 FLAGS="--reuse-display=71 --chrome-gestures"` and with `--chrome-zero-height-scroll` added. Record the DOM scroll position independently, the candidate height in `generic-scroll-destination`, and the live pixels. No DOM motion means the attempt failed, even if AX returned success. Check A’s marked text, focus, and cursor before and after.

## Fresh pixels when Chrome B is covered

Use the same harmless, high-contrast state-changing button with B unobscured, fully covered by A, or on the workspace display. For each, run `make run WID=12345 FLAGS="--reuse-display=71 --video-freshness --intent-trace"`. After **one** click, compare the independently observed page state, B's window screenshot, the incoming stream hashes, and window/display screenshots of the proxy. Use two matching expected proxy frames as the ready criterion. Record the first missing stage rather than retrying. To distinguish a capture-only issue from a repaint issue, expose B only after recording the stale result and check whether it immediately shows the new state. Do that separately from the A interference check.

VM: `python3 run.py .work/stale-covered pixels --mixed --variants regular-generic-video-freshness --routes pid --reps 1 --video-target covered` from the parent directory. Compare fresh output folders for `background` and `virtual`. The fixture traces are in `stages.jsonl`, the stream in `host.log`, and the external captures in `sender.log`. Staged render/ready evidence belongs to the external fixture harness; production use of `--intent-trace` exposes receipt and dispatch stages, not a page-independent proof of completion. An unknown click is not replayed.

## Bounded editing without focusing Chrome B

Run `make run WID=12345 FLAGS="--reuse-display=71 --intent-trace --extra --edit-intents"`. Select an editable field by clicking its proxy image, then compare Cmd+A and a simple replacement with and without the flag. The experimental clipboard is private to the relay and bound to the sender; Cmd+Z is a guarded single value undo. Tab changes the relay's editable target in AX traversal order, not Chrome's focus. Return is attempted once only if the field advertises AXConfirm. Verify B's value and selection independently and stop if the client makes the helper active. This does not establish native shortcuts, new-tab or dialog support.

VM fixture scripts: from the parent directory, run `python3 run.py .work/catalog pixels --variants regular-generic-video-freshness --routes pid --reps 1 --video-target background --workflow catalog`, then use `.work/travel` and `--workflow travel`. The catalog journey uses numeric input, submit and a same-tab result link; the travel journey checks an option, edits a field and saves. These fixtures use colored state markers so the sender can find each control without the proxy AX tree.

## Chrome debugger versus WindowServer capture

For the automated VM fixture, use `python3 generic/cdp_probe.py .work/cdp-auto-catalog --workflow catalog --browser "/path/to/Google Chrome for Testing"`. Use fresh output directories for `travel` and `controls`. The probe loads an unpacked copy only in a disposable profile, serves fixtures on `http://127.0.0.1`, and pairs the exact B URL without granting file URL access. It captures A/B around debugger attachment and the proxy around the action sequence. The controls run tests keyboard type-ahead on a focused select, not interaction with the native popup; Chrome's JS dialog windows can still appear on the human display.

From the parent directory, run `python3 generic/cdp_probe.py .work/cdp-catalog --manual-extension --workflow catalog`; repeat with a new output directory and `--workflow travel`. In the disposable Chrome, load `generic/cdp` unpacked at `chrome://extensions` and open the printed localhost B URL. When prompted, open the extension popup **in B** and choose the pairing file; the script returns focus to A before composing. Compare independent DOM events, source frame hashes, matching hashes accepted by the proxy, and expected state markers in the external proxy captures. Counts alone do not show that every intent reached every stage; check the ordered logs. Running the probe without `--workflow` still runs the original extension-only fixture.

For a manual session, start `python3 generic/cdp_bridge.py "$PWD/.work/pair.json"` using an unused filename. Launch the generic bundle with `FLAGS="--reuse-display=71 --chrome-cdp --cdp-pairing=$PWD/.work/pair.json --intent-trace"` (replace the display and window IDs with your own). Pair in the extension popup as above, then put A in front. The proxy streams only the paired tab’s web viewport; it does not provide Chrome's permission prompts or other browser chrome. Cmd-click on a web link requests a new inactive tab in B; Return or Escape handles a JavaScript dialog. Disconnect the extension and stop the bridge after the experiment. Do not share the pairing file.

### Browser WebSocket without an extension

In a disposable normal Chrome profile, manually enable remote debugging at `chrome://inspect/#remote-debugging`, then close the settings tab. Choose B's window ID and the exact HTTP(S) URL of its selected tab. From this directory:

```sh
make run WID=12345 FLAGS="--reuse-display=71 --chrome-cdp-ws --cdp-port-file=/absolute/user-data/DevToolsActivePort --cdp-target-url=http://127.0.0.1:8000/trial?role=B --intent-trace"
```

The helper uses the port file only for loopback discovery and opens Chrome's approval endpoint once per launch. It waits for five seconds without HID-state key/mouse activity and requires an AX focus role known to be non-editing. macOS AX does not reliably expose another app's marked range; if A is editing, finish composing and focus a button or link even if you have already waited. This is a conservative gate, not a guarantee against someone resuming input while Chrome is preparing the prompt. Click **Allow** yourself, then close Chrome's automation bar yourself before resuming work. On disconnect, relaunch deliberately to request approval again; the helper does not retry or replay input. Turn off remote debugging after the test.

For the VM workflow harness, run `python3 generic/cdp_probe.py .work/ws-catalog --chrome-cdp-ws --workflow catalog` from the parent directory. Use fresh directories for travel and controls. Follow the prompts and create `operator-ready` after enabling debugging. Wait until the harness explicitly asks for consent setup before focusing the fixture's idle button: its preflight leaves marked text in A for six seconds. Approve, dismiss the bar, focus and clear A's draft, then create `operator-dismissed` to start the workload. If prompted, reselect Hiragana and type `k a` in A without Return. Check `stages.json`, `watch.log`, `page.jsonl` and `proxy-{before,after}.png`.

**New tab on an AI display.** Keep an extended Parachute virtual display alive; add `--cdp-tab-display=71` (replace 71 with its live ID) to the launch flags above if using a different display from the proxy's configured virtual display. With B completely covered, Cmd-click an HTTP(S) link in the proxy while A has marked text. Expect `cdp-ws-virtual-tab` with a different Chrome window ID and bounds inside the virtual display, then `cdp-ws-target-switched` and fresh proxy pixels. Check that the original A/B windows keep their relative order and geometry and that A keeps focus, cursor position, and marked text. Without an eligible display the relay refuses the link; it does not fall back to same-window input. Same-window `window.open`, middle-click, Cmd-click and AXPress interfered with A in the VM. The old middle-click path is retained as `--cdp-ws-test-link` for isolated experiments.

`python3 generic/cdp_probe.py .work/ws-practical --chrome-cdp-ws --workflow practical` provisions the virtual display and runs search → results → AI window → seat field → select → checkbox → submit. Expect seven stable stages, `verifiedAfterTimeout:true`, one C-side submit, and matching IDs in `cdp-ws-test-timeout-armed` and `cdp-intent-unknown`. The artificial timeout is test-only; the relay never automatically replays the unknown intent. A new virtual-window entry in the global stack is expected; the original A/B order and geometry must not change.

For the debugger infobar, compare A and B before/after attachment with Chrome’s default warnings enabled. Record the banner's window, A focus, and `innerHeight` / `visualViewport.height` in both tabs. `--silent-debugger-extension-api` is a launch flag and requires relaunch; test it only with a disposable profile, not as the default.

For a no-relaunch warning test, run `python3 generic/debugger_fixture.py .work/debugger-ui` from the parent directory. In **disposable** normal Chrome, open the printed A and B URLs in separate windows. Establish marked IME in A and capture both windows before attachment. Use one of these two paths:

- **Approval WebSocket:** turn on `chrome://inspect/#remote-debugging`, then refocus A and prepare IME before connecting. Run `node generic/remote_debug_probe.mjs PROFILE 'http://127.0.0.1:PORT/trial?role=B' approval 9222 60` (Node with built-in WebSocket). Use Chrome's port from `DevToolsActivePort` or the settings page, not the fixture port; omitting the explicit port uses the file and holds for five seconds. The helper connects to approval-only `/devtools/browser`; `/json/*` is not the discovery path. In the VM, each socket prompted over A and committed composition before approval; the approved socket put a 56 CSS px bar in both windows. Clicking its × removed both bars without disconnecting that socket. Disable the toggle afterward. Do not expose the listener via a tunnel or port forward.
- **Unpacked extension:** load `.work/debugger-ui/extension` at `chrome://extensions` in Developer Mode before opening/reloading B. Once A is focused and composing, `touch .work/debugger-ui/attach`. The fixture extension attaches to the exact B URL only. Check `page.jsonl` for `extension-attached`, viewport changes and composition events. An optional Profile 1 window on the fixture's `?role=C` records cross-profile effects. In the VM, A/B/C all showed the bar; A's composition survived, but dismissing the bar detached B. Remove the test extension afterward. See [results](../RESULTS.md#normal-chrome-live-follow-up-no-relaunch) for managed-policy requirements and evidence.

The distinct `launch-control` mode is only for a disposable Chrome launched locally with `--remote-debugging-port=0`; it uses the GUID path in the port file. In the VM it attached only to B without changing either captured window. This requires relaunch, does not exercise the approval path, and is not a recommendation to expose an existing profile.

## Agent event tap: scope and negative control

`--agent-cursor-warp` requires a virtual proxy and event observation/posting permission. It uses a session tap by default; `--agent-cursor-warp-hid` selects HID. Run separately from `--restore-cursor` and `--tap-redelivery`. PID-zero pointer motion updates the restore point and passes through. Only non-self synthetic pointer movement and a left gesture aimed at the proxy are intercepted; the PID heuristic is not Skydive authentication. The tap warps immediately, then dispatches click/drag to the receiver without a second WindowServer post. The warp cannot undo pointer movement that has already happened. This does not intercept keys, scroll events, or input sent directly to an application PID.

VM repro from the parent directory: `python3 run.py .work/agent-warp pixels --variants regular-generic-video-freshness --routes hid session --reps 1 --video-target background --agent-cursor-warp`. See `agent-cursor-warp` in `host.log` and `after-warp-move` in `sender.log`. The sender's sampled displacement is distinct from its post-to-warp interval and does not measure displayed cursor pixels.

To interleave deliberate moves, set `PARACHUTE_WARP_HUMAN_GATE` to an empty absolute directory before running one route. For each `await-human-move` in `sender.log`, move the mouse on A, then create `click-1`, `click-2`, or `click-3` in the gate directory to release that click. Compare `human-before-click`, the tap's `human` field, and `after-warp-move`. The VM desktop driver posts with a nonzero PID, so its moves did not update the restore point; a controlled PID-zero simulation did. Repeat with a physical mouse on the real Mac.

In an isolated VM, run `python3 run.py .work/intercept pixels --variants regular-generic-video-freshness --routes intercept-hid intercept-session --reps 1 --video-target background --workflow catalog` from the parent directory. Only events carrying the research client's tag and originating from that exact process are filtered. Other input passes through untouched. The research client needs event observation/posting permission. The harness enables `--tap-redelivery` for those two routes. Compare intercepted counts, the cursor immediately after the swallowed move, proxy-view delivery, and independent B state. The VM completed both workflows but the cursor moved after the swallowed move on both routes; this does not establish anything about stock Skydive's runtime source or posting route.
