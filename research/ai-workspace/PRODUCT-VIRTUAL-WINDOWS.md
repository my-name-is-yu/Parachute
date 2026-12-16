# Virtual windows: first integration

## Display setup relocation follow-up

**Measured facts.** During one installed-picker attempt on macOS 26.6.2 (25G83), B's WindowServer frame shifted from `(830,110,640,540)` to `(60,110,640,540)`. Post-failure AXPosition agreed. Both sampled endpoints were on-screen on physical Space 1; A also remained at `(60,110,640,540)` on Space 1. Parachute remained frontmost; Chrome's successful AX focus reads still named B, with one intervening failed AX read. B never reached the destination Space in this attempt. No new physical exposure is established: B was already physically intersecting at both endpoints, and no synchronized pixel capture measured which window was visible. The IME gate failed (literal `ka` or no input), so this trial supplies no marked-text result.

**Conditions.** Two virtual screens already existed before the picker action. Parachute attempted to add a third, then reported a reconfiguration timeout. WindowServer logged `kCGSDisplayDidReconfigure2` reply timeouts including one for the fixture Chrome PID during the failed setup. The external observer recorded neither the CGDisplay callback nor the AppKit notification in this run, and its `NSScreen.screens` reads retained the pre-existing IDs. There were multi-second gaps between changed geometry records. The picker did not reach product auto-parking or register a new observer for this B.

**Inference.** Destination Space migration is not required for the shift: the display-setup attempt reproduced it without getting to V. The product timeout occurs before the deferred placement writes, so a later product AX position write is not needed to reproduce it either. The trace cannot distinguish Chrome/AppKit independently submitting a new frame from WindowServer applying a correction during topology changes. Compare a no-park display add/remove control, a warm-display park, and a matched AppKit peer that logs requested, constrained, and server-submitted frames. Chrome's own callback and submission need instrumented Chrome to attribute the choice precisely. Moving display creation to launch changes when the topology change occurs; it is not a demonstrated fix and could reposition live windows at launch. No product change.

**Unverified.** The exact key/main appearance sequence, composited exposure, timing at CGDisplay/AppKit callbacks, and whether a single clean warm display avoids the shift. See [the filtered A/B JSONL](evidence/chrome-display-setup.jsonl); unfiltered timeline, product runner output and WindowServer trace are under `~/.devin-files/parachute-virtual-windows/active-placement-tby8meek/` and `chrome-birth-run.log`. To use the standalone observer on a disposable Chrome PID, build with `swiftc -O research/ai-workspace/evidence/ChromeDisplayTimeline.swift -o "$TIMELINE"` and start `"$TIMELINE" "$CHROME_PID"` before triggering the picker. It reports changes, not a fixed-rate presentation sample.

## Product design

Use one controller owned by the existing camera app. It owns a shared, lazily created extended display and one record per parked window (AX element, CG window ID, original position and Space, optional preview). The camera displays, streams and menus continue to work independently. The Window Picker lists running windows, not apps. The user clicks the regular picker window to activate Parachute; manual parking requires that window to be key and Parachute to be foreground, including when display setup defers the move.

Two placement options are worth distinguishing. The earlier 1 px straddle left nearly all of the source on the physical display, where another window had to cover it. The inverse straddle (1 px on the physical display) can change the source's Space and interrupt composition. Neither is a safe product default. Instead, place the entire source on a separate display and verify its actual WindowServer rectangle. Refuse windows that cannot fit without resizing. This avoids dependence on the position or visibility of any human window, but cross-display placement can make the target key: it is not yet a never-steal operation.

An on-demand, nonactivating preview takes window-specific ScreenCaptureKit samples. Closing a preview stops Parachute's sampling but leaves the window parked. Continuous rendering while the preview is closed has not been verified. Restore moves the original window back; it never terminates the target. AX matching, permission checks and containment are required before claiming a window is parked. A periodic check reports invalid placement rather than repeatedly moving the user's windows. This cannot guarantee that changes to the display topology or a third-party app's own window movements never expose its window. Do not park sensitive material based on this prototype.

Input delivery and unmodified Skydive/Codex discovery are not part of the first integration. A preview is read-only; seeing its pixels does not mean a third-party client can independently act on the parked source. Native conditions and secure recovery still need testing on a real Mac.

## Current verification

After mode application returned, the dedicated display reported active but also main, mirrored and zero-sized, and was absent from the active-display list. After its CoreGraphics reconfiguration callback, it had a nonoverlapping 1280 × 720 rectangle, was present in the list and was neither main nor mirrored. Parachute now waits for that callback with a three-second timeout before moving any window.

In the VM, Chrome parking, opening a preview and restoring one window were observed through the menu. Three identically positioned windows did not all render: 12 ScreenCaptureKit samples per window gave 12, 1 and 1 distinct images. Staggering their positions on the dedicated display gave 12/12 unique images per window during one additional virtual-display add/remove sequence, with no main-display intersection in the samples. This doesn't guarantee non-exposure across all topology changes.

Full-display handoff is **not** never-steal: in a same-PID Chrome test A started composition, then parking B3 caused an observed blur and `compositionend か` before Return. No stock client ran in the VM. Use [実機テスト.md](実機テスト.md) and [virtual-windows-fixture.html](virtual-windows-fixture.html) for synthetic real-Mac checks.

### Park-time IME follow-up

- Staged Chrome AX moves (two usable trials, one setup timeout): at 25.08% and 49.05% virtual overlap, B stayed on Space 1, A retained AX focus, and the composition did not end. At 50.95%, B moved to Space 258 and became the AX-focused window; A's page logged blur and composition end before Return in both trials. This brackets a transition for this layout; it does not establish which event triggered the commit, AppKit key state inside Chrome, or that the majority threshold is universal.
- `SLSMoveWindow` and `CGSMoveWindow` each returned 0 at every step but left B's server rectangle unchanged (one trial each). A's IME survived, but neither method demonstrated a cross-display move. With 1 px left on the physical screen instead, B moved to the virtual Space, gained AX focus and A's composition ended (one trial). No park method from this series replaced the product path.
- In the same-PID AppKit/SwiftUI fixture, moving B so it emitted `didChangeScreen` without a measured occlusion/key notification preserved A's first responder, key status and marked text (3/3). Ordering B out produced an occlusion notification without a measured screen/key notification and also preserved A (3/3). This does not isolate Space reassignment, nor rule out Chrome handling the same notifications differently. TextEdit did not resolve the synthetic editor in two setup attempts; no new Safari, Finder or Electron park results were obtained.
- The in-app repeat could not reach parking: both the repo build and packaged app offered only `Allow Accessibility Access…`. No permissions were changed. Preview-closed freshness, moving A and switching Spaces remain unverified in the product.

The separate Chrome harness measured 22 samples over 10.91 s for a covered 0 px window, with only three distinct clock images and no marker change after a DOM click. With three covered 1 px windows while A composed Japanese, the harness measured 18–19 samples per window over roughly 11 s with unique clocks and marker changes in all three repetitions. The result shows that occlusion by A is compatible with fresh frames given 1 px on the virtual display; it does not distinguish display overlap from WindowServer visibility or establish the conditions for a fully parked window.

### Space reassignment follow-up

- In Chrome, `SLSMoveWindowsToManagedSpace` left B on Space 1 at the same rectangle both before and during A's Japanese composition (one trial each). `SLSAddWindowsToSpaces` also left B on Space 1 (one trial). These external calls did not establish the requested membership, so they do not test what would happen after a successful reassignment.
- In the fixture, calling the managed-Space move on B did change its Space, but also moved it to the virtual display and emitted `didChangeScreen` (two observations, not a Space-only control). Once A's marked text had settled, it retained its key window and composition through one controlled repetition. Adding the fixture's AppKit `canJoinAllSpaces` behavior before moving B still changed B's reported membership from Space 1 to the virtual Space (one trial).
- Creating a fixture window with AppKit's explicit screen initializer and ordering it front without making it key preserved A's key window, first responder and marked text in three controlled trials. This is an app-owned creation path, not a way to direct arbitrary apps' windows. No Chrome/Electron born-on-virtual path was established. The Chrome outer-edge test (mostly off all displays) stopped in setup twice, before moving the window.
- With the extended virtual display active, the Spaces probe reported separate Spaces with different current Space IDs. Neither the product nor the experiment configures a per-display shared-Space mode. Mirror and hidden/stage alternatives were not tested; mirroring would not meet the product's independent-display check.
- TextEdit now opens and resolves the synthetic documents using the ordinary app instance. A same-PID AX edit and a cross-app fixture action each reached B while A's sampled AX state was unchanged. Neither trial proved A's marked text survived: TextEdit did not expose `AXMarkedRange`, and Escape did not clear A's text. Finder, Safari and Electron cross-app setup did not reach the operation.
- The VM's fixed local install at `~/Applications/Parachute.app` uses the self-signed identity from `make install-local`. Removing the stale ad hoc Accessibility entry and adding the fixed copy in System Settings enabled parking. After accepting macOS's screen capture prompt, preview still worked after one same-build reinstall. The packaged build is still ad hoc signed.

### Previously selected Chrome: display intersection and the physical strip

On macOS 26.6.2 (25G83), a disposable Chrome 159 process hosted A and B. Each usable trial explicitly selected B, refocused A, and passed the existing five-attempt gate for fresh marked `か` before moving B. Readback was from WindowServer rectangles and Space IDs, the front PID, AX focused-window title, and page events. Chrome's native key window and first responder were not read directly.

| Placement | Observed result |
|---|---|
| Staged AX moves, left display, B at y=110 | At x=−160 and −314 (25.0% and 49.1% on virtual), B remained on the physical Space and A stayed marked. The next 12 px step to x=−326 (50.9%) moved B to the virtual Space and ended A's composition before Return, **2/2**. B's origin was already on virtual at the first step. |
| Matched AX moves, x=−326, y=470 | At the same x and width but clipped by the virtual display's lower edge, B stayed on the physical Space; A's Return committed `か`, **2/2**. Only 326 × 250 of B intersected virtual, versus 314 × 540 intersecting physical. A rule based only on x span or the display containing the origin cannot explain these results. |
| Command-modified title-bar drag ending at x=−326, y=470 | The drag reached the same rectangle and kept B on the physical Space, **2/2**, matching AX. A remained AX focused without early blur or composition end; Return was confirmed in only **1/2**. This does not establish equivalence to AX at the reassignment boundary. Drag attempts to the 1 px strip failed before dispatch at B selection. |
| AX, near half on virtual below, title bar still on physical | One usable trial kept B on the physical Space at y=925 and y=935 with no early blur/end; Return was not confirmed. The requested y=935 intersection was only 540 × 265 on virtual versus 640 × 265 on physical. This case does not independently isolate title-bar membership; the staged left-display case already shows the title bar's origin is insufficient. |
| AX, 1 px on the physical left edge | B went to the virtual Space and took AX focus; A blurred and ended composition before Return, **2/2**. Post-move SCWindow capture had 22 and 23 complete frames with distinct image hashes over roughly three seconds. A black shield covered all 540 strip pixels in each sampled crop; that does not establish how much of the unshielded crop came from B. |
| AX, 1 px on the top physical row (under the menu-bar region) | B went to the virtual Space and took AX focus; A blurred and ended composition before Return, **2/2**, repeated in two additional crop-control trials. SCWindow had 22–27 distinct complete frames per trial. In both controls the 640 strip pixels matched the capture taken after closing B; three nearby rows below the strip differed. A black shield covered all 640 strip pixels in each crop without changing B's sampled membership. This measures the sampled row, not an absence of transient exposure or proof of which layer covered it. |
| AX, requested 1 px at the Dock edge with virtual below | Chrome landed at y=1230, not y=1199, leaving **zero** physical overlap; Space and AX focus changed and A lost marked text **2/2**. SCWindow had 25 and 24 distinct complete frames. This was not a test of Dock coverage of a 1 px strip. |

The matching and clipped cases are consistent with comparing actual display intersections rather than coordinate spans. They do not establish a general comparator or tie-break. A post-move shield can mask sampled pixels but does not undo the Space change or restore A's IME. The staged path preserved A only up to the last same-Space step. The VM reported a zero notch inset; the top-row control is not a notch test.

Display add/remove did not reach the operation: four setup attempts timed out waiting for known B to become AX focused. Menu-bar auto-hide, fullscreen, and human Space switching with this strip were not exercised. The installed-build Space switch below is a different placement and does not fill that gap.

See [trial summary](evidence/key-history-strip.jsonl). Raw VM logs and crops are under `~/.devin-files/parachute-virtual-windows/` (`window-strip-loop-{second,third,fourth,topology}.log`; each log starts with its evidence directory). Build the shield, drag and SCWindow probe with `swiftc -parse-as-library -O research/ai-workspace/evidence/WindowStrip.swift -o window-strip`.

### Offscreen-majority placement

