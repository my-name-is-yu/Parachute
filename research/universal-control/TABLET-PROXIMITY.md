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
