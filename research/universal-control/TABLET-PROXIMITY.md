# PID-targeted tablet proximity

## Qt gate

The stock Krita bundle's Qt 5.15.7 frameworks and `libqcocoa.dylib` also loaded in a separate diagnostic QWidget process. In the source-compatible [qnsview_tablet.mm](https://github.com/qt/qtbase/blob/v5.15.7-lts-lgpl/src/plugins/platforms/cocoa/qnsview_tablet.mm), `tabletProximity:` inserts/removes the device ID and emits Qt enter/leave. `handleTabletEvent:` returns false for a missing ID, not just an invalid numeric value. The [mouse handler](https://github.com/qt/qtbase/blob/v5.15.7-lts-lgpl/src/plugins/platforms/cocoa/qnsview_mouse.mm) attempts that handler before normal mouse dispatch. That branch is for mouse carriers with tablet-point subtype; a standalone tablet-point handler does not imply the same fallback. The older `--tablet-point` tests had no measured registration or Qt-level witness, so they do not establish a pen-path result.

Verified diagnostic PID, dedicated profile, unique titled window and virtual display before posting. Neither the HID device nor the service inventory showed a digitizer. Only the disposable receiver got the reserved test ID `0xe6a1` / UID `0x504352540001`. Both arms sent the same mouse carriers, ID, coordinates and pressure, followed by the same leave and fresh click. Only the initial proximity enter was added; the baseline waited the same interval.

| Arm | AppKit and Qt observations |
|---|---|
| No enter | AppKit reported the synthetic ID on the mouse carriers. Qt dispatched mouse press/move/release (`source=0`), no tablet stroke. The deliberately unpaired leave still emitted Qt leave; that notification alone does **not** prove prior registration. |
| Enter | Same ID at AppKit and expected UID at Qt: TabletEnterProximity → TabletPress/Move/Release → TabletLeaveProximity. Press/move pressure was 0.498 (requested 0.5) and release was zero. The witness accepts tablet events, so no additional Qt-synthesized mouse stroke was observed. The subsequent same-ID click returned to Qt mouse press/release, verifying that leave removed admission, not merely that a notification arrived. |

## Krita at the virtual edge

Only after the Qt gate passed, tried unchanged Krita with two byte-identical blank 900×650 PPM copies, separate disposable profiles, the 40 px Basic opacity brush, 77.7% fit and the same 1066×650 pt B geometry. The opaque cover was 1065×650 pt on the 1× virtual display; physical intersection was zero. Both arms requested pressure 0.5 while pressed and zero at release. The no-enter arm has one Cocoa proximity line (leave) and no Cocoa tablet point lines; the enter arms log the matching ID, pressure, positions and stroke button transitions between two proximity lines. Krita's logger does not label enter vs leave; these are assigned by the bracketing send order, intervening tablet receipts, the receiver control and the absence of tablet receipts from the post-leave click.

| Arm | Held proxy and decision | Document and next click |
|---|---|---|
| No enter, adaptive | At the same held waypoint (475,365), the legacy proxy ROI changed by **209** pixels (minimum **12**), displaying the stroke. It chose two new moves down/left before release. | Rerouted black stroke and a separate dot at the post-leave next click. **12/12** tagged coordinate carriers reached B. |
| Enter, adaptive | Same event prefix reached B, and Cocoa recorded tablet moves. Already at the first move, the direct window crop showed no trailing stroke comparable to the mouse arm. At the decision phase the direct and proxy frames both showed a starting dab and a brush outline near the waypoint, not a connecting stroke. **11** ROI pixels changed, below threshold. Released in place, verified the leave bracket and withheld continuation and next click. | Saved PPM retained only the starting dab (**372** pixels with red <250). **7/7** carriers reached B. This is not a proxy-only miss or a dropped transport move in this run; the exact stage after Cocoa dispatch was not instrumented. |
| Enter, fixed matched replay | After UI Undo and a verified blank starting frame, ran the no-enter branch's complete coordinate list as a separate predetermined replay, not a retry of unknown effect. The tablet route drew a thinner gray stroke. Intermediate dwell here was 0.28 s instead of the adaptive sample's 0.75 s. | **12/12** tagged carriers. Both committed the path; the saved images were not equivalent (**10,899** versus **19,447** pixels with red <250, including the next click). The post-leave click's separate dot crop was byte-identical in the two files (**1,263** nonwhite pixels). |

The replay disproves a blanket claim that registered tablet motion can only draw a dab. It does not distinguish dwell, prior stroke/undo history or other drawing-state differences. The first adaptive difference was after Cocoa tablet dispatch, visible by the first move and later confirmed in the document. The positive route distinction does not retroactively classify the earlier subtype-only trials, establish physical pen equivalence, or show that tablet input fixes capture or occlusion.

To avoid system-wide injection, A used only event callbacks in its owned, foreground fixture: its local down/move/up and subsequent hover/down/up were recorded. The matched arms had **20/20 identical** local receipt tuples, including A's next click. The shared button remained released and the real pointer stayed outside B throughout; this **does not** measure a physical or HID-held A button or real typing continuity. Inkscape fallback was not run: Qt tablet admission and removal were observed before proceeding to Krita, and the Krita follow-up identified both transitions.