With the same disposable Chrome fixture and IME gate, requested display geometry was checked before moving B. A disconnected upper-left virtual display was normalized to corner contact at (−1280, −720). A requested 1 px horizontal offset from that corner was also normalized. An above-left display at (−1184, −720), sharing 96 px of edge with the physical display, held its requested origin.

| Requested placement, with A composing | Actual placement |
|---|---|
| Above-left virtual display, 640 × 540 B at (95, −537): 640 × 3 physical and a 1 × 537 virtual strip | AX returned success, but WindowServer reported (95, 30), entirely physical (**1 gated trial**). |
| Left virtual display offset down 8 px, B at (−1, −531): 639 × 9 physical and exactly 1 virtual pixel | AX returned success, but WindowServer reported (−1, 30): 639 × 540 physical and 1 × 540 virtual (**2 gated trials**). |

Both requests targeted more than 98% offscreen and landed at the physical visible frame's top. The three gated trials retained Space 1 and A's AX focus through both the placement and the relays, and Return committed `か` in A. This is not evidence for an offscreen-majority membership rule. The experiment does not identify whether Chrome, AppKit, or WindowServer imposed the clamp. The intended geometry never existed at readback, so there was no menu-bar strip to compare to a no-B crop.

The clamped windows produced 23, 27, and 23 distinct complete SCWindow frames. With A composing, coordinate AXPress refused to post on the above-left placement; it incremented B's DOM counter in both left-offset trials. SkyLight scroll advanced B by 160 px in all three. Moving A by (+32, +32) left B's frame and Space unchanged. In two post-commit minimize attempts on A, the AX setter returned success but minimized-state readback failed; B's geometry and Space did not change, and B gave 23 and 22 distinct complete frames. A's minimize/restore was not independently verified. No Space switch was attempted with the clamped placements; the measured physical display had only one Space. These controls were not run against an isolated window.

The zero-physical request targeted (−1823, −1) with the above-left virtual display, leaving exactly one virtual pixel and the rest outside all displays. No trial reached the position setter: the gated attempts stopped at B's AX window lookup or A's marked-text gate, and a fresh process failed to surface fixture A. An ABC-only placement control then timed out waiting for the virtual-display ready record; input-source restore also timed out, though a later query confirmed ABC. The Space behavior of the zero-physical placement remains unmeasured.

See [trial evidence](evidence/offscreen-majority.jsonl). The raw `offscreen-majority*.log` traces and the VM-only runner `window-strip-loop.py` are in `~/.devin-files/parachute-virtual-windows/`.

#### Targeted title-bar drag and clamp follow-up

The macOS 26.6.2 (25G83) VM did not get past the initial screen geometry query: the batch timed out at 10 s and a standalone `WindowStrip geometry` terminated on a 14 s watchdog without output. A small physical screenshot had succeeded before the batch and a later input-source query reported ABC. No Chrome trial started. There are zero usable trials for all three proposed drag-release endpoints (virtual, physical, and outside all displays) and for both bottom/side placement retries. Space membership, real cursor movement, A's IME and key state, B's live rendering, and physical exposure during these moves were not measured.

The static trace narrows down what to instrument:

