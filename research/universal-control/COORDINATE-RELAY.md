# Coordinate relay preview

The proxy follows ②'s `eb14e74` `research/proxy-relay/generic/Surface.h` pointer handlers and `VideoProbe.m` window filter. It maps hover/down/drag/up from the video panel into B window points, with no AX hit testing or app-specific actions, and calls the same `Control.swift` coordinate posting primitive. The private sender primes B with `focus → key1`; it checks bounds/owner, target inactivity and the same foreground process before each dispatch. It does not move the real pointer or write shared state. The relay is a separate research binary: it intentionally allows human motion and a held shared button, and does not implement the frozen broker's pointer gate, fixed cursor/button continuity guard, effect verifier or request journal. Those broker gates remain in place. EOF releases any outstanding private gesture if B's identity still matches.

The panel is fed by a desktop-independent ScreenCaptureKit stream. Its pointer callbacks and the deterministic JSON-lines replay (`phase`, `x`, `y` in proxy points) both enter `RelaySurface.accept`. Experiments below use replay, not a physical click in the panel. Separately, the A fixture receives HID-posted mouse and keyboard input. Its covering level stays above B even if the focus records reorder normal windows.

## Reproduce in the disposable GUI VM

Build `.work/control` as in the main README. Grant the host Accessibility/event-posting and Screen Recording permissions. Use only throwaway documents, close unrelated overlays, and keep the display and Krita's window geometry fixed across arms. This test takes the foreground for A and posts real HID events to that owned window; do not run on an in-use desktop. The measured Krita window was 1066×774 points, on a 1600×1200 display. The canvas was a fresh 900×650 white image at 79.1%, with a black 40 px brush. Open a fresh copy per arm.

```sh
xcrun swiftc -swift-version 6 -parse-as-library -D COORDINATE_RELAY \
  Control.swift CoordinateRelay.swift RelayHuman.swift -o .work/coordinate-relay
python3 -c 'from pathlib import Path; Path(".work/relay-test.ppm").write_bytes(b"P6\n900 650\n255\n"+b"\xff"*(900*650*3))'
open -a /Applications/Krita.app .work/relay-test.ppm
python3 coordinate_relay_trials.py Krita relay-test a-solo .work/relay-a --reveal-strip 25
python3 coordinate_relay_trials.py Krita relay-test b-solo .work/relay-b --reveal-strip 25 --ink
# Reopen a fresh blank copy before overlap.
python3 coordinate_relay_trials.py Krita relay-test overlap .work/relay-ab --reveal-strip 25 --ink
```

`--ink` uses ffmpeg to read grayscale pixels from a fixed canvas crop, tests for dark ink within 3 points of each waypoint, and is not a general semantic verifier. `--reveal-strip 0` (default) covers all of B. `--tablet-point` changes only the mouse event's subtype to tablet-point. It does not emulate a native pen, proximity, or device state.

## Occlusion and capture follow-up

Krita bundles Qt 5.15.7. The bundled source-compatible Cocoa code was inspected from Qt's v5.15.7-lts-lgpl source. QCocoaWindow::windowDidChangeOcclusionState reads NSWindow.occlusionState & NSWindowOcclusionStateVisible; visible windows request display, while an occluded window calls handleExposeEvent(QRegion()). handleExposeEvent then records an empty exposed region and sends Qt's expose event. QNSView::drawRect: passes non-empty regions to the same function, and QNSView::viewDidHide passes an empty region. This is a paint/expose gate, not proof that mouse dispatch is rejected. The bundled Qt mouse source separately installs NSTrackingActiveInActiveApp | NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved and converts the event point through screenMousePoint:; its source does not make occlusion a mouse admission condition.

The owned NSWindow witness reported raw occlusion 8194 (which includes the visible bit) when frontmost and key. The witness measures itself, not B. Krita's own Qt diagnostic records the **visible bit**, not the whole raw value. In the logged virtual full-cover run, B's main Qt window reported occluded and an empty expose region before Qt logged both press/move/release sequences; after cover removal the window reported visible again. A physical full-cover run had no ink after uncover; the virtual full-cover result below differed. In the physical 25 pt arm the ink progressed from 3,652 → 7,150 → 12,632 dark pixels at the held, first-release and final snapshots. No priming did not rescue physical full cover; focus alone was sufficient in the tested edge arm.

