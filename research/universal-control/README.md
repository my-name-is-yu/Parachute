# Parachute background control lab

This is a research harness, not a promise that AX can never steal focus. The broker does not request activation or change macOS, browser or input-source settings. An app can still activate itself as a side effect of an otherwise ordinary action. Use only synthetic targets in an isolated GUI VM. See [SYNTHESIS](SYNTHESIS.md) for the evidence and route model, [EXPLORATION](EXPLORATION.md) for alternatives, and [COMPATIBILITY](COMPATIBILITY.md) for scored trials.

## Reproduce

From this directory with Xcode Swift 6 and Python 3:

```sh
mkdir -p .work
xcrun swiftc -swift-version 6 -parse-as-library Control.swift -o .work/control
xcrun swiftc -swift-version 6 -parse-as-library Fixture.swift StateProbe.swift -o .work/fixture
python3 harness.py .work/run appkit swiftui chrome safari finder textedit --assert-native
```

Use a fresh output directory. The process hosting the CLI needs Accessibility; window names for harness discovery and window pixels additionally require Screen Recording. The harness does not request these permissions at runtime. Setup explicitly opens and activates synthetic targets and the human fixture; this is outside observation intervals. Chrome uses a disposable profile without force-accessibility, an extension or remote debugging. Safari, Finder and TextEdit windows are not automatically closed; close only the synthetic windows between independent trials if needed. Never run the harness while a real user is working.

### Coordinate relay preview

See [COORDINATE-RELAY](COORDINATE-RELAY.md) for the disposable-VM setup, matched Krita trials and separation between drawing and live video updates. The preview is a separate binary, not a new broker route.
See [Phase 3 holdout](PHASE-3-HOLDOUT.md) for held proxy feedback, node movement and the matched foreground comparison in stock Inkscape.
See [Tablet proximity](TABLET-PROXIMITY.md) for the Qt route witness and the gated Krita comparison.
See [MENU-CONTINUITY](MENU-CONTINUITY.md) for the Blender 1 px holdout, the unheld-key menu race and result reconciliation.

The harness emits one JSON line per trial and writes raw native fixture logs, AX inventories, and native before/control/after captures under the output directory. Native assertions require exact counter changes, duplicate suppression across broker invocations, and a held-state ablation. Pixels are a screenshot-byte change with a no-action baseline, not a semantic effect on their own.

### Phase 2 probes

Run serially on an isolated desktop. The PID keyboard arm intentionally tests misdelivery and can disturb the synthetic human editor. The Apple Events arm never requests Automation permission; it needs the existing grant to dispatch. Its TextEdit and Finder writes are limited to synthetic documents/files created by the harness.

```sh
xcrun swiftc -swift-version 6 -parse-as-library AutomationProbe.swift -o .work/automation-probe
python3 phase2.py .work/state-test state
python3 phase2.py .work/textedit-test automation textedit
python3 phase2.py .work/finder-test automation finder
python3 phase2.py .work/chrome-ae-test automation chrome
python3 phase2.py .work/safari-ae-test automation safari
python3 phase2.py .work/chrome-startup-test chrome-startup
python3 phase2.py .work/chrome-ax-test browser 'Google Chrome' \
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' \
  '--user-data-dir={profile}' --no-first-run --force-renderer-accessibility=complete '{url}'
```

The `browser` command accepts a WindowServer owner name followed by executable and arguments, with literal `{profile}` and `{url}` placeholders. For Electron, give the Electron binary and `"$PWD/electron-fixture.cjs" '{url}'`; append `--fixture-accessibility` for the opt-in arm. For Firefox, give the Firefox binary and `--no-remote --profile '{profile}' '{url}'`. Neither needs modification to the broker.

### Phase 3 probes

Use the broker and fixture build commands above. Run the trials serially with fresh output directories on an isolated desktop. Each direct range trial is a new test target, not a fallback after an unknown result.

```sh
python3 phase3.py .work/appkit-selected-text appkit selected
python3 phase3.py .work/chrome-selected-text chrome selected
python3 phase3.py .work/chrome-direct-range chrome range
python3 phase3.py .work/textedit-selected-text textedit selected
python3 phase3.py .work/textedit-direct-range textedit range
python3 phase3.py .work/safari-selected-text safari selected
```

The passive user-level IMK registration probe does not enable or select the source. In a disposable user account, build the canary app with this layout, copy it into `~/Library/Input Methods` only if no canary is present, and remove only the copied canary afterward.