## Reproduce on an isolated VM

Use existing permissions only; do not connect a pen, use an active device ID, or run on somebody's desktop. Recheck the HID inventory, process executable, dedicated profile, actual window title/owner and verified virtual-display bounds for each arm. The witness sender refuses a different executable, PID/window/title mismatch and physical-display overlap. Diagnostic fixtures and documents are disposable; no target binaries, preferences or system settings need to be edited. Build the standard relay/mouse tap and virtual-display helper as in [COORDINATE-RELAY.md](COORDINATE-RELAY.md).

```sh
k=/Applications/Krita.app/Contents
xcrun clang++ -std=c++17 -fobjc-arc -F"$k/Frameworks" -Wl,-rpath,"$k/Frameworks" \
  -framework QtWidgets -framework QtGui -framework QtCore -framework AppKit \
  -framework CoreGraphics QtTabletWitness.mm -o .work/qt-tablet-witness
profile="$PWD/.work/qt-tablet-profile"
mkdir "$profile"
env HOME="$profile" XDG_CONFIG_HOME="$profile" XDG_DATA_HOME="$profile" XDG_CACHE_HOME="$profile" \
  QT_QPA_PLATFORM_PLUGIN_PATH="$k/PlugIns/platforms" .work/qt-tablet-witness > .work/qt-witness.log
# In a separate shell after target verification/placement:
.work/qt-tablet-witness "$pid" "$wid" "$display" no-enter
.work/qt-tablet-witness "$pid" "$wid" "$display" enter
```

Do not proceed to Krita unless the diagnostic trace shows Qt tablet press/move/release and a same-ID mouse click after leave. For each Krita copy, launch the bundle executable directly with `HOME`, `CFFIXED_USER_HOME`, all three XDG directories and `TMPDIR` inside its dedicated profile, and a dedicated `--resource-location`. Use `QT_LOGGING_RULES=qt.qpa.input.tablet.debug=true` and redirect its output to the arm's receiver log. Pre-create its swap directory under the isolated `Library/Application Support/krita`. The direct bundle launch emitted `Fontconfig error: Cannot load default config file: No such file: (null)`; the installed bundle does not contain a base `fonts.conf`, but the verified canvas and exports were available without changing font configuration. Place the two targets serially on the same verified virtual display, keep other windows off the exposed edge, and wait for geometry to settle before verifying and dispatching.

```sh
.work/coordinate-relay --place "$pid" "$wid" -1190 48 1066 650
python3 relay_phase_trials.py Krita "$title" "$out" qt-tablet-evidence/plan.json \
  --feedback qt-tablet-evidence/feedback.json --overlap --tablet-trial "$arm" \
  --tablet-log "$receiver_log" --identity "$pid" "$wid" "$display"
```

For the separate matched replay, restore and verify a blank starting state, then use `matched.json` without `--feedback`. The harness verifies the proximity bracket before sending a new click; if the held feature is missing, it releases and leaves without guessing. Save the verified disposable document with its ordinary UI Save after collecting the screenshots, then copy the PPM before further input.

[Evidence](qt-tablet-evidence/): Qt witness and Krita QPA logs, dispatch/ingress/A receipts, held proxy/direct frames and three saved PPMs compressed losslessly.

## Follow-up: held dwell on fresh documents

The first comparison did not isolate dwell from document history and the
continuation. For the follow-up, each arm starts in a fresh Krita process and
disposable profile with a new blank 900×650 PPM and no Undo. Keep the registered
synthetic device, pressure, brush, virtual 1 pt edge, A fixture and
[fixed plan](tablet-dwell-evidence/plan.json) the same. Stop at the last
move's position; do not add a feedback branch, extra move or next B click.
Change only the programmed wait after move index 6 (zero-based, B position
`475,365`) before capturing that phase and sending release. All other phase
waits stay at 0.28 s. The two window captures occur before release, so the
measured event gap is longer than the programmed wait.

```sh
python3 relay_phase_trials.py "$owner" "$title" "$out" tablet-dwell-evidence/plan.json \
  --overlap --tablet-trial enter --tablet-log "$receiver_log" \
  --identity "$pid" "$wid" "$display" --held-dwell 6 "$seconds"
```

Use one fresh verified profile and document per run, in short–long–long–short
order. Wait for the matching accessibility window to settle before placement
and confirm the exact PID/window/display again after placement. Save through
the verified process's normal File → Save command after leaving proximity and
collecting the frames.

| Programmed wait | Measured last move → release (PID tap) | Receiver | Saved result |
|---|---|---|---|
| 0.28 s (`s1`, `s2`) | 445.9, 441.8 ms | Each: 7/7 coordinate carriers; Cocoa logged 1 tablet down, 4 moves and 1 up between the two proximity lines | Starting dab only, 372 pixels with red <250 |
| 0.75 s (`l1`, `l2`) | 900.7, 910.6 ms | Same coordinates, pressure, phase sequence and Cocoa route | Starting dab only, 372 pixels with red <250 |