For capture, ScreenCaptureKit samples were instrumented with SCFrameStatus. In the full arm, SCK delivered no complete sample during the 13-event interval, while legacy CGWindowListCreateImage produced 19 captures during that same interval. In the 1 pt and 25 pt edge arms, legacy capture produced 19 and 18 interval captures respectively. The SCK callback's sampled statuses were not present in the event interval because its timestamps were outside the first/last post range; this is a measurement limitation, not evidence that every SCK sample was suspended. The legacy images changed progressively in edge arms (waypoint counts reached 9), but stayed identical in full cover. This separates “SCK did not deliver a complete frame during the measured window” from “the app did not repaint”: the legacy oracle saw repaint only in visible-edge conditions.

The physical 1 pt and 25 pt geometry trials both drew with A's alpha and level unchanged. Widths below 1 pt and other Spaces were not tested independently. The relay's focus/key priming is selectable (`--prime=none|focus|both`). The exposed-region hover-only arm showed Krita's brush outline in a post-hover snapshot (`.work/occ-hover-park/b-after.png`); it was not a live SCK frame. Capture settings of 1/15/60 Hz were exercised across different arms, not as a matched rate sweep.

## Results on macOS 26.6.2 (25G83)

| Krita arm | B hover | B ink at held pause → first release → final | Live SCK frames |
| --- | --- | --- | --- |
| Fully covered, B solo | No visual change | 0 → 0 → 0 dark pixels | 2; no frames during input |
| Fully covered, overlap | No visual change | 0 → 0 → 0 | 1; no frames during input |
| 25 pt right edge exposed, B solo | No visual change | 3,652 → 7,150 → 12,632 | 2; no frames during input |
| 25 pt right edge exposed, overlap | No visual change | 3,652 → 7,150 → 12,632 | 3; no frames during input |
| Fully covered, tablet-point overlap on fresh canvas | No visual change | 0 → 0 → 0, also zero after uncovering | 2; no frames during input |

In the exposed-edge pair, all drawing coordinates stayed behind A. Both arms hit 3/5 first-stroke waypoints at the held pause, 5/5 after release and 9/9 at the end. Independent window snapshots show the ink growing before up and the second stroke after it; the panel's video stayed on its pre-input frame. A brush outline at the held drag point is not evidence of independent hover delivery. The different results with full cover and a narrow edge motivate an occlusion/visibility hypothesis, but do not establish the internal gate. In an earlier same-level-cover run B rose above A at some coordinates and the guard withheld A's subsequent moves/up; those strokes are not concurrency evidence.

A received the same 14 post-setup callback records (phase, coordinates and shared left state) in the solo and exposed-edge overlap arms, including both ups, subsequent hover and the next click. A also received all four characters in order; there was no extra exit/enter during input. All 13 B events in the exposed-edge overlap were posted while A's shared left bit was held. The initial tracking enter was setup and occurred at different parked coordinates. These are owned-fixture receipts, not proof about physical mice or real IME.

Blender was on the default Box Select tool, not the Move gizmo used in earlier Z experiments. Mouse and tablet-point arms both changed the viewport overlay during the gesture without moving the cube. Tablet-point left a selection marquee in the final snapshot; this is not evidence of native-equivalent release or corrected pointer queries.

In Tiled, the initial No Open Files and off-canvas arms did not test rectangle selection. On the disposable `relay-tiled-control.tmx` blank map with Rectangular Select (`R`), a 25 pt exposed edge, and corrected canvas coordinates, ordinary mouse posting made a visible selection from a blank baseline with a stationary real pointer. The tablet-point arm ended in the same pixels, but started after the mouse arm with an existing selection, so this does not independently demonstrate tablet-point admission from blank. The parked real pointer was well away from the synthetic down, consistent with the previously measured threshold already being satisfied without a warp. There is no matched HID equivalence check for these particular paths and no receiver getter was instrumented.

Evidence under `.work/`: `relay-strip-25{,-b-solo}/` (check `b-held.png`, `b-first-up.png`, `b-after.png`, `after-desktop.png`, and `relay.jsonl`); `relay-float-{a-solo,b-solo,overlap,blender-mouse,blender-tablet}/`; `relay-krita-pen-overlap/`; `relay-tiled-canvas-{mouse,tablet}/`. The `frame-*.png` series is the live stream; the `b-*.png` series is the separate single-window snapshot oracle.

## Virtual-display follow-up

Holdout prediction before dispatch: with Blender 5.3.1's default Box Select over the 3D viewport, fully uncovered on a virtual display, the private sequence should change the held marquee in the viewport and the legacy preview, even if the real pointer remains over A on the physical display. That predicts a rendered in-progress UI effect, not selected objects or native-equivalent Move gizmo behavior.

