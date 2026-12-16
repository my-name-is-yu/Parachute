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