```sh
mkdir -p .work/IMKCanary.app/Contents/MacOS
cp IMKCanary.plist .work/IMKCanary.app/Contents/Info.plist
xcrun swiftc -swift-version 6 IMKCanary.swift -o .work/IMKCanary.app/Contents/MacOS/IMKCanary
codesign -s - .work/IMKCanary.app
xcrun swiftc -swift-version 6 IMKRegistration.swift -o .work/imk-registration
.work/imk-registration "$HOME/Library/Input Methods/IMKCanary.app"
```

### Receiver routing and holdout

Use the standard broker and fixture builds, then run serially on the isolated desktop:

```sh
xcrun swiftc -swift-version 6 -parse-as-library -D ROUTING_PROBE Control.swift RoutingProbe.swift -o .work/routing-probe
python3 routing.py .work/routing-run appkit textedit chrome
python3 phase2.py .work/query-run receiver-query
python3 heldout.py .work/holdout-run CotEditor
```

The routing probe deliberately tests keys that can reach the wrong window; the query probe sends only owned-fixture input. The holdout requires CotEditor already installed and through its normal first-open confirmation. Its generic selectors and operation list are fixed; do not change the broker after looking at the holdout's inventory.

### Coordinate-only experiments

Build the standard fixture and broker above, then build the opt-in probe:

```sh
xcrun swiftc -swift-version 6 -parse-as-library -D COORDINATE_PROBE Fixture.swift StateProbe.swift CoordinateProbe.swift -o .work/fixture-coordinate
python3 coordinate_trials.py .work/chess-trial Chess 'White to Move' com.apple.Chess targeted drag type 451,502 451,487 453,462 454,432 454,398
```