The VM main display was 1600×1200 at 1×. Following ①'s native placement approach, the existing `VirtualDisplay.mm` helper created two 1280×720 displays, both at 1×. After enumeration settled, their origins were (−2560, 0) and (−1280, 0). The relay logged each display's measured intersection with B. A was an independent physical window, so moving A could not uncover B on the physical display. A separate opaque floating window, not A, covered B on the virtual side. All four matched virtual arms used a fresh white 900×650 Krita document, a 40 px black brush, a 1066×650 pt target, and the same gesture. An earlier batch was confounded by a pending autosave dialog (brush outline only); the matched batch was run with that dialog dismissed. Geometry describes the operation after placement, not first-frame privacy or continuity during AX resize/move.

| Placement | Input and app result | Capture during first-to-last B post | First observed stall / proxy result |
| --- | --- | --- | --- |
| Physical: 25 pt edge | 13 posts; 3/5 → 5/5 → 9/9 waypoint hits | 0 complete SCK, 18 legacy in instrumented arm | SCK delivery; the default SCK proxy stayed stale |
| Virtual: 0 px, full cover | 13 posts; no visible ink until reveal; 12,328 dark pixels and 9/9 waypoints after cover removal | 0 complete SCK, 19 legacy; canvas stayed blank during the operation | No updated canvas surface during cover, before proxy display. Qt press/move/up proved in a separate logged repeat; the document did retain the two strokes. |
| Virtual: 1 px exposed on one display | 13 posts; 3/5 → 5/5 → 8/9, final 10,533 dark pixels | 0 complete SCK, 20 legacy | SCK delivery; legacy proxy showed interior ink during the held pause |
| Virtual: 1 px on second virtual display | 13 posts; same ink counts and waypoint hits as the single-display edge | 0 complete SCK, 20 legacy | Same held ink update on legacy proxy; no added benefit from crossing the boundary |
| Virtual: fully uncovered | 13 posts; same ink counts and waypoint hits as both 1 px arms | 0 complete SCK, 20 legacy | SCK delivery; legacy proxy showed interior ink during the held pause |

For the 1 px same-display arm, B at x=−1190 was 1066 pt wide and its cover was 1065 pt wide. For the boundary arm, B began at x=−2345; the 1065 pt cover ended at x=−1280, leaving exactly 1 pt × 650 pt of B on the next virtual display. At backing scale 1 these widths are 1 physical backing pixel on the **virtual** framebuffer, not on the physical monitor. The covered pixels in the interior updated in both cases. 0 vs 1 px discriminates visibility in this configuration, not a general subpixel threshold, and 1 px with vs without a boundary does not reproduce a boundary-specific effect. The press logs and the after-uncover ink rule out wholesale input rejection in the logged virtual case. Qt's empty expose region is upstream of the missing live surface; whether Krita, Qt, or compositor presentation withheld individual intermediate draws was not instrumented. The physical zero-ink-after-uncover result cannot be generalized to virtual placement.

As a disproof of “SCK stalled because Krita stopped drawing,” the uncovered and 1 px arms had changing legacy pixels and visible proxy ink without a single complete SCK sample in the same interval. This does not distinguish SCK capture filtering from upstream scheduling on this OS. Legacy capture is polling (`CGWindowListCreateImage`, nominally every 150 ms), not a guaranteed video stream. The minimally demonstrated addition is a dedicated virtual display with controlled nonzero visibility and a fresh-pixel fallback feeding the proxy. Fully covered operation still lacks live feedback; 1 px did not recover SCK. No app edits, cursor borrowing, shared input-state writes, browser automation APIs, or product integration were used.

### Adaptive proxy run and holdout

The `--adaptive` arm reproduces ②'s **pixel-gated second request**, not its browser fixture: a randomized first-stroke endpoint leaves a newly drawn mark in stock Krita. The first request producer chooses the endpoint; the decision routine gets only the proxy screenshot and surface dimensions, locating the mark's rightmost dark pixels. It cannot select from the blank baseline and does not use B's screenshot or the requested endpoint to pick the second path. The stand-in is not a separate process, and Krita does not generate the target independently as ②'s fixture did. In the matched uncovered run it inferred x=415 from the first positive post-release proxy screenshot (5 pt from the actual x=420 request) and drew a second stroke beneath it. The preview showed both marks. A received its held moves, up, subsequent hover and next down/up; all B posts observed A's shared left bit held, and A got `abcd`. Across the four matched placement arms A's 15 post-setup mouse receipts matched exactly in phase, coordinate and held bit. These are guarded HID-equivalent fixture receipts, not a physical mouse or Japanese IME test.