No dwell-dependent difference was detected at the sampled phases. In both
conditions the first move (index 3) already had a moving brush outline but no
trailing mark; the dab stayed in place through release. The direct capture's
thresholded canvas crop (x=250, y=304, 245×92; grayscale <220) matched across
all four runs at each phase from down through up. The proxy showed the same
held dab/outline; the whole-window images are not asserted to match. All four
saved PPMs were byte-identical, including the pixel payload of the previous
adaptive dab-only run. The former matched replay's gray line therefore
cannot be attributed to the shorter wait alone in this fixed-plan setup.
The first missing effect is stroke extension after Cocoa's logged tablet
dispatch, not a missing coordinate carrier or a proxy-only failure. Krita
brush handling and internal focus were not instrumented.

In all four runs, the cover was 1065×650 pt over the 1066×650 pt target on
display 2 (1×), with no physical-display intersection. The cursor stayed
outside B and the shared left button stayed released at relay posts. A's 15
local receipt tuples matched across runs, including release and next click;
this is not an OS-key-window or a physical input continuity test.

The optional same-Krita, two-window `FocusOut` test with pre-press pen moves
at 470/870 ms is reported separately below. The dwell here follows a
**pressed** move and precedes release, not a second pre-press move.

[Follow-up evidence](tablet-dwell-evidence/) contains the phase plan,
direct first-move and held captures, held proxy captures, timing and identity
traces, QPA logs and losslessly compressed saved PPMs.

## Same-process focus: B pen hover with A focused

Krita 5.3.5, two new disposable processes (one per arm), each with two
top-level windows in that **same** PID. B was a fresh white 900×650 PPM on
virtual display 2. A was a separate new document on display 1 with Select All
active and AX focus on a non-text `AXGroup`. Verified that B had AX focus,
then raised A and verified that A had it before sending proximity enter and
two zero-pressure pen moves to B. This establishes loss of B's externally
observed window focus, not receipt of the B canvas widget's `QEvent::FocusOut`.

| Programmed move gap | Measured PID-tap gap | Before press | At B press |
|---|---:|---|---|
| 470 ms | 474.4 ms | Both tablet moves logged with zero pressure and no buttons. AX focused window A after each move. | Cocoa logged the tablet down; AX focused window B. |
| 870 ms | 876.7 ms | Same. | Same. |

The foreground **process** stayed Krita. The two windows' native title-bar
button colours swapped from A to B in both trials after the press, consistent
with an OS key-window change. Neither `NSApp.keyWindow` nor the private
CanvasSwitcher, its input-widget check, timer, or internal canvas focus was
read directly. The AX observations are discrete samples and do not exclude
transient changes. No 470/870 ms difference was observed at those samples.
The upstream [CanvasSwitcher](https://github.com/KDE/krita/blob/master/libs/ui/input/kis_input_manager_p.cpp)
arms on widget `FocusOut` and distinguishes hover from press/release; the
press result does not establish that the hover threshold fired.

The focus guard stopped **at press** in both trials. It sent only a matching
pen-up at the press position and proximity leave for cleanup; Cocoa logged
both. No drag continuation or next click was sent while preserving A.
B's after images were byte-identical and contained a single dab. A's
selection outline was still visible; after explicitly re-raising A as a
separate recovery step, Deselect was enabled and pressing it through AX
disabled it in both runs. This shows selection survival and an action after
recovery, not uninterrupted A next-click delivery. The real pointer did not
move and the shared button state stayed released; the parked pointer happened
to be inside B, so pre-press admission with the pointer outside B is untested.

### Reproduce on the isolated VM

Launch with a new short-path dedicated profile as above, using the exact
blank filename `focus-b.ppm` and `QT_LOGGING_RULES` containing
`qt.qpa.input.tablet.debug=true;qt.qpa.events.debug=true;qt.qpa.window.debug=true`,
redirected to `$profile/krita.log`. Recheck the HID inventory and verify PID,
executable, profile, window and display identities before operating. Use
Window → New Window and File → New for A, place B at `(-1190,48)` on display
2 and A at `(35,90)` on display 1. After creating the blank A canvas, raise B
then A via AX, Select All in A, and verify the non-text focused element and
that Deselect is enabled. Wait for A's title to settle and take both before
captures. Use a fresh process and documents in the other arm.

```sh
xcrun swiftc -swift-version 6 -D COORDINATE_RELAY -parse-as-library \
  Control.swift KritaFocusProbe.swift -o .work/krita-focus-probe
.work/mouse-tap "$pid" 7 > "$tap_log" &
.work/krita-focus-probe "$pid" "$a_window" "$b_window" 1 2 \
  "$gap_ms" "$profile" "$a_exact_ax_title" > "$probe_log"
```

Capture A and B before any recovery. A nonzero exit with `axWindow=B` at
`press` is the measured guard stop; do not rerun or send a next click to
make the arm complete. Check the QPA bracket and tagged tap, not the post
trace alone. [Evidence](krita-focus-evidence/) includes both arms' focus
samples, PID ingress, receiver logs, selection recovery and window images.