Use disposable targets on the isolated desktop. Coordinates are points from the top left of the full WindowServer window, including its title bar. Adapt the example to the local window, resolution and board orientation. Start with matched initial target state for each arm. `targeted` brings up the owned continuity fixture first; use `type` for concurrent input and a separate `mark` trial for synthetic marked text. `native` (HID-tap control) and `targeted-front` require the target already foreground and do not run the continuity fixture. Native moves the real cursor and changes shared button state; never use it as a background fallback. Compare the visible effect in the window images against the native control, not just the API log or image hashes. See [Chess and Krita results](COMPATIBILITY.md#coordinate-only-holdouts-chess-and-krita).

### Owned AppKit tracking matrix

With the standard fixture and broker already built, run in an isolated GUI VM on the primary display:

```sh
xcrun swiftc -swift-version 6 -parse-as-library -D TRACKING_GATE Fixture.swift StateProbe.swift TrackingGate.swift -o .work/fixture-tracking
python3 tracking_trials.py .work/tracking-matrix
```

The matrix parks the real cursor during setup and may activate the owned app in control arms. Do not run it during real work. The receiver reports AppKit receipt and view callbacks separately, along with pre-event activation, key and pointer state. The synthesized tracking arm invokes the owned receiver's tracking handler; it is not an external tracking injection route. See [matrix results](COMPATIBILITY.md#owned-appkit-admission-matrix-and-stock-follow-up).

### Focus-record coordinate experiment

Build both probe fixtures as above. On an isolated desktop with disposable targets, run:

```sh
python3 focus_gate_trials.py .work/focus-full
python3 focus_gate_trials.py .work/focus-subsets --subsets
python3 focus_stock_trials.py .work/focus-freeform Freeform Untitled com.apple.freeform drag 454,389 470,405 492,423 519,442 542,460
```

The Freeform example assumes a disposable board with a rectangle centered at the first waypoint; adapt to your window. The owned setup parks the real pointer and the click arm can post a HID click to the owned foreground window. The stock arm changes receiver focus state experimentally, then captures the primed window before posting coordinates. These probes are separate from the broker. A post acknowledgment is not an effect; inspect the image and input traces separately.

```sh
python3 focus_mouse_trials.py .work/focus-mouse inside outside no-fields owned-click overlap handoff
python3 focus_mouse_trials.py .work/focus-mark overlap handoff --mode mark
python3 coordinate_broker_trials.py .work/coordinate-holdout Blender Untitled 660,489 660,459 660,434 660,410 660,384 660,356
```

Run serially in an isolated VM. The HID experiment intentionally moves the physical cursor and its handoff arm intentionally changes foreground ownership between owned apps. The broker holdout helper parks the cursor during setup; adapt its global parking point and window-local gesture path to a disposable scene with the Move gizmo selected. The broker itself never parks the pointer.

### Queried-pointer probes

The read-only getter and PID tap probes are separate from the broker. See [queried-pointer evidence](COMPATIBILITY.md#queried-pointer-backing-and-blender-trajectory) for the tested build and image-relative addresses.

```sh
xcrun clang -Wall -Wextra GetterTrace.m -framework AppKit -framework CoreGraphics -o .work/getter-trace
.work/getter-trace SLSCurrentInputPointerPosition SLSInputButtonState SLSGetCurrentCursorLocation \
  A+10f70b0 A+10f74d0 A+16d3380 A+16a2300 'A*69b215a8' 'A*69b21990' S+2bc4 S+e150 S+2fe304
xcrun swiftc -swift-version 6 MouseTap.swift -o .work/mouse-tap
.work/mouse-tap CHESS_PID 7
python3 focus_mouse_trials.py .work/getter-owned inside outside
python3 focus_stock_trials.py .work/getter-blender-left Blender Untitled org.blenderfoundation.blender drag 660,459 660,434 660,410 660,384 660,356 --minimal --pointer 610 489 --frames
```

Repeat the Blender arm in a fresh output directory with the same scene reset to Z=0 and pointer X=660 or 710. Frame capture changes cadence; this mode records each event and a following plain move, not another drag. Run the PID tap concurrently with a matched gesture in the disposable app; it requires existing Input Monitoring access.

For the two-drag Blender diagnostic, use the same waypoints with `--minimal --pointer 660 489 --diagnostic repeat` or `--diagnostic perturb` instead of `--frames`, and verify Z=0 before each arm. Only the perturbation arm moves the real cursor between synthetic drag samples. See [real-cursor borrowing](CURSOR-BORROWING.md) for the separate degraded experiment and [scoreboard mapping](COMPATIBILITY.md#scoreboard-mapping-across-processes) for the two-client read-only probe.

## Proxy integration boundary

Launch `.work/control JOURNAL_DIR`, write one UTF-8 JSON object per line to stdin, and read one result line per request. Reuse a private durable directory for the journal across restarts. `.work/control --windows` is a harness-only discovery helper. No proxy code is changed.

```json
{"target":{"pid":4242,"windowID":123},"operation":"inspect"}
{"target":{"pid":4242,"windowID":123},"operation":"click","id":"755e320a-cf5e-45fb-8916-09fa02e6ae7c","element":{"x":182,"y":206},"expect":{"element":{"name":"Counter"},"value":"1"}}
```

Selectors use exact AX identifier/title/description, AX role, or absolute Quartz global coordinates in points (not proxy pixels); supplied qualifiers are conjunctive. The selected element must be in the exact target window tree. The window match rejects ambiguous CG/AX geometry rather than using title alone; bounds-based identity is still a prototype heuristic. Use fresh scene information and no concurrent clients to one target. Other operations are `replaceText` with `text`, `selectText` with a UTF-16 `selection:{location,length}`, `increment`, `decrement`, and `scrollToVisible`. `editText` and `replaceSelectedText` require `text` and the already-selected UTF-16 range. The experimental `replaceRangeWithText` tests the provider's parameterized attribute without requiring an existing selection. Both range routes verify the complete AX text splice and are not atomic with preflight or fallbacks for one another.

`retargetInactive` is diagnostic: one AXMain write, AX window readback, and activation monitoring, with no key posting. `replaceDocumentText` (TextEdit) requires a text-area selector, `expectedText`, and replacement `text`. `renameFile` (Finder) requires an absolute `filePath` inside the represented window's folder and a new single-component name in `text`. The adapters require existing Automation permission. There is no raw-event or pasteboard fallback.

| Operation | Inputs and scope |
|---|---|
| `rightClick` | Window-local `element` in an inactive app. Optional exact `menuItem` requires an anchored `AXShownMenuUIElement` and continuity between `AXShowMenu` and `AXPress`. Use `expect` or an external oracle to establish the item's effect. |
| `pressMenuItem`, `newWindow` | Exact `menuItem` title. Resolves in the inactive app's menu bar; this is an app-wide command, not a promise to retarget its responder. `newWindow` independently observes a new WindowServer window for that process. |
| `shortcut` | `commandChar` and `commandModifiers` (AX mask: Shift 1, Option 2, Control 4, NoCommand 8; 0 means Command only). Direct menu command, not a key event. |
| `scroll` | `element` identifies a scroll area; `axis` is `vertical` (default) or `horizontal`. Use a numeric `value` within AX bounds (default 0–1) or a single `step` of 1 or -1, not both. |
| `moveWindow`, `resizeWindow` | Top-level `x` and `y`: screen position or width and height, respectively, in Quartz points. |
| `setControlValue` | Window-local slider/splitter selector and bounded numeric `value`. |

See [STATE-MODEL](STATE-MODEL.md) for gesture versus semantic requests. Unsupported gestures and literal input such as `hover`, `drag`, and `composeText` return `requiredReceiverState` and `virtualizedReceiverAvailable: false` without dispatching. `newTab` and `dialog` refuse for lack of a verified equivalent. Use an explicit semantic operation only when it is the desired result. Even an AX action can activate the app; `targetActivated` reports whether this was observed for an initially inactive target.

Research-only `coordinateHover` and `coordinateDrag` accept `points: [{x,y}, ...]` (2–24 window-local top-left points including the title bar), with a mutation ID. The route requires an inactive target, the real pointer already over the window, a stable human focus observation, no held shared left button, and capture/post permissions. It primes the target with `focus → key1`. It reports `focusRecordsSent` and `coordinateEventsSent` separately; priming can occur even when no gesture is sent. For this route `observed` means a completed sequence with changed window pixels relative to a stable primed-only baseline and no sampled interference, not a semantic effect or guaranteed native-equivalent behavior. Do not use it unattended or during real work.

Fields 4/5 follow successive rounded gesture waypoints in Quartz axes rather than the parked cursor. The pixel oracle freezes the exact intersection of three primed-only frames before dispatch and requires agreement between two post-gesture frames. At least 90% of the window must remain comparable, and a changed pixel must agree in both post frames on the frozen stable region. `stablePixels` and `comparedPixels` report coverage when those checks complete. Changes masked as unstable are unscorable; a stable pixel difference can still be unrelated to the intended effect.

For the generic route trials, run `python3 semantic.py .work/semantic-coteditor CotEditor` on an isolated desktop with the built broker and fixture. Supply `--source page` for a browser; use `Code --launcher /opt/homebrew/bin/code --new-window` as the arguments after the output path for VS Code.

For the human-side ablations, run `python3 continuity.py .work/continuity` with the standard broker and fixture builds and CotEditor, Safari and Chrome installed. Use an isolated desktop: the typing arm sends numbered synthetic HID events, gated to the owned foreground fixture, and the tested Chrome command can activate Chrome. The separate composition arm does not change input sources.

Run `python3 presentation.py .work/presentation` with existing Safari, Chrome and VS Code windows for the LaunchServices comparison. Run `python3 preview_holdout.py .work/preview-holdout` for the frozen-broker Preview geometry/drag comparison.

Run `python3 capture.py .work/capture-owned owned` to trace owned context and popup menus with listen-only event taps, `python3 capture.py .work/capture-safari safari` to trace the Safari context-menu route, and `python3 capture.py .work/capture-holdout holdout` for Calculator and Script Editor. For the presentation follow-up, build `xcrun swiftc -swift-version 6 -parse-as-library PresentationProbe.swift -o .work/presentation-probe`, leave Chrome and VS Code with existing normal windows, and run `python3 capture.py .work/capture-presentation presentation`. The Apple Events arm preflights authorization without prompting. Use an isolated desktop: the oracle synthesizes foreground typing into its own fixture; tested commands may capture that stream, activate the receiver, or leave a panel or window open.

Build the menu probe with `xcrun swiftc -swift-version 6 -parse-as-library -D ROUTING_PROBE Control.swift MenuProbe.swift -o .work/menu-probe`. Run `python3 route_trials.py .work/route-prediction prediction` for Grapher (one Untitled graph) and Font Book, `python3 route_trials.py .work/route-popup popup` for Safari and Grapher, and `python3 route_trials.py .work/route-dock dock` with existing Chrome, VS Code and Safari windows and their Dock items. The Dock arms open real menus and can interrupt the synthetic stream. No Services payload is sent.

For the launch boundary, build `xcrun clang -dynamiclib LoaderCanary.c -o .work/loader-canary.dylib` and `xcrun clang -D LOAD_CONTROL LoaderCanary.c -o .work/loader-control`. Compare a new direct child process with and without `DYLD_INSERT_LIBRARIES="$PWD/.work/loader-canary.dylib"`; the owned control emits a fixed stderr marker with the variable set. The TextMate comparison used `/Applications/TextMate.app/Contents/MacOS/TextMate`, captured stderr for two seconds and terminated only the fresh child. Do not set a session-wide launch environment or modify the target bundle.

`observed` means a requested AX effect changed from unsatisfied to satisfied, with no detected interruption during a bounded sample. `unknown` means dispatch may have happened; a proxy may verify from fresh pixels or an app-native observation, but must not resend the request or try a second route blindly. A mutation ID is claimed on disk before dispatch; a crash can leave it claimed before effect. `duplicate` is not a success receipt. `refused` means no dispatch; a refusal after the final focus gate may already have consumed the ID. `alreadySatisfied` indicates no operation was needed. `interference` conservatively reports a sampled difference or human-focus notification, not necessarily a proven responder loss; inspect `focusChanged` and `focusNotification` separately. Neither polling nor notifications prove the absence of all transient changes. The process cannot inspect another app's real IME composition; fixtures independently record their simulated marked-text lifetime.