Blender changed a visible held Box Select marquee on the virtual display and later removed it; legacy samples and the final proxy also changed (16 interval snapshots, no complete SCK sample). The held marquee was checked in B's snapshot, not a held proxy screenshot in this trial. There is no claim that a different object was selected or that the earlier Move gizmo query dependency was fixed.

### Reproduce only on the disposable VM

Build the relay as above and the existing display helper:

```sh
clang++ -fobjc-arc -framework AppKit -framework CoreGraphics \
  ../concurrent-window-control/VirtualDisplay.mm -o .work/virtual-display
.work/virtual-display --persistent
```

Keep the helper alive. Use a second instance only for the boundary arm; recheck both origins after it connects. For each arm open a fresh blank PPM (dismiss any autosave prompt), confirm brush and canvas, find the unique PID and window number in `.work/control --windows`, and place B before A starts. Example coordinates are for this VM; check the actual WindowServer rectangle after the move:

```sh
.work/coordinate-relay --place "$pid" "$wid" -1190 48 1066 650
python3 coordinate_relay_trials.py Krita "$title" overlap .work/virtual-edge \
  --placement covered --reveal-strip 1 --legacy-preview --ink
```

Use a different blank file and output directory per trial. Omit `--reveal-strip 1` for 0 px; use `--placement uncovered` for no virtual cover; use x=−2345 for the boundary with both VM displays present; use `--placement uncovered --adaptive` (without `--ink`) for visual feedback. For the Blender holdout, use a disposable default scene, x=−1210, width 1110, height 650 and `--placement uncovered --legacy-preview`. Restore disposable windows before shutting down the display helpers. The placement command does not provide a product-safe handoff or first-frame concealment.

Evidence: `.work/occ-virtual-clean-{open,zero,edge,boundary}/` (target, cover and monitor geometry in JSONL; `b-uncovered.png` and `proxy-held.png` distinguish retained ink from live presentation); `.work/occ-virtual-clean-adaptive/{proxy-before.png,proxy-feedback-0.png,proxy-after.png,adaptive.json}`; `.work/occ-krita-resource.log` (lines 466–498 for the logged full-cover repeat); `.work/occ-virtual-blender/{b-held.png,proxy-before.png,proxy-after.png}`.

## Choose the next drag from the held proxy image

Theory's 0/18 with the original plan versus 18/18 with mid-operation replanning motivates a live decision. The earlier Krita 1 pt ink and fully exposed image-feedback trials did not show both at once. Here the harness reads the proxy **after the last first-drag move but before posting its up**, picks the second path using only the new proxy pixels, then releases and starts that path. If no feature is readable, it releases and skips the second gesture rather than guessing. The randomized first path is never passed to the pixel classifier; the Blender width pair pins one path so the exposure comparison is matched.

| Trial, 1× virtual display, zero physical overlap | While held | After release and cover removal | First observed stop |
| --- | --- | --- | --- |
| Krita, 1 pt × 650 pt exposed | First-stroke endpoint read as x=470 (sent x=475); chose leftward second stroke; both strokes visible in the live legacy proxy. | Final B crop: 5/5 first and 3/4 second waypoints dark within ±3 pts, both before and after uncover. The missed point intersects the visible checkerboard patch; its cause is not established. | No stop on the legacy path. SCK: 0 complete frames; legacy: 21 within gesture interval. |
| Blender 5.3.1 Box Select, 0 pt exposed | First marquee top read as y=386; chose left. Second marquee visibly extends left. | Marquee gone at uncover, as expected for this transient effect. No scene mutation asserted. | No stop on the legacy path. PID tap: 13/13 tagged posts; SCK: 0 complete frames; legacy: 21. |
| Blender, 1 pt × 650 pt exposed, same sequence | Same y=386 decision and leftward marquee. | Same transient result. | No stop on the legacy path. PID tap: 13/13; SCK: 0; legacy: 20. |
| Blender, 1 pt, changed first-drag endpoint | Marquee at y=409; the same classifier chose right and the second marquee extends right. | Transient overlay only. | No stop on the legacy path; SCK: 0; legacy: 21. |