- The prior AX probe writes `AXPosition`. In the VM's AppKit disassembly, `-[NSWindow(NSWindowAccessibility) accessibilitySetPositionAttribute:]` explicitly passes the frame through `constrainFrameRect:toScreen:` when enhanced accessibility UI is enabled (call at `0x18574AAF0`) and otherwise goes to `setFrame:display:` with the requested frame. AppKit's base constraint implementation has a menu-bar avoidance call and a separate visibility-adjustment branch (`0x184AE93B8`, `0x184AE9414`). The setter's success and WindowServer readback from the earlier loop do not reveal which branch ran, or whether the frame had already changed before it reached WindowServer.
- Chrome 159's [browser window](https://github.com/chromium/chromium/blob/159.0.8154.107/components/remote_cocoa/app_shim/browser_native_widget_window_mac.h) inherits [`NativeWidgetMacNSWindow`](https://github.com/chromium/chromium/blob/159.0.8154.107/components/remote_cocoa/app_shim/native_widget_mac_nswindow.mm#L491-L581). For a normal top-level window outside Chrome's custom move loop, its override delegates to AppKit. The move-loop override requires both the feature flag and an active bridge move loop. [That loop](https://github.com/chromium/chromium/blob/159.0.8154.107/components/remote_cocoa/app_shim/window_move_loop.mm#L149-L214) uses global `[NSEvent mouseLocation]` for drag deltas and treats up as an exit, not as a new frame position. Neither loop entry nor enhanced accessibility UI state was traced in the previous AX trials; Chrome's override is not established as the cause of the y=30 clamp.
- AppKit's `__NSWindowAllowedOnSpaceContainingMouseAndProposedFrame` reads the current input pointer and compares frame intersections with Space geometry, but the inspected call site is inside gated fullscreen restriction handling. This is not evidence for the rule on a normal Chrome title-bar drag or for an event's up location controlling the decision.

To distinguish an AppKit clamp from a WindowServer clamp, record the requested frame, the return from `constrainFrameRect:toScreen:` if invoked, the frame passed to the server, and the final CGWindowList readback in the same trial. Use a fixture-owned direct server move with readback as a separate control; the [earlier cross-process SLS/CGS control](../concurrent-window-control/RESULTS.md) returned success without moving B and therefore cannot serve as a bypass comparison.

The VM-only `targeted-title-drag-probes.patch` contains the compiled SkyLight/SLPS drag and physical marker capture probes; `window-strip-loop.py` adds the gated variants. The runner stopped before dispatch (`title-drag-main.log`); the patch is not needed by the product or the existing research harness.

#### Post-reboot targeted drag and offscreen placement

After the VM reboot, physical capture returned a 1600 × 1200 image in 6.38 s, the AppKit/Quartz geometry query completed in 10.84 s, and a separate query confirmed ABC. Each batch used one virtual display. The first batch repositioned that display only for the bottom and side controls. The final endpoint batch moved the event coordinates from the physical title bar to the point corresponding to 99.84% intended virtual overlap, then sent the last Command-drag and up both at the selected endpoint. The harness required B to have been AX focused and A to report fresh marked `か` before dispatch.

Both targeted paths (`SLEventPostToPid` and `SLPSPostEventRecordTo`) left B at (830, 110) in the sampled frames: **2/2** trials at each of the virtual, physical, and outside-all-displays endpoints. B remained on Space 1 and entirely on the physical display. The magenta marker stayed at 11,360 exposed pixels per sampled frame. A retained sampled AX focus and committed `か` on Return in all six trials; native key/first-responder state was not measured. The sampled Quartz cursor remained at (270, 325); the desktop-independent stream running across dispatch produced 25 distinct complete frames per trial. A successful send or record-post status does not establish that the native title-bar drag handler ran. **No targeted drag crossed the window-overlap threshold**, so these trials cannot say whether Space assignment follows area, the input pointer, or the release event location.

One IME-gated control using global HID posting at the same title-bar coordinates moved B to (−639, 110), transferred it to the virtual Space, and ended A's composition early. That verifies the grab point could move the window by a global event route, but the route changes more than release position and does not separate pointer location from overlap.

| AX placement, 640 × 540 B | Requested → readback | Actual exposure and result |
|---|---|---|
| Bottom, virtual origin (−1280, 1192) | (−1, 1197) → (−1, 1081), **2/2** | The physical strip grew from 639 × 3 to 639 × 119; the actual virtual intersection was 1 × 429. |
| Side, virtual origin (1600, 739) | (1597, 200) → (1597, 200), **2/2** | The requested 3 × 540 physical strip and 637 × 1 virtual strip both existed. **99.35%** of B was outside both displays. |

Both placements kept B on physical Space 1 in **2/2** trials each. A retained sampled AX focus and committed on Return in all four. SCWindow produced **25–26** distinct complete frames per capture. The side shield made all **1,620** pixels in the sampled physical strip black in both trials, compared with zero black pixels in either unshielded crop. The runner timed out waiting for B to disappear, so there is no matched no-B crop. This demonstrates mostly offscreen live rendering with a shielded physical edge, not zero physical overlap or compatibility with display/Space changes.

The bottom clamp is not the earlier push down to the menu-bar boundary: this time the origin moved **up by 116 px**. The side control rules out a blanket prohibition on mostly-offscreen windows. Runtime tracing of the constraint return and submitted frame was blocked: LLDB reported `Not allowed to attach to process`, and the kernel reported that the installed Chrome is hardened and lacks `get-task-allow`. The AX request and WindowServer readback are known; the two intermediate values and the layer that changed the bottom frame are not. System policy and the installed browser were left unchanged.

See [post-reboot trial evidence](evidence/targeted-title-drag-reboot.jsonl). The VM runner and raw logs are `window-strip-loop.py`, `title-drag-reboot.log`, and `title-drag-retry.log` under `~/.devin-files/parachute-virtual-windows/`.

#### Minimal side exposure and backdrop shield

The 1× VM used 640 × 540 previously selected Chrome B windows. Each placement started only after A reported fresh marked `か`. The overlap dimensions below are from WindowServer readback, not from the AX request.

| Placement | Requested → actual origin | Actual physical / virtual overlap | Result (two trials each) | Distinct complete SCWindow frames |
|---|---|---|---|---|
| 2 px side | (1598, 200) → unchanged | 2 × 540 / 638 × 1 | Stayed on Space 1; A committed on Return | 25, 25 |
| Equal area | (1560, 235) → unchanged | 40 × 540 / 600 × 36 | Stayed on Space 1; A committed on Return | 25, 24 |
| 1 px side | (1599, 200) → (1599, 769) | 1 × 431 / 639 × 540 | Moved to virtual Space 24; A blurred and composition ended early | 26, 25 |
| Zero physical side | (1600, 200) → (1600, 769) | 0 / 640 × 540 | Moved to virtual Space 24; A blurred and composition ended early | 26, 25 |
| Bottom corner | (1599, 1199) → (1599, 1230) | 0 / 1 × 540 | Moved to virtual Space 24; A blurred and composition ended early | 24, 25 |
| One virtual pixel control | (961, 200) → unchanged | 639 × 540 / 1 × 1 | Stayed on Space 1; A committed on Return | 25, 23 |

The smallest **physical area that stayed** in this batch was 1,080 px, not 2 px. Positive physical intersection was not sufficient in the final 1 px-side readbacks; area at least as large as virtual overlap is consistent with the sampled outcomes, but the clamp changes the geometry at the same time and the measurements do not establish a general assignment rule. The corner placement aimed for one physical pixel but landed with none. No trial reached a true 1 × 1 or 2 × 1 physical overlap. SCWindow stayed live with 1 × 1 virtual overlap when most of B was physical; that does not establish liveness with only 1 × 1 virtual overlap *and* negligible physical overlap.

Scroll advanced B by 160 px in both 2 px-side trials. AXPress incremented the fixture counter in both one-virtual-pixel controls, but was refused in both 2 px-side trials. The guarded Command-down Canvas and AXValue requests refused before dispatch in both placements (`no validated AX target`). This does not distinguish fixture-coordinate or AX lookup failure from a placement limitation. AX focus was sampled; Chrome native key and first-responder state were not independently measured.

The research-only `WindowStrip shield-excluding` panel is click-through and captures one backdrop image with B excluded before ordering itself front, so the capture cannot include the shield. It does not update with the background. In two 3 × 540 strip trials, all 1,620 bare pixels differed from the matched no-B crop (mean absolute sRGB channel error 81.77 and 81.42 of 255). With the shield, 542 pixels still differed in each trial (mean 4.80; peak 51). That is a large reduction, not an invisible strip. A cursor move over the shield and a separate AX move of A left B's sampled geometry and Space unchanged and A committed on Return in both trials.

Minimizing A after Return left B on Space 1 at (1597, 200), with 26 and 25 distinct complete SCWindow frames. Fullscreen A switched the active physical Space in both trials; B's membership stayed on Space 1 but its frame returned onscreen to (60, 110) and remained there on exit. The fullscreen samples had only 4 and 2 distinct hashes out of 18 complete frames each. In a separate two-trial batch after Return, adding a second virtual display while B was at (1597, 200) likewise brought B back to (60, 110) on Space 1, and removing the added display did not put B back. These samples do not identify whether Chrome or WindowServer repositioned B. An ordinary desktop-to-desktop switch was not tested; the physical display had only one desktop Space in this run.

In two IME-gated retries with three previously selected B windows, all three read back at (1597, 200) on Space 1, with no sampled AX focus loss or early composition end at the placement checkpoint. The concurrent SCWindow helpers emitted no ready or frame records before the watchdog; the trials did not reach Return. The cause of the capture timeout is unknown, and simultaneous live rendering remains unverified.

See [trial evidence](evidence/minimal-side-exposure.jsonl). Raw VM logs (`micro-side.log`, `micro-shield.log`, `micro-robustness.log`, `micro-triple-retry.log`) and crops are under `~/.devin-files/parachute-virtual-windows/`. The invisibility and robustness gates failed; no product integration, installed E2E, or ZIP rebuild was done.

#### Re-park on rescue, status-menu parking, and overlapping captures

**Three captures.** One observer reused a single ScreenCaptureKit window inventory, opened three desktop-independent streams sequentially with a 350 ms gap, and counted frames in the same three-second interval starting after all three streams were active. B windows shared one offset virtual display. Both IME-gated trials kept all three windows at the parked edge on Space 1 and A committed `か` only on Return. Complete-frame counts were 23/23/22 and 23/23/23; distinct hashes were 2/2/22 and 1/2/23. All streams delivered complete frames, but one occluded source produced only one hash in its trial; freshness was not demonstrated for that source. The previous multi-process watchdog timeout no longer reproduced with this combined startup strategy; the experiment did not isolate the effect of staggering from reusing one inventory/process.

**Rescue.** With A composing, fullscreen A returned B to (60, 110) on Space 1 in both runs. Two early AX retries per run returned success but did not hold the parked geometry after the fullscreen transition. With a second virtual display added, the observer first sampled B back at (60, 110); one AX write was sufficient to get it back to (1597, 200) by the next changed sample, 111 and 145 ms later. A retained sampled AX focus and committed on Return in all four trials. Physical marker capture detected no positive frames in these runs. A covered the fallback geometry, and marker sampling is not continuous; the readback times do not measure visible exposure.

The first observer's re-parks in both variants came from frame polling: it received no display callback, AppKit screen-parameter notification, or workspace active-Space notification during those samples. WindowServer did log a `kCGSDisplayDidReconfigure2` synchronous reply timeout for the fixture Chrome connection during display addition. This verifies WindowServer's display-notification path reached a client connection, not that Chrome's AppKit handler moved B or that WindowServer chose B's new frame. No in-process Chrome constraint return or submitted frame was observed.

With the observer running a Cocoa event loop, both display-add retries received Quartz begin/completion callbacks, AppKit screen-parameter changes, and workspace active-Space notifications while B was still parked. The last display-completion sample preceded the first displaced sample by 304 and 357 ms; the timer, not the callback, detected the displacement and restored the placement by the next changed sample (127 and 60 ms later). Fullscreen emitted workspace active-Space notifications but no Quartz/AppKit display-configuration notification in either retry; immediate AX writes during the transition again did not prevent fallback. A kept composing to Return in all four retries. Moving A left before composition to reduce occlusion still yielded zero positive magenta-marker frames; neither zero exposure nor its duration was established.

**Installed status menu.** In two usable trials, choosing previously selected Chrome B through **Parachute → Virtual Windows → Park a Window** put its 640 × 540 frame fully on the virtual display at (−1268, 44). A had fresh marked `か` before the menu opened. On each move WindowServer showed B join Space 98, resign key appearance as part of the Space move, and then receive active key and main appearance requests. B became AX focused; A blurred and ended composition before Return. After the menu closed and parking was confirmed, the first unretargeted HID key (`KeyC`) reached B, where it began Japanese composition. The installed cold path may defer the move until its display-ready callback; the warm path issues the AX write from the menu action. The trace did not independently instrument AppKit's menu-tracking boundary, so neither is proof that B was fully moved while the menu was still tracking.

After explicitly refocusing and re-gating A, all four fixture relays into the already parked B worked in both trials: AXPress incremented the counter, guarded Canvas down had Command and up did not, AXValue reached the DOM exactly despite an immediate AX readback mismatch, and scroll advanced 160 px. A kept sampled AX focus and committed on Return both times. B produced 22 distinct complete SCWindow frames in each post-relay capture. This distinguishes the focus transfer at the move from subsequent safe fixture relays; it does not make the menu flow safe. The earlier control also sent its next key to B but did not complete the full relay/Return check.

See [trial evidence](evidence/rescue-menu-capture.jsonl). The VM-only runner `window-strip-loop.py`, raw logs `stagger-triple.log`, `rescue-loop.log`, `rescue-runloop.log`, `menu-park-loop.log`, and `menu-park-retry.log`, and the menu captures are under `~/.devin-files/parachute-virtual-windows/`. No product code changed.

#### Chrome pool birth and tab transplant

Each trial gave source B a real key history, an unsaved field value, 84 px scroll, a live JS identity marker and an authenticated request against a local test endpoint. It then established fresh marked `か` in same-PID A before creating the pool. Both creation paths returned a 640 × 540 window at (1597, 200) in the first WindowServer geometry sample. The pool-only magenta marker registered **879 pixels** in physical-display samples in each of two measured trials per route. This is real exposure despite the edge placement. The first geometry sample does not rule out an earlier intermediate frame.

- **AppleScript `make new window with properties {bounds:…}`:** the new pool requested active key and main appearance, became AX focused, and ended A's composition **2/2**. It moved fully onto V, but was no longer never-key, so no tab move was attempted with this pool.
- **CDP `Target.createTarget` with `background:true` and explicit geometry:** the first readback matched the side edge; parking afterward landed at (1612, 783) on the virtual Space. No active key or main appearance request for either pool was observed from birth through parking, and A remained front/AX focused with marked text in both trials. This is a debug-profile experiment, not an external stock Chrome route.
- **AppleScript `move tab 1 of src to end of tabs of dst` into the parked CDP pool:** both calls exited successfully but returned `missing value`. The source lost all Space memberships, and the fixture B page was absent from the CDP inventory, even when looking by URL rather than by its original target ID. There was therefore no evidence of preserved scroll, form values or login in a transplanted tab and no relay was sent. A still committed on Return in both trials. Treat this command as destructive, not a successful move. The [matching Chrome 159 implementation](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/cocoa/applescript/window_applescript.mm) explains the observed removal: its tab removal hook closes the WebContents, while its insert hooks create a new tab rather than adopting the original WebContents. The exact Cocoa handler sequence and the destination's final tab inventory were not captured.

[Pool evidence](evidence/chrome-pool-transplant.jsonl).

#### Matched fullscreen comparison and delayed re-park

Previously selected Chrome B and an instrumented titled AppKit peer both started at (1597, 200), 640 × 540, on Space 1. In both same-app fullscreen trials (Chrome A went fullscreen), B returned to (60, 110) on Space 1, but the AppKit peer stayed at the edge without a recorded constraint or frame setter. A fresh AX lookup during fullscreen did not expose B in the earlier, unmatched comparison. Retaining B's pre-transition AX element allowed a successful write after Chrome fullscreen settled: both readbacks returned to (1597, 200) while fullscreen was still active. Exiting fullscreen moved B back to (60, 110); another delayed write restored the edge both times. A kept sampled focus and committed only on Return. The final one-window capture yielded 29 and 27 distinct complete frames.

When the AppKit fixture's other window entered fullscreen, the reverse held in **three** geometry-matched trials: Chrome B stayed at the edge while the AppKit peer moved to (830, 110). The peer's first recorded constraint call was already given the fallback frame and returned it unchanged, then its frame setter applied that same frame. AppKit becoming frontmost blurred A and ended its composition in all three trials. Setup timeouts before fullscreen are listed separately.

This comparison rules out an unconditional rescue of every window at that geometry on the Space change, and a Chrome-only explanation for all fallback behavior. The instrumented peer's frame correction was not produced by its observed `constrainFrameRect` return. The comparison does not identify who first chose the fallback frame: the peer was not given Chrome B's key history, its app-internal submission to WindowServer was not traced, and Chrome's own constraint and setter remain uninstrumented. Delayed AX re-park is recovery, not prevention.

See [fullscreen evidence](evidence/fullscreen-peer.jsonl). `evidence/FullscreenPeer.swift` records the comparator's constraints, frame setters and notifications. Raw logs and the VM-only runner are in `~/.devin-files/parachute-virtual-windows/`. No product code changed.

#### AppKit constraint and the bottom-right corner

A 640 × 540 titled AppKit peer with a 32 pt title band was moved by AX. With enhanced UI read back as off, the first `constrainFrameRect` return for each request below matched the later WindowServer frame. The first call had no explicit screen argument; follow-up calls sometimes named the selected screen and its visible frame.

| Placement request | AppKit constraint → WindowServer readback |
|---|---|
| Above P, (60, −531) | (60, 30), the top of P's visible frame |
| At P's bottom, (830, 1197) | (830, 1090), leaving the title band above the Dock-side edge |
| Title 5 pt below the top of V, (1605, 744) | (1605, 769), the top of V's visible frame |
| Title already within V's visible frame, (1605, 780) | Unchanged, even though the window had no physical intersection |
| 2 × 2 physical corner with V to the right ending at y=1200 | (1598, 1168): 32 pt of title band fit vertically; that is **2 × 32 physical / 638 × 32 virtual**, not the requested corner |
| 2 × 2 physical corner with V below P | (1598, 1230): **0 physical / 2 × 540 virtual** |

Thus the peer can satisfy the title constraint on **V**, not just on the main screen. A single pixel of title-bar intersection is not sufficient, and the peer's title need not all fit horizontally. The observations support a vertical title-band fit against the selected screen's boundaries/visible frame, not a universal formula for choosing that screen or constraining every window type. The enhanced-on control added animation and some different final coordinates; status from setting the attribute was `−25208` even when it read back as requested. The direct comparison above is from the off path.

The proposed detached origin for V, (2237, 479), would have placed one virtual pixel in the 2 × 2 physical-corner candidate's title band. The VM normalized V to (1600, 480) instead. With these two edge-adjacent displays, a 640 × 540 window originating within 2 px of P's bottom-right corner necessarily has at least 638 px of horizontal overlap with a right-hand V if it intersects it, or at least 538 px of vertical overlap with a lower V. A positive V intersection smaller than four pixels was therefore not achievable by these connected arrangements. See [AppKit constraint evidence](evidence/corner-appkit-clamp.jsonl).

Previously-key Chrome B received the same (1598, 1198) AX request after A had marked `か` in two usable trials per topology:

| V origin | Actual B overlap (P / V) | Space / A / B |
|---|---|---|
| (1600, 480) | 2 × 41 / 638 × 41 | B moved to V; A blurred and ended composition before Return in both trials. SCWindow produced 28 and 25 distinct complete frames. |
| (1600, 0) | 2 × 119 / 0 | B stayed on Space 1; A committed on Return in both trials. SCWindow produced 20 and 26 distinct complete frames. |

The 2 × 2 corner crop differed from the before-move control (B absent at the sampled corner) by 0/4 pixels in each V-adjacent trial and 4/4 in each zero-V trial. This is a comparison of the original requested crop, **not** the whole clamped strip or exposure over time. Relays were skipped after A blurred. In the zero-V control SkyLight scroll moved B by 160 px in both trials; approved Command-down Canvas and exact DOM AXValue each worked once and were refused before dispatch in the other trial. Coordinate AXPress was refused twice. These outcomes do not validate the unrealized corner placement. See [Chrome corner evidence](evidence/corner-chrome.jsonl).

#### Fullscreen recovery triggered by active-Space changes

The research helper's `space-settled` mode arms on each workspace active-Space notification. It waits at least 850 ms from the notification and 300 ms with no sampled frame change before writing; it can retry once in a 3 s observation window and checks settled readback. The same path runs for entry and exit; screen-parameter callbacks only log in this mode.

In the first two IME-gated pairs, each entry and exit moved B back to (60, 110), and one AX write restored (1597, 200) in each direction. The AX writes began 0.90–1.20 s after notification receipt, and settled readback followed the writes by 0.40–0.61 s. The first pair held its parked frame at both recovery deadlines, and A retained sampled AX focus and committed `か` on Return. The second pair had settled readbacks for both directions, but the observer stopped before the exit deadline record, so the harness did not confirm Return. It did not measure physical pixel exposure during either pair.

A follow-up gave the observer 18 s rather than 12 s for the pair. None of those attempts produced a second complete pair: one timed out before the observer's ready record, one failed seed readback, and one did not get marked `か`. These were setup failures, not observed re-park failures. See [fullscreen recovery evidence](evidence/fullscreen-space-recovery.jsonl). No product parking code changed.

### Installed build: three parked windows and a physical Space switch

On the VM, park the three Chrome fixture windows from the app menu before entering Japanese text in same-PID A. Move A using the existing AX position probe, then switch the physical desktop from Space 1 to Space 386 and back using Mission Control or Control–Right/Left. Keep the previews closed, sample the three B windows with `VirtualWindowProbe.swift`, and restore each from the menu.

- A moved from (250, 300) to (430, 320) after composition began in all three trials. Its fixture emitted no blur or composition end during the move. All three switches away emitted blur and `compositionend か` in A, without Return. Thus the complete IME criterion was 0/3 even though composition started after parking. The switch itself loses A's focus; this test did not compare a no-parking Space switch.
- Each B produced 12 distinct image hashes in 12 samples in every trial (108 total, no main-display intersection). In trials 2–3 the probe ran across the switch, and all B windows remained on dedicated Space 373 on Desktop 2. In trial 1, capture was sampled before the switch and after returning, not across the transition. Samples do not rule out exposure between samples.
- All three parked windows returned to Space 1 in all three trials. Trial 1's initial rectangle snapshot preceded Chrome resetting B3's geometry before it was parked, so B3's exact pre-park rectangle is inconclusive there. In trials 2–3 all six corresponding before/after rectangles matched.

### Third-party placement and AX follow-up

- A Chrome `target=_blank` AXPress on a fully parked B opened a tab in B's existing WindowServer window, on the virtual display, and A blurred and committed. B was the most recently parked window, but A was still frontmost in the measured Chrome window order before the operation, so this does not test a last-ordered B as an independent placement variable.
- Chrome's New Window shortcut created a new WindowServer window at (60, 120) on the physical display, focused the new window in AX, and ended A's composition. The cursor was measured over the virtual display before the shortcut, but Parachute returned it to the physical display by the post-operation sample. The menu-bar display was not changed, and the cursor's position at creation is unknown. A physical-cursor control created a window at the same position, without composition.
- Starting Chrome with synthetic `browser.window_placement` preferences created a window at the exact requested virtual bounds (-1250, 70, 630, 535) without a post-creation move, once. The startup window was still titled `Untitled` at the sample. The composition-controlled repetition stopped before launch: initial AX resolution failed, and retries could not bring A's Chrome process to the foreground. This is a Chrome profile startup observation, not an existing-session or focus-safe solution. TextEdit autosave placement was not tested.
- With an AppKit/SwiftUI fixture as A, Finder's background AX close button closed the synthetic B folder window in 3/3 usable trials; A stayed key, first responder, and marked until Return. Waiting for the Finder AX window after opening it was necessary; one immediate lookup was too early. Safari's background toolbar Reload reached the synthetic page twice with A still key and marked; one separate setup timed out waiting for the page. Safari's same-PID web link operation remains unverified.
- The existing Electron same-PID same-tab link case reached B and A composed until Return once. It recorded one `AXFocusedUIElementChanged` notification even though the sampled AX window focus and order did not change. This is not a strict no-focus-change pass, and the result does not close the cross-app setup issue.

### Unparked Space-switch control and direct launch

With Parachute stopped, only the physical display active, and a fresh Chrome A running the same Japanese composition fixture, the Desktop 1 → Desktop 2 shortcut caused A to emit `blur` and `compositionend か` before Return in **3/3** trials. All three entered the switch with an observed `compositionupdate か` and returned to Space 1. Three preliminary switches in Mission Control did not start composition and are excluded. The measured IME commit on this human-initiated Space switch is normal without Parachute; it is not evidence of a parking failure. This does not clear the separate park-time IME break.

| Launch or action while A is composing | New document window / placement | Frontmost PID and AX focus | A's composition |
|---|---|---|---|
| New disposable Chrome instance, `open -gn -a "Google Chrome" --args …`, with `browser.window_placement` seeded | **3/3** first samples of the browser window at (-1250, 70, 630, 535), no subsequent move. An additional untitled/nameless CG surface also appeared at x=0 in each run; its visibility wasn't checked. | All three instances became frontmost and reported the new B window as AX focused. | **0/3** preserved; blur and commit before Return in all three. |
| Existing Chrome process, `--new-window` with the same disposable profile | **1/1** new physical-display browser window | Same PID stayed frontmost, but AX focus moved from A to B. | **0/1**, blur and commit before Return. |
| Running Finder and TextEdit, `open -g -a` with a synthetic folder/document | **1/1** each new window on the physical display | A stayed frontmost and AX focused; the background app reported the new window as its own AX focus. | **1/1** each preserved until Return. |
| Safari, `open -g -a` with the local fixture URL | Cold launch: **1/1** new window on the physical display. Warm open: **0/1** new CG window. | A stayed frontmost and AX focused in both; Safari reported its own focused window. | **2/2** preserved until Return. |
| Running Finder, `NSWorkspace.open` with `activates = false`, after setting an unposted event's location on the virtual display | **1/1** new window on the physical display | A stayed frontmost; Finder reported the new folder as its AX focus. The new event location was (-800, 300), but the system pointer remained (500, 531). | **1/1** preserved until Return. |
| AXPress on `target=_blank` in the only browser window of a separate disposable Chrome process on the virtual display | **0/1** new CG windows; existing ID 12812 stayed at the same virtual bounds and changed from B3 to C. | Agent PID became frontmost; its AX-focused title changed from B3 to C in the same window. | **0/1**, blur and commit before Return. |

The single-window tab test makes B the only candidate in the target process's browser-window order, not the frontmost window across the logged-in session. Two earlier setup attempts did not establish that precondition and are excluded. Front PID and AX-focused windows were sampled separately from CG window IDs and DOM composition; these do not directly report the third-party apps' AppKit key-window or first-responder state and do not rule out transient changes between samples.

The public `NSWorkspace.OpenConfiguration` and `open` options on this SDK have no display target. `CGWarpMouseCursorPosition` is eventless but moves the actual global cursor; setting the location of an unposted event does not change the system cursor or establish per-app placement. No CGEvent-less per-app pointer override was demonstrated. Cold TextEdit/Finder, TextEdit/Safari/Finder saved-state seeding, and Safari's last-window AX link were not tested; the running-app probes did not quit or rewrite state for the existing Finder or TextEdit sessions.

No path both created a virtual-display window without moving it and preserved A's composition in at least two of three trials. There was no change to the product menu or ZIP. Raw synthetic fixture logs, launch samples, and the one-Desktop cleanup screenshot are in `~/.devin-files/parachute-virtual-windows/direct-control-ys3aby44/`.

### Cross-app parking, AX creation, and Chrome activation controls

On macOS 26.6.2, the installed, locally signed Parachute parked Safari **1/1**, Finder **1/1**, and TextEdit **2/2** usable times while the separate SwiftUI fixture A was composing. The target window reached the virtual display, and A still reported the same key-window number, first responder, frontmost PID, and marked text before its own Return. In the logged second TextEdit run, all 361 samples in the interval retained this state. Extra attempts hit menu targeting, Safari resetting to an oversized startup rectangle, or A not entering marked composition; they do not count as passes. This establishes that the previously observed same-PID Chrome break is not inevitable when parking across apps. It does not establish that sharing a PID is the only trigger: A and the target apps also differed across experiments.

A disposable external probe registered `kAXWindowCreatedNotification` per target PID and attempted an AX move to an existing virtual display from the callback. A ScreenCaptureKit stream requested a 60 Hz minimum frame interval on the main display. The counts below are complete delivered frames OCR-scanned for the synthetic marker, not complete presentation coverage or a guarantee against unlabeled window chrome. The VM printed `IOServiceMatchingfailed for: AppleM2ScalerParavirtDriver` during capture; the stream delivered samples, but effective cadence was below the request.

| New window via `open -g` | Callback and placement | Main-display marker frames |
|---|---|---|
| Finder folder | Named at notification; AX move succeeded, virtual final frame | 0/55 |
| TextEdit document | Named at notification; AX move succeeded, virtual final frame | 0/43 |
| Safari local HTML, title-matched probe | Notified as `Untitled`; marker guard skipped move; physical final frame | 12/22 |
| Safari local HTML, synthetic-only `Untitled` retry | `SLSSetWindowAlpha(0)`, AX resize and move, then alpha restore all returned 0; virtual final frame | 0/20 |

Chrome A's frontmost PID did not change in the sampled final states. A confirmed the Finder/TextEdit pair's one tracked composition after both opens, but the per-operation AX check failed and there was no separate TextEdit composition; neither Safari stream run had a verified IME precondition. A production watcher would need to distinguish newly created documents from save panels, sheets, and unrelated windows even when reported as `Untitled`. Save panels were not tested. The Safari retry changed both startup eligibility and alpha/resize from the baseline, so the observed zero cannot be attributed to alpha. No capture route reached the integration gate.

With a disposable, loopback-debugged Chrome profile, `Target.createTarget(newWindow: true, background: true)` followed by `Browser.setWindowBounds` created a same-PID browser window on physical bounds (430, 320, 630, 535), then moved it to the virtual display. In **2/2 usable repetitions**, A stayed AX focused with no DOM blur or composition end before its own Return. One extra invocation lacked a valid composition precondition. This distinguishes the combined background creation/move path from foreground creation: Chrome can create another window in the same PID without necessarily committing A. It is neither born on the virtual display nor an app-independent path.

A Meta-modified CDP mouse click delivered to the synthetic link in the already parked B produced a C tab in **1/1** trial, but also focused B in AX and committed A. The PID did not change. This did not deliver a non-activating click, so it cannot answer whether a truly non-activating tab would preserve composition. Chrome AX snapshots and DOM events do not directly report its AppKit key-window state.

No product code changed or ZIP was rebuilt. Evidence: `~/.devin-files/parachute-virtual-windows/cross-park-laqd26lb/`.

### In-app window creation observer

The installed build now observes window creation for processes with a contained parked window. It matches the Accessibility element to its WindowServer window ID, skips nonstandard or modal windows, and attempts to hide, fit, move, and reveal an eligible window. The existing manual parking move sets only `AXPosition`; it does not raise the window or set its main/focused state.

In an initial installed-build smoke check, a new TextEdit document appeared on the virtual display and returned to physical geometry on Parachute quit. A new Finder window initially reported empty WindowServer bounds and eventually appeared on the physical display. To handle early creation notifications, the current build retries identity and frame validation for up to four 25 ms intervals. That retry has not been verified in-app. The Safari open request reused its existing window, so it did not exercise the observer. These checks did not measure physical exposure frames or establish IME preservation. The save-panel check and controlled five-mechanism Chrome comparison remain open.

Evidence: `~/.devin-files/parachute-virtual-windows/auto-product-xurcp2go/`.

### Post-reboot validation of the installed app

Before reboot, the current build and a pre-observer build both stalled in AppKit/SkyLight initialization, before constructing the workspace. A separate window-list probe also stalled in SkyLight. After reboot, the installed `--self-test` returned exit 0 and printed `Dual display test: PASS` in all three runs, with no source change. This does not identify what originally degraded the graphics session.

With one window of the target app already parked, trigger creation in that app while the separate native IME fixture A has marked text. Exposure counts are physical-display frames whose OCR contains the marker, out of the delivered complete frames scanned. The VM still reports `IOServiceMatchingfailed for: AppleM2ScalerParavirtDriver`; samples are not continuous presentation coverage, and even zero marker frames do not rule out window chrome or missed flashes.

| Target | Placement and physical marker frames (trials 1, 2) | A's front PID / key window, marked text and first responder |
|---|---|---|
| Finder via background folder open | 2/2 new folder IDs (654, 655) parked with retry-enabled build; 0/63, 0/64 | 1346 / 486 unchanged, marked and first responder in both |
| TextEdit via background document open | 2/2 new document IDs (696, 697) parked; 0/63, 0/64 | 1346 / 486 unchanged, marked and first responder in both |
| Safari via AX `File → New Window` | 2/2 new IDs (1152, 1154) parked; 2/60, 0/58 using the Start Page's Favorites label | 3296 / 981 unchanged, marked and first responder in both |
| Native save panel attached to an already parked parent | 2/2 actual `NSSavePanel` sheets, new IDs (1116, 1120), already on virtual bounds (-1168, 169, 370, 182) at first observation; 0/65, 0/67 using Save As | 3296 / 981 unchanged, marked and first responder in both |

The save result demonstrates sheet placement with a parked parent, not independent auto-parking of a modal window (the product filters these out). Earlier TextEdit save commands produced no observable sheet and are not counted. A Safari control without any parked Safari window in the workspace left both newly created windows on the physical display, even though OCR detected no Favorites label in those captures. This also shows why an OCR zero cannot prove concealment. The forced-new parked-session trials above used a distinct WindowServer ID per action and show residual exposure.

### Same-PID Chrome: park an existing normal window

Chrome 159.0.8154.59, disposable profile on the VM. Before each usable trial, A was AX focused with observed `compositionupdate か`, B was the existing unfocused window on physical Space 1, and both shared the same frontmost PID. For the trials that moved B, its final bounds were inside the virtual display and B changed Spaces; A stayed on Space 1. No usable trial changed the frontmost PID.

| Mechanism | B moved and changed Spaces | B became AX focused | A's DOM blurred before Return | A committed before Return |
|---|---:|---:|---:|---:|
| AX position only | 2/2 | 2/2 | 2/2 | 2/2 |
| AX size then position | 2/2 | 2/2 | 2/2 | 2/2 |
| CDP `Browser.setWindowBounds` | 2/2 | 2/2 | 2/2 | 2/2 |
| Alpha zero → `SLSMoveWindow` → reveal | 0/2 | 0/2 | 0/2 | 0/2 |
| AX minimize → AX position → AX unminimize | 2/2 | 2/2 | 2/2 | 2/2 |

Chrome's internal AppKit key state was not directly observable. The SLS calls returned success codes, but B's frame and Space remained unchanged; A's marked text committed only on intentional Return, so this is not a parking success. Setup failures with no observed composition are excluded. The minimize sequence was sampled as a whole; it does not identify which of its calls caused the focus change.

The tested Chromium version's `NativeWidgetNSWindowBridge::SetBounds` calls AppKit `setFrame:display:animate:` without AX and conditionally reactivates an already-key window after crossing displays into an inactive Space. The branch's execution was not observed. The existing-window CDP result rules out an AX call as necessary for this symptom in the tested arrangement, but it does not establish whether Space, display change, or prior window ordering caused the focus change. The prior background-created CDP window preserved A in 2/2 under a different creation history. No non-AX mechanism safely parked this existing B, so there was no successful primitive to port to arbitrary apps.

Evidence: `~/.devin-files/parachute-virtual-windows/post-reboot.yFUzgK/` and the sibling `post-reboot-self-test-{1,2,3}.log` files.

### Space sentinel, outer edge, and earlier Safari hiding

- **Sentinel, 1 trial:** A, the moving window, and the sentinel shared Chrome PID 4156. Before the move, A and the moving window were on Space 1 and the sentinel was already on virtual Space 60. The moving window joined Space 60, A blurred and committed `か` before Return, and the **sentinel**, not the moving window, was AX focused afterward. The hypothesis that only the first window entering that Space causes the break failed in this arrangement.
- **Outer edge, 1 usable trial:** Of B's 700 × 520 rectangle, 175 × 520 (25%) intersected the virtual display, 0 intersected the physical display, and 75% lay off all displays. AX achieved the requested rectangle at (-1805, 80), but B still moved from Space 1 to 62 and became AX focused. A blurred and committed `か` before Return. This rejects a requirement for majority overlap of the *whole window* in the tested placement, not every possible display arrangement. Zero physical overlap is a final geometry observation, not a measurement of transition exposure. The first attempt did not establish composition. No freshness run or physical screen capture was performed after the Space/IME criterion failed.
- **Chrome notification trace, same outer-edge trial:** Both AX focus notification registrations succeeded. The trace delivered `AXFocusedWindowChanged` identifying B, then focused-element notifications. The DOM blur and composition-end records arrived about 68 ms before the AX window notification. Those are receipt times on separate paths, not the order in which the underlying events occurred. The notification does not identify who initiated the focus transition or prove AppKit key state. The sentinel result shows that the moved window itself need not gain AX focus for A to lose composition; the reason Chrome differs from the native fixture remains unresolved.
- **Safari earlier hide, 1 usable trial:** A temporary build hid the identified new window after the session/PID/layer checks and before AX frame validation, then used the existing parking path. The log confirms early hide for window 1451. It reached virtual Space 70 at (-1236, 68, 670, 535); A stayed marked, first responder, and front/key at PID 4446 / window 1296. The main-display capture still detected the Favorites marker in **4/64** frames (prior build: 2/60 and 0/58). A setup attempt without a successfully parked seed left its new window on the physical display and is excluded. This experiment does not show an improvement, so the temporary change was not shipped. Faster polling was not tested.

The sentinel and edge runs stopped at the first usable failure, and the Safari experiment stopped at the first usable exposure. Evidence: `sentinel-results.jsonl`, `edge-results.jsonl`, `edge-followup/notice-2.jsonl`, and `safari-early/` under the post-reboot evidence directory above.

### Same-app controls and active display trace

On macOS 26.6.2 with separate Spaces enabled, AX-positioned B from the physical display to an isolated virtual display in each of the completed moves. The front PID did not change. AX window focus is not a direct measurement of AppKit key-window state.

| App | B joined virtual Space | A remained AX focused | Verified marked text survived until Return |
|---|---:|---:|---:|
| Google Chrome 159.0.8154.59 | 2/2 | 0/2 | 0/2: DOM blur and commit before Return |
| Electron 45.7.0 / Chromium 156.0.8078.129 | 2/2 | 2/2 | 2/2: observed `compositionupdate か` before the move, no blur or end during it, and `compositionend か` only after Return |
| TextEdit, two synthetic documents | 2/2 | 2/2 | Not measured; placement/focus controls only |
| Finder, two synthetic folders | 2/2 | 2/2 | Not measured; placement/focus controls only |
| Safari, two windows with the local fixture | 0 usable | Unknown | Both attempts delivered plain key/input events instead of marked composition; stopped before moving B |

Electron is a counterexample to the claim that moving a same-PID window to another Space necessarily commits IME across macOS or all Chromium-based apps. The test does not isolate Chrome-specific code from the different versions, app-owned window classes, and configuration.

In both Chrome moves, physical display 1 remained on current Space 1 and virtual display 24 remained on current Space 78; B's membership changed from 1 to 78. The SkyLight active menu-bar display UUID and the observer's `NSScreen.main` moved from display 1 to display 24 in the same polling interval as the membership change; `CGMainDisplayID()` remained 1. The observer did not receive `NSWorkspace.activeSpaceDidChangeNotification` during either move. This is a change in active display, not a switch of either display's current Desktop. Attributed WindowServer logs show B (hex ID `64a`) joining Space 78 and `resigning key appearance for space` within the same `MoveWindowOnMatchingDisplayChangedSeed` operation in both trials. In the first trial the operation also changed Space 78's front connection to the moving connection. WindowManager logged the resulting membership in the first trial. Electron's two parking moves logged the same SkyLight migration operation for its B (`684`) without the adjacent key-appearance resignation. No matching Dock action was found. This identifies where the observed Space bookkeeping and key-appearance update happened, not who requested display activation or who selected the new AppKit key window.

In tagged Chromium 159.0.8154.59, `ViewsNSWindowDelegate` dispatches active-Space and occlusion notifications to `OnSpaceActivationMayHaveChanged`, which orders deferred children for windows on the active Space and informs the host about visibility. Its screen/backing callback and the bridge's display-metrics callback update display data and compositor surface; their immediate bodies do not make a top-level window key. The CDP AppKit frame path only explicitly activates that very window if it is already key, off the active Space, and changed screens. This does not by itself explain the AX-position-only trace or the already-parked sentinel gaining focus. `NativeWidgetMacNSWindow::orderFrontKeepWindowKeyState` does temporarily suppress key eligibility around an order-front that would switch Spaces; its workspace observer clears that guard. There is no evidence this path ran in these trials.

Raw traces, controls, and tagged source excerpts: `space-focus/` under the post-reboot evidence directory.

### Shared Spaces and virtual display controls

The shared-Spaces diagnostic set `com.apple.spaces spans-displays=true` and restarted `loginwindow`; AppKit reported `screensHaveSeparateSpaces=false` after reconnecting. In **2/2** same-PID Chrome trials, AX moved B from (770, 110) to (-1205, 80), fully inside the extended virtual display. A and B stayed on the single Space 1, the menu-bar display identifier stayed `Main`, the observer's AppKit main screen stayed physical display 1, and A remained AX focused. Each trial observed marked `か` before moving B, no blur or composition end during the move, and `compositionend か` only after intentional Return. Chrome's internal key-window state was not directly measured. The preference was restored to explicit `false` as requested; a second loginwindow restart restored `screensHaveSeparateSpaces=true`.

This establishes that the Chrome IME break is not necessary for a geometric move onto an extended display. Shared Spaces removed both membership reassignment and the observed active-menu-bar switch, so this comparison does not isolate which is causal. It is not a product workaround: it changes the human's global Spaces setting and needs re-login.

With separate Spaces restored, Chrome committed early on the first fully contained move in each controlled configuration: virtual display directly **right** of the physical display (Space 1 → 14), directly **below** it (1 → 16), and **CGVirtualDisplaySettings.isReference=true** (1 → 28). In each case the menu-bar identifier moved to the virtual display and B became AX focused without changing frontmost PID. The below arrangement produced a sample with B already on its virtual Space and the observer's AppKit main screen already virtual, while the menu-bar identifier still read physical; this does not establish ordering of the underlying events. The runtime settings selectors exposed no direct menu-bar toggle. Actual mirroring was not tried because a mirrored display is not an isolated extended destination.

A **TextEdit sentinel** was made frontmost and AX focused on virtual Space 32 before launching Chrome. The sentinel stayed on 32 throughout, but WindowServer logged a change of Space 32's front connection to the same connection that subsequently moved B, about three seconds before B joined. In that one move, B joined 32 and became AX focused, the active menu bar moved to the virtual display, and A committed early. Seeding the Space with another app's focused window did not prevent the break; the stronger condition of keeping that app's connection frontmost until B joined was not achieved. The standalone AppKit sentinel did not become key and did not reach a parking trial.

Safari and TextEdit each had two attempts and no usable marked-text move. Safari's first attempt stopped when AX focus setup failed; in the second, an actual click on the local HTML input and a verified Japanese input source still produced ordinary key events, without `compositionupdate`. TextEdit's first probe stopped before typing; in the second, the AX text area exposed `か` and a selection range but not `AXMarkedRange` during polling. Plain text value does not distinguish marked from committed text, so the move was not issued. Neither app is classified for IME preservation by these runs.

Evidence in the same `space-focus/` directory: `RESUME-SPACES.md`, `chrome-shared-results.jsonl`, `shared-bz_8ocxv/`, `session-right.jsonl`, `session-below.jsonl`, `final-reference.jsonl`, `stock-sentinel-0nq0t4xb/`, and `marked-*.jsonl`.

### Shared Spaces: installed app and Desktop switching

The installed Parachute menu parked one Chrome B in each of two partial repetitions. In one repetition A had a verified uncommitted `か` before opening the menu, was AX focused after parking and after restoration on quit, and committed only on Return. In the other repetition the keystrokes produced plain text, so only placement was measured. Each closed-preview run yielded 12/12 distinct B frame hashes with no physical display overlap; physical-screen OCR detected no fixture marker in 23 and 27 steady-state frames. Both times B returned to physical bounds and remained on shared Space 1. Its restored rectangle (770, 110, 700 × 520) differed from the harness's earlier baseline (680, 115, 670 × 535), so exact frame restoration was not established. The intended six-window menu run did not complete: fixture setup was intermittent and the other Chrome windows were not detected in the picker after B was parked. TextEdit, Finder and Safari were not parked in this shared-mode run.

A separate usable Mission Control switch from Desktop 1 to Desktop 22 made the parked Chrome B disappear from the WindowServer on-screen list. Its virtual rectangle and Space 1 membership stayed unchanged, but all 12 desktop-independent captures on Desktop 22 had the same hash. B returned to the on-screen list on Desktop 1. `SLSAddWindowsToSpaces` and `SLSMoveWindowsToManagedSpace` were invoked for B on Desktop 22; neither changed membership or on-screen status. The physical-screen OCR found the synthetic marker in 1/19 frames during the Mission Control transition and 0/37 steady-state frames; the probe does not distinguish a Mission Control thumbnail from a physical window or identify which fixture window produced the marker. No physical geometry overlap was observed in the 12 away captures. The fullscreen shortcut did not create a fullscreen Space, and the unrelated Dictionary launch did not establish a standard content window, so those controls are inconclusive.

WindowServer streaming in the shared-mode product run found no `MoveWindowOnMatchingDisplayChangedSeed` operation, while it did capture other key-appearance requests around setup. This differs from the earlier default-mode traces, where that operation moved B between managed Spaces and logged `resigning key appearance for space`. Together with the shared diagnostic's unchanged active display and Space membership, the evidence supports a Space-management path rather than a geometry-only cause. It does not yet distinguish active menu-bar display, Space membership, and key-appearance handling as separate causal links.

### Scoped controls with separate Spaces restored

* **Active menu bar:** Repeatedly setting the active menu-bar identifier to the physical display returned 0, but did not hold it there during the move. B joined Space 9; WindowServer logged `acquiring menu bar for key/main window move` and then `resigning key appearance for space`. The observer saw the active menu bar on the virtual display, B took AX focus, and A committed before Return (0/1 preserved). This rules out the polling setter as a workaround, not the menu-bar hypothesis itself.
* **Per-Space front process:** Repeated `SLSSpaceSetFrontPSN` calls put the TextEdit sentinel's connection at the front of Space 11 before the move. WindowServer then replaced it with Chrome's connection inside `MoveWindowOnMatchingDisplayChangedSeed`, after B joined and before the key-appearance resignation. The setter put TextEdit back afterward, but B still took AX focus and A committed (0/1 preserved). This rules out seeding the destination's front process as sufficient.
* **Sticky window tag:** Setting tag bit 11 on Chrome B returned 0, but its sampled memberships were still just physical Space 1 before the move and just virtual Space 13 afterward. The menu bar and AX focus moved, and A committed (0/1 preserved). This was a separate-Spaces test, not an all-Desktops switch trial under shared Spaces.

The default traces establish that reassignment, menu-bar acquisition and key-appearance resignation occur in the same WindowServer operation; they do not show that any one is independently sufficient for Chrome's IME commit. No scoped method held one of those states constant while successfully moving B. Creating a non-managed virtual display, using a non-user Space, and hidden mirroring were not demonstrated. SpaceO's reference findings describe the managed Space list as Dock-owned; exported Space APIs alone are not evidence that an unprivileged client can alter that list. A regular mirror is not an independent destination.

Shared Spaces is an experiment, not a product requirement or a first-run recommendation. Parachute does not change the setting. The test VM was restored to `spans-displays=false` and AppKit reported separate Spaces enabled after re-login. The installed binary and archive were unchanged. Raw logs and the persistent resume note are in the parent evidence directory (`shared-product-*.log`, `shared-product-*/`, `*-mode-live-windowserver.jsonl`, `default-pin-*.log`, `default-sticky.log`, and `RESUME-SHARED-PRODUCT.md`); per-window traces are in `space-focus/pin-*/` and `space-focus/sticky-*/`.

### Window history under default separate Spaces

In each Chrome trial B was created in the same process with CDP `newWindow:true, background:true` and held at physical bounds for at least ten seconds while A stayed AX focused. All six moves used AX position only and changed B from physical Space 1 to the virtual display's Space. The frontmost PID did not change. A had a verified uncommitted `か` before every move.

| Preparation before composing in A | A preserved through the move | WindowServer during the move |
|---|---:|---|
| B was never selected; no active key/main request for B was logged | 2/2, with `か` committed only on Return | B joined and parted Spaces without menu-bar acquisition or key-appearance resignation; active menu bar stayed physical. |
| Click B, then click A again | 0/2; B took AX focus, A blurred and committed before Return | B joined; WindowServer acquired the menu bar for a key/main move and requested key-appearance resignation. |
| Click B, return to A, minimize and restore B on the physical display, then return to A again | 0/2; B took AX focus, A blurred and committed before Return | Restoring made B AX focused and requested active key/main appearance again, so this did not test a cleared history. |

Prior activation changes the outcome in this Chrome setup even with the same creation and move path. Space reassignment alone is not sufficient. Returning to A caused B to resign key appearance and request **inactive main appearance** before the move. The later WindowServer path is consistent with retained main eligibility or per-Space key/main state; neither the exact field nor whether it is owned by AppKit or WindowServer was measured. `SLSSetWindowHasKeyAppearance` and `SLSSetWindowHasMainAppearance` resolve on this build; lookup does not establish their signatures, cross-owner permissions or effect on retained history. The similarly named getters and per-Space getters probed were not exported. An external `SLSOrderWindow` request to put B below A returned 1000 and left A AX focused; that run did not proceed to a move.

The next decomposition batch had **zero usable trials**. A fresh Chrome profile announced its DevTools listener, but the fixture's A never appeared by the 20 s discovery deadline. A retry started Chrome before creating V and hit the same gate: WindowServer listed only three zero-size Chrome records, and the DevTools target list timed out without a response. A 20 × 20 physical screenshot worked; a later geometry query took 26.68 s, above the 15 s limit for continuing the batch. These controls do not establish why Chrome failed to open its fixture. ABC was restored and read back.

`evidence/PlacementSteps.swift` retains the selected fixture AX element across minimize, position write and restore, and records AX focus and geometry separately from WindowServer membership, geometry and on-screen order. The VM runner (`~/.devin-files/parachute-virtual-windows/placement-decompose.py`) brackets the steps for appearance-log correlation and compares the final two physical columns with the nearby region outside the window body. Neither probe reached a Chrome dispatch in this batch: cross-app activation and IME, successful membership-only moves in either order, order/minimize effects, shadow attribution, and capture with zero display overlap remain unmeasured. See [preflight evidence](evidence/placement-decomposition-preflight.jsonl).

#### Post-reboot decomposition of previously-key Chrome B

After reboot, physical capture took 6.709 s and geometry 0.552 s. ABC was confirmed, and Chrome's A fixture window opened before creating V. For each usable trial B was first selected, A was brought back to the foreground, and the placement was gated on fresh marked `か` in A.

**Cross-app control did not dispatch.** Safari A took focus, but the first batch's posted keys did not enter the fixture field. A follow-up explicitly focused the Safari field: the guarded keyboard helper returned success, and the field received literal `k` and `ka`, not a marked `か`. No usable cross-app trial established whether fully parking B gives Chrome its own key window, activates Chrome, or interrupts Safari's IME.

| Same-app variant | Result across two IME-gated trials |
|---|---|
| Space API before AX geometry | The managed-space move and add calls each left B at (830, 110) on Space 1, with no B appearance requests in either interval. Add did not establish dual membership, so remove did not run. The AX write moved B fully to V and onto V's Space; the WindowServer trace recorded B join V's Space, a key-resign request, B part Space 1, then active key and main appearance requests. B became AX focused and A's composition ended early. |
| AX geometry before Space API | The AX write produced the same Space/appearance/IME sequence. The subsequent move-to-space call was redundant: B was already on its destination Space and no additional B appearance request was observed. |
| Order below A before AX geometry | B was already below A. The external order call returned 1000 and did not change sampled order. Full parking still made B AX focused and interrupted composition. This is not a test of a successfully changed stacking order. |
| Minimize → AX geometry → restore on V | Minimize read back true. The hidden window's AX position and Space changed to V with no active key/main requests; A stayed AX focused and logged no early blur or composition end. **Restore** read back false and produced the active key/main requests, B AX focus, and A's composition-end event in both trials. The WindowServer restore-frame samples may include animation; the restored AX position was (1655, 784) in both. |

The minimize comparison establishes that actual Space reassignment **can precede** the focus takeover. It does not establish that visible membership-only reassignment is safe, since neither external Space API changed membership while B was visible, or that WindowServer appearance requests alone define native AppKit key state.

For the edge tests, the physical crop covered the final 48 columns over 520 rows. The no-B reference was taken before moving B into that region:

| Edge request | Actual result in two trials |
|---|---|
| (1598, 200), 2 px physical body width | Exact placement with 2 × 540 physical and 638 × 1 virtual overlap. A committed on Return both times, B stayed on Space 1, and SCWindow produced 19 and 24 distinct frames. All 1,040 pixels inside the sampled 2 px body band changed, as did 13,589 pixels **outside** the body in each trial. Outside-body differences were identical between trials, consistent with a shadow, but no shadow-off control isolated it. |
| (1600, 200), zero physical and one virtual row requested | X was exact, but y clamped to 769, fully on V. Neither physical band differed from its reference. B took AX focus, moved to V's Space, ended A's composition, and rendered 25 and 26 distinct frames. |
| (1600, 198), no display intersection requested | Both requests clamped to (1600, 769), fully on V. The physical crops again matched the reference, and each capture produced 25 distinct frames. These captures do not test rendering with no display overlap. |

The zero-physical-overlap comparison also changes Y and Space, so it cannot separate the effect of removing the 2 px strip from moving the window fully onto V. See [post-reboot trial evidence](evidence/placement-decomposition-reboot.jsonl).

The new [real-Mac live relay](https://github.com/my-name-is-yu/Parachute/tree/6a366c0/research/stock-client/live-9f56) verifies capture → virtual proxy → AXPress → DOM response with B still on the physical display. It does not verify source isolation. The previously successful AX operation with virtual B is a separate control; neither run establishes the composition of these two paths.

**Next isolation control:** use two independently placed virtual displays without changing Spaces settings. Confirm both displays and capture permissions before starting Chrome. Hold A physically on screen and create a same-PID, never-key B in a disposable profile. Verify B's WID, Space, and full bounds on the source display, and the proxy's different display and WID. Match time-varying source frames to proxy presentation and log physical exposure separately; neither a successful window capture nor a post-move frame proves no initial exposure. Gate dispatch on A's fresh marked `か`, then record effects of AXPress, approved Command-down Canvas click, AXValue, and targeted scroll separately, with next-key verification. For a key-history comparison, use the same source WID and move path; isolate the transition before any relay gesture. An owner-controlled AppKit fixture can compare order-out/reorder and ordinary or main-ineligible windows after a prior key interval, verifying actual key/main notifications and WindowServer move state. That would test whether clearing eligibility before the move avoids the focus transition in the fixture; it would not establish a way to change an unmodified Chrome window from outside. Do not infer cleared history from an appearance setter or minimize/restore status alone.

#### Two-display control after reboot

Two independent virtual display IDs initially reported the same bounds. The probe used a session-only display arrangement for the second disposable display and re-read both bounds to verify disjoint placement, without changing Spaces preferences. The source display was `(-1280,0)–(0,720)`; the proxy display was `(-2560,0)–(-1280,720)`. Two never-selected same-PID B windows moved to `(-1225,90,640,540)` without changing the sampled AX focus from physical A. B was initially created on the physical display, so this does **not** demonstrate zero initial exposure.

[IsolationPanel.swift](evidence/IsolationPanel.swift) used desktop-independent ScreenCaptureKit capture of B's WID, at up to 12 fps, and enqueued complete frames to a distinct, non-key panel on the other virtual display. The VM-local `isolation-loop.py` drove window-local fixture coordinates directly through Drive mode 7 while the proxy was live. This measures the parked source, live capture/renderer queue and relay together; it is **not** a stock-client ingress test and does not identify every frame actually scanned out.

| Guarded operation with fresh marked `か` in A | Result in the two never-selected B windows |
|---|---|
| AXPress | **2/2**: B's count incremented; six complete frames queued in each operation interval. |
| Command-down Canvas | **2/2 requests refused before posting** by the existing AX guard. No Canvas events; this is not a negative raw-delivery trial. |
| AXValue | **2/2 requests refused before writing** by the focused-editor guard. No B text change. This does not invalidate earlier explicit-element AXValue trials. |
| SkyLight scroll | **2/2**: B scrolled 160 px; seven complete frames queued in each operation interval. |

A's sampled front PID and AX focused window stayed unchanged in all eight intervals. No early blur or composition end was reported; Return reached A and committed `か` each time. Chrome's native key-window and first-responder fields were not independently read. The refused requests did not expose the specific predicate that rejected their target, so there is no evidence either that loosening the guard would be safe or that the raw route cannot work on a virtual display.

**Previously selected B, move before composing:** in one usable move, B had sampled AX and DOM focus after a title-bar click. A was reselected and on ABC before the move. The move **still transferred sampled AX focus to B**. With B already parked and streaming, the retry gate later established marked `か` in A and the SkyLight scroll moved B by 160 px without A blurring; Return committed `か` in A. This is a workaround for the **timing** of the move, not a fix for the move's focus transfer or proof that history cannot matter to other actions. The AXPress attempt never passed the composition gate. The Canvas and AXValue requests were refused as in the never-selected controls. Two early selection attempts without a verified AX setup were not counted.

[Synthetic results](evidence/two-display-isolation.jsonl) include the position checks, composition gate, relay result and queued-frame counts. The full orchestration remains VM-local at `~/.devin-files/parachute-virtual-windows/isolation-loop.py`.

#### Explicit fixture approvals on two displays

In the [follow-up](evidence/two-display-fixture-approvals.jsonl), B's fixture assigned the Canvas role `img` and accessible name `Parachute fixture canvas`; the editor kept the existing `Fixture text` label. The caller used new, explicit fixture-only routes. The helper resolved the exact CG window ID, then required a unique named AX node with the expected role and a rectangle containing the requested point. It did not treat a parked window's ordinary AX hit-test or focused editor as the approval.

- **Canvas: 2/2.** Both disposable B windows received down with `metaKey=true`, up and click with `metaKey=false`, and the proxy queued eight frames in each relay interval.
- **AXValue: 2/2.** Both inputs reflected exactly `にほんご比較` in the DOM, with five and six frames queued. The AX setter reported success but immediate AX readback did **not** exactly match in either trial. The DOM change, not AX readback or a frame count, verified delivery. This is a named synthetic field write, not generic unfocused text entry or form submission.
- A's sampled front PID and AX focused window matched before and after all four relays, no early blur or composition end was logged, and Return committed `か` in A each time. No native Chrome key-window or first-responder state was read directly. The harness again called Drive directly, not a stock client.

The earlier Electron B received DOM focus, but that run did not directly establish its native key/main history. In the rerun, B was explicitly selected first and WindowServer logged both active key and active main appearance for B. After selecting A again and establishing marked text, the same AX move changed B's Space but kept A focused and composing until Return in **2/2**. The Electron move did not log menu-bar acquisition or key-appearance resignation. Unlike Chrome in the matched trials, Electron logged an explicit **inactive key appearance** request for B on returning to A; both logged inactive main appearance. This is a useful distinction to probe, not proof that the appearance request controls later selection. Prior key/main status is not sufficient across apps.

Evidence: `history-{background,key,min,order,electron-marked}-*.log`, `history-windowserver.jsonl`, and the per-window evidence paths printed in those logs. No product code was changed; the CDP creation route is diagnostic only.

### Does an existing window on V prevent key transfer?

**Conditions.** On VM macOS 26.6.2 (25G83), use disposable same-process Chrome A/B, extended V with its own Space, and a fresh B with sampled AX focus before switching back to A. Require fresh marked `か` and sampled A focus before parking the anchor and again before moving B. The same-PID anchor was background-created by CDP and parked fully on V without a sampled activation or a logged active key/main appearance request at birth/park. This establishes the observable never-key precondition, not Chrome's private AppKit state. The controls either parked an AppKit peer at the same point or closed the Chrome anchor just before moving B. When an anchor remained, the external `SLSOrderWindow` attempt returned `1000`; it did not establish an ordering change. In both Chrome-anchor geometry trials, B nevertheless read below the anchor after the move.

**Facts.** The same-PID anchor changed the focus outcome, not the IME outcome. After the geometry write, B joined V and WindowServer requested that B resign key appearance. The anchor received active key and main appearance requests and became Chrome's sampled AX-focused window in **2/2**. A blurred and ended composition in both. B's own active key/main requests were seen later, around anchor teardown, outside the measured move interval. Chrome's front PID did not change.

Without a remaining same-PID anchor (AppKit peer or anchor removed), the geometry write requested active key and main appearance for B itself, B became sampled AX-focused, and A ended composition (**2/2 per control**). In both controls the minimize and park operations kept A's composition intact; the subsequent AX restore requested active key and main appearance for B and broke A's composition (**2/2 per control**).

With the Chrome anchor present, the minimized park already transferred sampled focus from A to the anchor; the initial batch therefore did not dispatch restore in three such trials. In the follow-up, minimized parking again requested key/main appearance for the anchor and ended A's composition in **2/2**. With B still minimized on V and the anchor still present, reselecting A and establishing fresh marked `か` isolated the restore step: both restores requested active key/main appearance for B, B became the sampled AX-focused window, and A blurred and ended the new composition. The second gate does not make the overall minimize → park → restore sequence safe.

**Inference.** Being the first Chrome window to appear on V is not necessary for the move to disrupt A. A same-PID window already on V can take focus instead of B. The successful membership and placement readback, followed by the anchor's appearance requests and AX focus, distinguish a changed focus recipient from a focus-safe move. They do not identify the internal selector or establish a WindowServer-wide rule for app activation.

**Unverified.** Explicitly enforced ordering, Chrome's native key/main state, and selectors in Chrome/AppKit. No initial geometry/control arm preserved A, so no live rendering or relay check was dispatched for those arms. This does not supersede earlier checks of already-parked B after refocusing A.

See [per-trial anchor evidence](evidence/window-anchor.jsonl). Reproduce with the VM fixture kit and `~/.devin-files/parachute-virtual-windows/anchor-loop.py`, from the repository root. It accepts `chrome`, `peer`, or `removed` paired with `geometry` or `restore` (for example, `chrome:geometry`). The raw WindowServer traces include teardown; do not count a request produced while closing the anchor as a move-time request.

### Does active display change before key appearance?

**Conditions.** macOS 26.6.2 (25G83) VM with separate Spaces; disposable same-process Chrome A and B; B was selected before returning to physical A. Both foreground trials required fresh DOM marked `か`. Two rejected foreground setups did not dispatch the move. The observer polls SkyLight's active menu-bar UUID separately from Space membership and AppKit's main screen; its menu-read and WindowServer timestamps use the same raw Mach tick domain.

**Facts.** In **2/2** usable foreground trials, the AX position write moved B from physical Space 1 to virtual display 38, Space 150. No display changed its current Space, the physical primary remained display 1, and no active-Space notification was observed in either move trace. `NSScreen.main` and B's membership were already virtual in a poll that still read the physical menu-bar UUID. The next sample read the virtual UUID. WindowServer's active key and main appearance requests for B came *after* that first virtual menu-bar sample in both trials. B was AX-focused afterward and A blurred and ended composition. The earlier migration-time request to **resign** B's key appearance preceded the first virtual menu-bar sample in both; that is distinct from the subsequent **set active** request.

| Foreground trial | Last physical menu-bar read | First virtual menu-bar read | Migration requests B resign key | B requests active key |
|---|---:|---:|---:|---:|
| 0 | 77543037404 | 77564345658 | 77545522229 | 77565590267 |
| 3 | 80479751100 | 80479953241 | 80479638272 | 80486216643 |

No inactive-Chrome move dispatched. TextEdit gained the foreground with the disposable document focused, but the Escape/recreate check did not establish Japanese marked text: the first kana readbacks were empty, and one later AX sample could not see the document. The first full Parachute research build exited with `Cannot create two independent displays` while the installed accessory build and its camera displays were already running. The retry fixture instead hosts `VirtualWindows` in a regular Parachute research app with a physical titled window, but the fresh Chrome fixture timed out before reaching that app's gate. Two additional inactive-batch starts also failed to enumerate the fresh Chrome window (one window query timed out). The last geometry/capture preflight took 1.24 s / 0.54 s; those successes did not predict Chrome readiness.

**Inference.** The foreground active-key request followed the measured menu-bar display switch; the switch is not a change of current Space per display. The timing doesn't distinguish a causal display-activation trigger from parallel effects of the geometry move. The preflight failures do not show whether a move with Chrome inactive would transfer key state.

**Unverified.** TextEdit IME survival during a move, Chrome's AX focus while inactive, private AppKit key state, return to Chrome by ⌘Tab versus physical click, and the next-key recipient. No inactive move met the gate, so AXPress, scroll, AXValue, ⌘-down Canvas, and rendering were not retested.

See [per-trial evidence](evidence/active-placement.jsonl). The VM entry point is `~/.devin-files/parachute-virtual-windows/active-placement.py`, invoked from the repository root. It uses `ActiveDisplay.swift` for sampling and synthetic ⌘Tab and `ParachuteActivation.mm` for the regular-window variant; the latter links `VirtualWindows.mm` and the AppKit, CoreGraphics, QuartzCore, CoreMedia, and ScreenCaptureKit frameworks. Raw probe and WindowServer logs are under the per-batch `active-placement-*` directories beside the runner.

#### Retry: inactive Chrome and physical menu-bar control

**Conditions.** The installed accessory Parachute was quit. The VM was rebooted when geometry took 17.00 s; post-reboot geometry and capture took 0.30 s and 2.72 s respectively. Chrome used a fresh disposable profile, and both its actual A window and DevTools geometry had to respond before creating V. The runner attempts one clean relaunch if that gate fails. The Parachute research bundle excludes `LSUIElement`, hosts `VirtualWindows` without the camera displays, and keeps its titled physical window alive. The TextEdit and Parachute click targets are disjoint. Return uses either synthetic ⌘Tab or a coordinate click into physical Chrome A, then sends a separate `7` on ABC. Frontmost PID is checked out of process; the long-lived placement helper's embedded PID is not used as the gate.

**Facts — Parachute foreground.** In **2/2 trials per return route**, clicking the regular Parachute window made it frontmost. Moving previously key B fully to V left Parachute frontmost and the menu-bar display physical. Chrome's sampled AX-focused WID remained B while inactive, but there were no logged active key/main appearance requests for B. Returning by either ⌘Tab or physical click selected physical Chrome A in AX. WindowServer requested active key/main appearance for A, and the page in A received the next `7` in all four trials; B did not receive it.

**Facts — physical pin candidate.** With Chrome foreground, the cursor held at physical `(300, 325)`, and a Parachute-owned physical floating window at WindowServer layer 3, the active menu-bar display still changed to V in **2/2**. No display changed its current Space. The first virtual menu-bar reads were mach ticks `6752263944` and `6855852379`; the active-key requests for B followed at `6752994364` and `6857113561`. The menu-bar switch was not prevented, so this arm cannot test what happens if a working pin prevents it.

**Inference.** Chrome can retain B as its AX-focused window while inactive without activating B. Restoring Chrome to the foreground is a separate transition: both tested routes put the next key in A. A physical cursor and the tested floating window are not sufficient to keep the menu-bar display physical while Chrome parks B in the foreground.

**Setup failures, not move or relay failures.** In TextEdit, the target document was focused and the source read back as Kotoeri Japanese. Two direct TIS attempts and three synthetic Control-Space attempts (1.25 s settling time; alternating direct key post and Chrome's matrix compose path) produced literal `ka` that remained after Escape. The Escape/recreate gate never admitted a TextEdit move. After the clean Parachute inactive placement, clicking A selected it, but the Chrome relay setup also failed to produce marked `か` using Control-Space and the regular composition retry. None of the four relays dispatched; rendering was not checked.

**Unverified.** TextEdit IME survival during a move, relay delivery and rendering after a clean placement, Chrome's private native key/main state, behavior with nonfixture apps or hardware input, and a successful prevention of the foreground menu-bar switch.

See [retry evidence](evidence/active-placement-retry.jsonl). The same VM runner accepts `parachute:tab`, `parachute:click`, `pinned`, `textedit:tab`, `textedit:click`, `textedit:relay`, and `parachute:relay`. Run `pinned` separately to use the floating-window level rather than the standard activation window.

#### Relays after an inactive park

**Conditions.** Same-process Chrome with separate Spaces on macOS 26.6.2. Start a fresh Chrome profile and run the existing ABC → clear → Japanese → refocus → physical-key retry with A still unparked. It initially produced plain `ka` twice, then produced marked `か` and confirmed it on Return. Only afterward create V, make B key once, click the regular Parachute window, park B, and return to A by ⌘Tab. Run the same retry in A again.

**Facts.** In two research trials, AXPress incremented B, AXValue set B to exactly `にほんご比較` in the page, SkyLight scroll moved B by 160 px, and the Canvas received a down with `metaKey=true`. A's AX focus stayed in A and it committed `か` only on the intentional Return. The desktop-independent SCWindow streams reported 22/22 and 24/24 distinct complete frames. The immediate AXValue readback was not exact; the page confirmed the value. In the diagnostic batch, scrolling before the coordinate-validated AXValue write refused the target in both trials; doing the value write before scroll avoided that failure.

**Limits.** Warming up composition before parking succeeded in the tested sequence; this is not proof that it is necessary or why the earlier gate failed. The marked text is established *after* the intentional app switch, not preserved across it. Frame hashes establish live updates, not full visual equivalence. No stock client or physical Mac was exercised in these trials.

**Installed app, initial E2E.** The regular picker appeared without foregrounding Parachute. Clicking it made Parachute foreground, and the selected previously key Chrome B moved from Space 1 to the dedicated display. ⌘Tab returned to A, which committed `か` after all four B relays with the product preview closed. The external SCWindow probe reported 25/25 distinct complete frames. Restore returned B to Space 1 at `(60, 110)` rather than the pre-park `(830, 110)`, with its size unchanged.

**Restore diagnosis and fix.** An installed trace reproduced the mismatch with `originalX=60` already saved at restore entry. A second AX position write after the move could correct it, but the original restore was targeting the wrong position. A follow-up traced B at x=830 when Park was requested and x=60 when the display-ready callback resumed parking. The old callback saved the new geometry over the original. The fix keeps the first frame and Space snapshot and revalidates live geometry on resume. The existing restore order and writes are unchanged. The trace does not identify why Chrome's frame changed during display setup.

**Installed restore verification.** B returned to `(830, 110, 640, 540)` on original Space 1 while Chrome A stayed frontmost and AX-focused. The restore menu and action produced neither page blur nor `compositionend` in A; its marked `か` committed on the subsequent intentional Return. This is a synthetic Chrome VM result, not a guarantee for other apps, Space layouts, or physical input.

See [relay and product evidence](evidence/foreground-park-relay.jsonl). The VM runner is the same `active-placement.py` (`parachute:relay` or `installed:relay`).

### Appearance requests and background creation under separate Spaces

The four matched WindowServer traces on returning to A show these client appearance requests (in order):

| App | Requests |
|---|---|
| Chrome, both runs | A active key → A active main → B inactive main. The server requested that B resign key during the first request; there was no explicit B inactive-key request. |
| Electron, run 1 | A active key → A active main → B inactive key → B inactive main. |
| Electron, run 2 | B inactive key → B inactive main → A active key → A active main. |

Both apps also triggered server resign requests for other window IDs. In these logs, the B inactive-key request distinguishes the two apps; its position relative to A's requests does not. The trace does not identify the underlying state or prove the inactive-key request causes the difference.

An external diagnostic client used the two appearance setters with byte 0, which logged inactive key/main on its own disposable windows. On Chrome's windows the helper returned without a usable status, and WindowServer did not log the corresponding inactive-key request for B. In the one usable key-only attempt and both key-plus-main attempts, B moved, took AX window focus, and A blurred and committed `か` before Return. The other key-only attempt failed to establish marked text. These are negative results for the external call route, not for a verified appearance change; a refusal code was not obtained. The installed Parachute process and the owner-connection setter were not tested. A targeted synthetic defocus record returned 0 in one usable attempt, but A blurred and committed before any move; B's native key state was not established. The other attempt failed to establish marked text.

Installed auto-parking, with a native fixture A in another process:

| Background action | New window and placement | Fronting and key evidence | A's marked text |
|---|---|---|---|
| Chrome AX File → New Window | 2/2 new IDs, moved from the physical Space to virtual | Chrome became frontmost and A resigned key 2/2. Sampled Chrome AX focus named the previously parked B, not the new window; no native key measurement for the new window. | Still marked while sampled, despite A losing key. |
| Chrome `open -g` with a synthetic URL | No new window ID 2/2; existing Chrome window showed the new page | Chrome became frontmost and A resigned key 2/2. | Still marked while sampled, despite A losing key. |
| Safari AX File → New Window | 2/2 new IDs, moved from the physical Space to virtual | A stayed frontmost and key 2/2. Safari's AX focused-window title became Start Page; no active key appearance request for either new ID was logged. Safari's internal key state was not measured. | Still marked with the same first responder 2/2. |

Other combinations (Chrome AppleScript, Safari `open -g` and AppleScript, and the TextEdit matrix) did not reach the creation operation with both a parked seed and verified marked text. The Safari AX action worked in the measured cross-app scenario with existing auto-parking. It does not establish that Safari's new window was never internally key or that same-PID Chrome is fixed. No product code, installed build, or ZIP changed.

Evidence: `history-windowserver.jsonl`, `appearance-windowserver.jsonl`, `appearance-ready-*.log`, `appearance-defocus-*.log`, `creation-ready-*.log`, and `creation-matrix-*.log` in the evidence root.

### Transparent parking under separate Spaces

A disposable Chrome B stayed on physical Space 1 in both placements: fully on the physical display at (770, 110), and at (-175, 110), with 175 of its 700 points overlapping the adjacent virtual display (25%). The latter was an AX position move. No preview was open and no test window covered B.

In two attempts per placement, an external diagnostic process called the same `SLSSetWindowAlpha` function as Parachute's auto-parker. It returned 0 for alpha 0, but `kCGWindowAlpha` remained 1. A control with physical screenshots before and after the call confirmed that Chrome B stayed visible in both placements: OCR still saw “Agent B” on the fully physical window, and the clipped window title and advancing clock on the straddling window. Desktop-independent ScreenCaptureKit returned three distinct 700 × 520 frames with the correct fixture marker after the alpha call in each placement; this was capture of a still-visible window, not evidence that an actually transparent window renders. The probe reset alpha to 1 and disposable windows were closed.

This external call route did not meet the invisibility gate on the tested macOS build. The installed Parachute process was not instrumented. Capture at verified alpha 0, click and scroll pass-through, AX actions while hidden, key-history IME preservation, and behavior during user window or Desktop changes were not tested. No default mode, installed build, or ZIP changed.

**Owner-connection barrier:** Treat private WindowServer property changes as owner-only for product design. The external alpha and geometry setters returned success without changing another process's window, and the external appearance calls produced no corresponding request on Chrome B. A success code is not a state readback. This does not apply to public AX operations, which ask the owning app to perform a supported action. Transparent parking is closed; the product path is to avoid making the new window key in the first place.

Evidence: `transparent-{physical,straddle}.log`, `transparent-{physical,straddle}-control.log`, and the PNGs in the evidence directories printed in the control logs.

### AX operations in never-key Chrome windows

In two usable trials under separate Spaces, a disposable Chrome A and B shared a PID. B was created with CDP's background diagnostic route and AX-moved to the virtual display. In each trial WindowServer recorded B leaving physical Space 1 for the virtual Space, with no active-key appearance request for B in the captured trace. Japanese marked text in A was verified before the operation. B's internal AppKit key status was not directly measured.

| Operation | B effect | A |
|---|---|---|
| AXPress on the increment button | Counter advanced to 1 (one usable trial; the other did not establish marked text). | A stayed frontmost and AX focused, with no blur, and committed `か` only on Return. |
| AXValue on the text field | DOM input and change reported `sample1` (one usable trial; the other did not start a virtual display). | A stayed frontmost and AX focused, with no blur, and committed `か` only on Return. |

The submit, scroll, and navigation trials did not reach a usable action before the graphics session degraded. WindowServer logged repeated timeouts for `kCGSDisplayDidReconfigure2`; the independent display observer and stock `screencapture` stalled as well. Generic Chrome window creation, new-tab tests, and installed Safari/TextEdit checks did not complete. No creation or tab route reached the product gate, and no product code, install, ZIP, or real-Mac procedure changed.

Evidence: `never-key-actions.log`, `never-key-windowserver.jsonl`, and the per-trial directories printed in the action log.

#### Reboot follow-up: one reused virtual display

After reboot, all Chrome trials reused one virtual display with separate Spaces enabled. A and the background-created, parked B shared a Chrome PID. The table separates B's WindowServer active-key appearance request from A's DOM blur and IME commit. An absent request is not a direct read of the app's internal key state.

| Operation | Usable trials and effect | B active-key request | A blur | IME commit before Return |
|---|---|---:|---:|---:|
| AX click | 2/2 incremented B's counter | 0/2 | 0/2 | 0/2 |
| AX value (typing) | 1/1 entered text in B (second usable trial across both batches) | 0/1 | 0/1 | 0/1 |
| AX search submit | 2/2 submitted in B | 0/2 | 0/2 | 0/2 |
| AX scroll | 2/2 scrolled B | 0/2 | 0/2 | 0/2 |
| AX same-tab link | 2/2 navigated inside B without creating a tab | 0/2 | 0/2 | 0/2 |
| AX `target=_blank` link | 1/1 opened a new tab in B and switched AX window focus to B | 1/1 | 1/1 | 1/1 |
| AX File → New Tab | 1/1 opened a tab in **A**, not B | 0/1 | 1/1 | 1/1 |

When A stayed focused with no blur, Return confirmed the previous marked `か`. The second attempts for typing, the `_blank` link, and File → New Tab had no marked text at setup and did not dispatch an action. The `_blank` result rules out treating tab creation inside B as inherently nonactivating; File → New Tab did not reach B.

| Generic Chrome creation route | Effect | New window active-key request | A blur / IME commit before Return |
|---|---|---|---|
| AX File → New Window | Created a new window 2/2 | 2/2 | 2/2 each |
| Dock AX → New Window | Created a new window 1/1; other attempt had no marked text | 1/1 | 1/1 each |
| `open -na` with the running profile, or URL open | Each route opened a tab in A 2/2; no new window | N/A | 2/2 each per route |
| AX Tab → Move Tab to New Window | AXPress reported success 2/2, but no tab moved and no window appeared. The application-wide menu did not establish B as the target. | N/A | 0/2 each; Return confirmed `か` |

None of these Chrome routes yielded a never-key new window to test with the installed auto-parker. The Chrome batch completed without display reconfiguration timeouts, but `kCGSDisplayDidReconfigure2` timed out when the installed Parachute started for the Safari/TextEdit batch. Testing stopped before parking the Safari seed; neither installed app flow was measured. No product integration or package change was made.

Evidence: `never-key-reuse-results.log`, `never-key-reuse-hzznmk8a/windowserver.jsonl`, and `never-key-installed-reuse-results.log`.

#### Startup reconfiguration timeout

The original WindowServer trace put the 250 ms timeout for the Parachute PID after WindowServer logged applying the first camera display's mode and before creation of the second camera display. Both startup camera calls ran synchronously on the main thread. Neither the dedicated workspace display nor Parachute's reconfiguration observers had been reached: the CoreGraphics callback is registered after the camera display setup and only enqueues work; the AppKit screen-change observer, which resizes camera windows and updates previews synchronously, is registered later still. The trace does not show which system or application stack failed to acknowledge the notification.

On the rebooted VM, an installed prototype created both camera displays on a background queue and kept the main thread pumping events. The one-minute load was 4.22 at launch. WindowServer showed both camera display mode applications without the original Parachute-PID timeout, then reported the same 250 ms timeout for `talagentd` (PID 600), still before any dedicated workspace display or window parking. This single changed-build run does not isolate main-thread blocking from the reboot, load difference, or other clients. Camera creation still triggers notifications even when moved off the main thread. The prototype was not shipped.

The watchdog stopped GUI work at the first timeout. Neither Safari nor TextEdit reached the installed flow. The second Chrome `target=_blank` observation and the address-field/AXConfirm and context-menu alternatives were not run. The previous stable installation and ZIP were retained.

Evidence: `never-key-installed-batch-6dl3vxqd/windowserver.jsonl` (original), `startup-worker-installed-e2e.log`, `never-key-installed-batch-zcue70pb/windowserver.jsonl` (prototype), and `startup-worker-prototype.patch`.

#### Functional watchdog follow-up

Under default separate Spaces, a concurrent watchdog exercised stock `screencapture` and `CGWindowListCopyWindowInfo`, with a 15-second timeout per call. Neither timed out in these batches. A single 250 ms reconfiguration warning alone is not a stop condition. There was no measured functional benefit from moving camera display setup off the main thread, so the installed build used the original synchronous startup.

| Chrome probe in parked B | Result | A |
|---|---|---|
| `target=_blank` (second usable trial) | Opened a tab in B and switched AX window focus to B; WindowServer logged B's active-key appearance request. This reproduced the first trial (2/2). | Blurred and committed `か` before Return in both trials. |
| AX link URL → B's address bar → AXConfirm | After fixing AX link lookup, both calls reported success in 2/2 trials, but B's existing tab URL and target ID did not change. No B active-key appearance request was observed. | No blur or early commit; Return confirmed `か` in both trials. |
| AXShowMenu → Open Link in New Tab | AXShowMenu reported success in 2/2, but the item was not exposed to the probe and no new tab appeared. The probe sent AXCancel; no B active-key appearance request was observed. | No sampled AX focus change or DOM blur; the probe did not get Return confirmation of the marked text. |

With the installed app, a parked TextEdit seed let the existing auto-parker place two new documents opened via `open -g -a TextEdit`. Both received an AX text change with the preview closed: each had 12 samples, two pixel hashes, and no physical display overlap in the sampled parked frames. Both restored to the observed pre-park rectangle and physical Space 1. A remained frontmost and AX focused after creation and operation, logged no blur or composition end through restoration, and confirmed `か` only on Return. No active-key appearance request for either new document appeared in the captured WindowServer trace. This does not directly read TextEdit's internal key status or rule out a brief exposure before the first parked sample.

After resizing the Safari seed to fit, AX File → New Window created two windows that auto-parked and restored to their observed pre-park rectangles and Space 1. Neither had a logged active-key appearance request. A retained focus and composition through restore in both cases. The targeted AX sidebar probe could not locate an actionable control; each of the 12 preview-closed samples had no physical overlap, but each window had only one pixel hash. With no successful edit or other content change, the static hashes do not establish a capture failure or demonstrate freshness. The Safari E2E is incomplete.

No new route qualified for integration. The existing TextEdit flow worked in the two measured trials, but that does not justify a new action that promises invisible, never-key creation. The build remains experimental; the rebuilt package includes the TextEdit reproduction steps.

Evidence: `chrome-functional-watch.log`, `chrome-functional-address-v2.log`, `installed-functional-watch-2.log`, and `installed-functional-safari-id.log`, with per-run capture and WindowServer directories listed in those logs.

## Real-Mac reproduction (synthetic windows only)

1. On macOS 14 or later, build and run using `make && open Parachute.app`. Open two windows of the same Chrome instance with disposable test pages: a text input for A and a changing clock plus a clickable marker for B. Keep B smaller than 1256 × 664 points.
2. Open **Parachute → Virtual Windows → Park a Window**, click the regular picker window, select B, then click **Park**. If Parachute reports an error, record its text and stop; do not continue a stock-client trial with B still on the physical display. If parking works, open B’s **Show Preview** and watch the clock for at least 10 seconds. Hide and reopen the preview, check that the clock advances, then use **Restore Window** and verify the original position and Space.
3. In a separate stock-client control without Parachute, start Japanese composition in A and ask unmodified Skydive or Codex Computer Use to click only B’s marker. If Parachute successfully parks B, repeat with B parked and the Parachute preview closed. Record whether the client discovered B, whether B’s marker changed, whether A lost focus or committed marked text before your own Return, and whether B appeared on the physical screen. Repeat each eligible condition three times. Finding or clicking a preview is not evidence of operating B.