The Blender width pair held B at (−1210, 46), 1110×650 pt, with the opaque level-3 cover resized from 1110 to 1109 pt; the receiver tap saw the same type counts for both. This is a geometric cover measurement, not a raw Blender occlusion-state read. Unlike Krita at 0 pt in the earlier trial, Blender provided readable in-flight pixels even with no exposed area. No queried pointer/button values were instrumented in Blender, and Box Select results do not carry over to the Move gizmo. The harness did not move the real pointer for B; it remained on the A side.

In all four overlaps, A's 15 receipt tuples after the setup enter matched the new A-only control in phase, position and held flag; they include up, the next hover and next down/up. All five runs stored `abcd` and logged no refusal. This does not measure exact timing equivalence or physical IME continuity. The fork is a controlled change in observed geometry, not an autonomous application target or a reproduction of theory's success-rate experiment.

```sh
python3 coordinate_relay_trials.py Krita "$title" overlap .work/held-krita \
  --placement covered --reveal-strip 1 --held-feedback
# Run the listen-only PID tap described in MENU-CONTINUITY.md separately for each Blender arm.
python3 coordinate_relay_trials.py Blender Untitled overlap .work/held-blender-zero \
  --placement covered --held-feedback --fork 0
python3 coordinate_relay_trials.py Blender Untitled overlap .work/held-blender-edge \
  --placement covered --reveal-strip 1 --held-feedback --fork 0
python3 coordinate_relay_trials.py Blender Untitled overlap .work/held-blender-right \
  --placement covered --reveal-strip 1 --held-feedback --fork 1
python3 coordinate_relay_trials.py Blender Untitled a-solo .work/held-blender-a \
  --placement covered --reveal-strip 1 --held-feedback --fork 0
```

Evidence: `.work/held-krita-edge/` and `.work/held-blender-{zero,edge,right}/` hold `proxy-feedback-held.png`, `proxy-second-held.png`, `b-uncovered.png` and timestamped relay/A logs; matching `.log` files record the observed choice and the two PID tap logs end in `-tap.log`. A-only receipts are in `.work/held-blender-a/human.jsonl`. No integration, shared input writes or target modifications are needed.

## Intermediate divergence despite a matching endpoint

The theory team's isolated Tiled test saw 72 micro-move-then-threshold cases with matching final screens but differing intermediate screens. These VM trials inspect individual phases instead of counting a final image match as equivalent behavior.

### Krita: the 3/4 score is not a missing input or a missing stroke in the solo control

Reused the previous 1 pt overlap run and replayed its exact chosen stroke in a fresh 900×650 white Krita document, with the same 40 px brush, 77.7% zoom, cover and background route but no concurrent A drag. The first solo replay reached B's PID tap for all 13 phases. After the second stroke's first drag, all 49 pixels in the ±3 pt square at **(448,510)** were dark. After the next drag to **(425,485)**, that same square had no dark pixels and its minimum value was 128; the arriving drag at (448,510) had not been lost. By up, the other three squares were dark, reproducing exactly the previous **3/4** screenshot result, including the gray faceted patch over that point. The earlier overlap screenshot had the same 0/49 dark pixels at (448,510) even after uncover.

A second B-only replay reproduced the patch, then a normal foreground save to a disposable PPM gave an independent document check. At 77.7% canvas scale with window origin of the canvas near (77,100), (448,510) maps to approximately document (477,528). The exported pixel and its ±3 px neighbourhood were black, and all four requested sites contained black, with a visibly continuous second stroke. The screenshot score measured a presentation discrepancy, not an interpolation gap in the saved solo document. This does not identify the exact Qt/Krita/compositor component producing the patch; the original overlap document was not independently exported. The patch appeared in both the proxy and direct window capture, so a proxy-only scaling error is insufficient to explain it.

### Tiled: the selection is absent in the held proxy and appears on up

Unmodified Tiled 1.12.2, a disposable empty map, Rectangular Select, fixed 1200×650 pt window at (−1230,46) on the 1× virtual display. Compare foreground HID with the existing 1 pt covered relay, first with A dragging and then with A idle. The starting canvas crop was byte-identical to the HID crop. A trial that began with an existing selection was excluded; the subsequent next click cleared it, enabling a clean baseline.

| Sample | Foreground HID, window capture | Background, proxy and direct window capture |
| --- | --- | --- |
| Hover, down, moves +1 pt and +2 pt | No change in the canvas crop | No change |
| First large move (480,290), then (510,315) and (550,350) | First change at (480,290), then growing preview: **123 → 657 → 1,632** pixels changed from hover (420×250 crop at x=430, y=245, maximum RGB-channel delta ≥18) | **0 → 0 → 0** on both background arms; old Quartz proxy shows the blank map |
| Drag up (550,350) | Committed selection | Same canvas crop **byte-for-byte**, **8,751** changed pixels |
| Next hover, click down/up (450,350) | Selection persists through down and clears on click up | Identical per-phase canvas crops, including return to the blank baseline after click up |

The background receiver tap saw all **11/11** phases in each arm, and the correct final selection and next-click effects rule out failure to start or commit the drag as the explanation for this sequence. Tiled's `TileSelectionTool::mouseMoved` uses `QCursor::pos()` for admission and sets a selection preview after admission; release applies and clears that preview. The relay sampled the actual cursor on the A side, far from the synthetic down point, not following B's micro-moves. No getter or selection-preview callback was traced inside Tiled, so the exact admission instant and the boundary between preview generation, window-surface publication and shared capture remain unverified. Both old Quartz proxy and direct window screenshots lacked the held preview, even though the relay logged 30 legacy captures during the overlapping gesture. Thus a stale proxy panel or absence of SCK frames alone cannot account for the result. The B-only arm rules out concurrent A dragging as a necessary cause, but the foreground control also differs in activation and cover.

A received the overlap drag and its up, then hover and the next down/up, and stored `abcd`. Only the isolated foreground reference used normal HID cursor motion; in background trials no intervention moved the real pointer for B. The relay, broker and target apps were not changed.

### Apply the method to an unknown coordinate GUI

1. Stabilize a fresh, matched starting state. Choose a task-relevant crop in window coordinates; compare before/hover baselines across routes before interpreting deltas. Feed the same phase list to each trial, with below-threshold moves, a clear crossing, a held sample, up and a next operation. Sample each phase after a fixed dwell and record both direct and proxy images. Exclude focus chrome, unrelated animation and the cursor from the crop; where they cannot be excluded, repeat baseline samples or report the comparison as indeterminate.
2. Compare each crop against its own pre-action baseline, then compare aligned crops across routes. Report the first persistent divergence, even if the up image matches. For example, extract crop bytes via `ffmpeg -v error -i FRAME.png -vf crop=420:250:430:245,format=rgb24 -f rawvideo -`; compare the maximum channel delta per pixel and report the threshold, affected region and exact equality where applicable. Use phase order rather than assuming timestamp alignment; the proxy and direct snapshots are not simultaneous.
3. Correlate that phase with tagged PID ingress and a fresh legacy-frame record. When available, check a separate state oracle after release (e.g. a document export or the next click's result). A PID tap is not a tool callback; two window captures can both read the same stale surface. Even repeated pixel agreement does not prove internal state equality, and bounded sampling can miss shorter transients. No application-specific hook or real-cursor borrowing is required to flag a difference; diagnosing its exact internal owner can require source or a separate oracle.

Build the standard relay, coordinate fixture and mouse tap as above/in the README. `relay_phase_trials.py APP TITLE OUTPUT PLAN [--overlap]` consumes an array of `[phase, x, y]` records in B-window points and saves paired samples `proxy-N.png` and `target-N.png`. Keep the phase list short enough for the 12 s tap window. The measured plans were:

```text
Krita: hover 245,355; down 270,325; move 285,360 310,343 325,365 475,365; up 475,365;
       hover 470,490; down 470,490; move 448,510 425,485 405,510; up 405,510
Tiled: hover 450,270; down 450,270; move 451,270 452,270 480,290 510,315 550,350; up 550,350;
       hover 450,350; down 450,350; up 450,350
```

Native control, after explicitly activating the same disposable Tiled window and verifying a blank baseline:

```sh
.work/fixture-coordinate coordinate-probe "$pid" "$wid" org.mapeditor.Tiled \
  native-click-trace drag .work/tiled-native.png 450,270 451,270 452,270 480,290 510,315 550,350
```

The foreground probe captures per-event images and clicks at (start X, end Y) after the drag. Evidence: `.work/waypoint-krita-solo/{target-9,target-10,target-12}.png`, `.work/waypoint-krita-solo-doc/`, `.work/waypoint-export.png.ppm` (flat document), `.work/threshold-tiled-{clean,solo}/` and `.work/threshold-tiled-native-final-step-*.png`. The paired Tiled capture at phase 4 shows the first difference, and phases 7 and 10 show the matching committed selection and next-click result.
