# Phase 3: unopened cursor-state holdout

Frozen on 2026-12-16T21:22:43Z, before launching the holdout, observing its node tool or reading its implementation/dependencies. Choose the stock Inkscape node tool, which was not used in the earlier Inkscape rectangle-object translation test. The tasks are a node marquee and a drag of a selected node; both start from newly opened disposable SVGs. Use normal UI setup only, then generic coordinate input. Do not inspect receiver internals before recording the holdout result.

## Predictions and decision rules

1. **Marquee vs move:** The Tiled and Blender marquee and the Krita stroke results predict that a background node marquee can commit the same selected nodes as foreground HID. Its held pixels may still diverge: predict the first detectable difference at or after the first supra-threshold move, even if the release and next click match. The prior Blender Move and Inkscape object-translation failures predict node movement is less likely to match than selection: expect the receiver to see the drag but the first moved-node pixels or the final document geometry to differ. A matching held and final node path would falsify this prediction.
2. **Feedback:** At verified 1 pt exposure, predict at least one meaningful held proxy update in either operation. Pick the continuation from a pixel-derived observation during the press, absent from the pre-press frame. Give the foreground control the same resulting coordinate sequence and sample phases. If the planned feature is absent or ambiguous, release without guessing a continuation and report the first missing observation; do not use a post-up/uncover frame as if it were available during the press.
3. **Stage localization:** PID tap arrival supports ingress only. Same-position micro-moves and larger moves bracket the first difference; a committed effect does not locate the start gate. Compare direct target and proxy frames (independent screenshots, potentially a shared source surface), then exported document and the next click. If the held window stays flat, a matched 0 vs 1 pt comparison is useful only with verified cover geometry and consistent identity; a capture or surface problem is not a state-query diagnosis. A cursor-dependent effect is not presumed from endpoint mismatch.
4. **Continuity and bounds:** The foreground HID control uses only the isolated disposable target. The background trial never borrows B's real cursor, holds/replays A input or changes shared pointer/button state. Compare A's receipts and next click against an A-only baseline if the overlap arm is available. Keep all branches separate rather than treating a route switch as a retry after an uncertain effect.

## Execution gate

Before sending or connecting, prove disposable PID, dedicated profile/data directory, unique titled window and attached display/endpoint ownership. No target-outside-Chrome actions, configuration changes, new approvals, or operations on any unverified target. If identity or capture permission cannot be established, report the unexecuted arms and use existing records or offline tests; do not relabel prior data as a new holdout.

## Holdout result: stock Inkscape node tool

Predictions committed in `f148cf0`. No Inkscape internals were read. B was entirely on the 1× virtual display, outside the physical display. The cover measured 1099×650 pt against B's 1100×650 pt, leaving a 1 pt (1 backing px) right strip. The background sender never moved the real cursor to B. Foreground HID is a separate, disposable solo control, not a fallback route.

| Operation | Background via proxy | Solo foreground HID |
|---|---|---|
| Node marquee, A dragging | 11/11 tagged PID arrivals. Canvas did not change on the first 1 and 2 pt moves. The first large move drew a marquee. While still pressed at phase 5, the proxy ROI had 30 changed pixels (threshold 5); the harness chose a move down/right to (393,302), rather than releasing at (376,291). Up selected only the top-right node, at document (305,125); the next click left it selected. | Replayed the chosen path. In a 325×245 RGB canvas crop at (180,210), changed-pixel counts against each route's own hover frame matched on every phase: first large move 59, then 240 and 296 while held, then 232 at up and next click. Same selected node. Corresponding crops were **not** byte-identical. |
| Drag that selected node, B background solo | 11/11 tagged PID arrivals; real pointer outside B and shared left button up throughout. A local highlight changed on down, but the node stayed at its origin through the two micro-moves. After the first large move the proxy showed the displaced node. Up committed it; the next click picked the white background rectangle without reverting the move. | Same displaced node, and same next-click target. The direct canvas crops matched byte-for-byte at the three large drag moves and after the next click, but differed by 70 pixels at up. Both normal UI saves produced byte-identical SVGs with the node moved to (360.80488,64.902439). |

The paired move crops already differed on hover (186 pixels), the earliest sampled visual mismatch. HID showed the node hover before down; background showed its highlight on down. The crops matched once the node moved, so the hover mismatch did not prevent the tested hit, press or commit. Marquee also had a nonzero cross-route hover baseline (77 pixels). Neither baseline is evidence of differing internal hit-test or query values. The expected held/committed geometry failure for move did not occur in this selected-node path, unlike the earlier separate object translation. Do not generalize across tools or to a move while A is holding its button: marquee ran with A held and move ran with A unpressed, so these are not a controlled comparison of shared button state.

A's fixture received its drag up, subsequent hover/down/up and `abcd` in the marquee overlap. No matched A-only run was made here. The legacy proxy displayed both held effects; SCK was not isolated as a separate route and 0 pt was not needed to explain a missing draw in these successful 1 pt arms. Receiver-local getter values, independent hover equivalence, simultaneous move with A, fully covered behavior and marquee-specific SVG export remain unconfirmed. Marquee itself leaves the path geometry unchanged in the captures; its selection oracle is the canvas and node status, not the SVG. The HID move control used UI undo to restore the original path, then reselected it with the same marquee; it was not a newly opened document. The held-image reroute was exercised on marquee only, and the image feature was the operation's own marquee, not an independently moving target.

An external controller can verify a visible starting selection, manage B's exposure independently of A, bracket motion with small and large steps, and continue only after reading the expected held feature. It cannot infer isolated application-wide pointer/button values from that success. If the feature is missing, release and reconcile against the committed state instead of treating ingress as an effect or replaying blindly.

## Reproduce

Run only in the isolated VM with existing posting/capture approvals. Build the virtual-display helper, relay, coordinate probe and mouse tap per [COORDINATE-RELAY.md](COORDINATE-RELAY.md) and [README.md](README.md). Use the dedicated disposable profile and app-id; never reuse an already active instance. Confirm its executable and unique tag, inspect only its `INKSCAPE_PROFILE_DIR` in the process environment, and match its exact PID/window/title against `.work/control --windows` before interacting. Check the virtual-display helper's bounds before placement, then recheck the exact window rectangle and no physical intersection before each run.

```sh
cp phase3-node-evidence/start.svg .work/phase3-nodes-probe.svg
mkdir .work/phase3-node-profile
open -gn -a /Applications/Inkscape.app \
  --env "INKSCAPE_PROFILE_DIR=$PWD/.work/phase3-node-profile" \
  --args --app-id-tag=parachutephase3nodes "$PWD/.work/phase3-nodes-probe.svg"
# Resolve and verify pid and wid as described above, then place the window:
.work/coordinate-relay --place "$pid" "$wid" -1210 46 1100 650
```

On the verified, explicitly foreground target only, fit the page (`5`), switch to Node (`F2`), then select the gray path with an interior click at (329,357). Confirm the node handles and 93% zoom; rescale coordinates if layout differs. The following runs use fresh output directories. After marquee, verify the selected node before starting move.

```sh
python3 relay_phase_trials.py Inkscape phase3-nodes-probe .work/phase3-marquee-adaptive \
  phase3-node-evidence/marquee-plan.json --feedback phase3-node-evidence/marquee-feedback.json --overlap
python3 relay_phase_trials.py Inkscape phase3-nodes-probe .work/phase3-move-back \
  phase3-node-evidence/move-plan.json
```

The feedback rule compares a window-relative region of the held proxy against the pre-action frame. It counts grayscale deltas of at least 24; if the minimum is not met it releases at the last sampled point and sends no subsequent click. It is a generic pixel trigger, not an Inkscape selector or a claim that every pixel change implies success.

After the move and next click, foreground only the verified disposable B, save with normal UI Save, wait for the modified mark to clear, and copy the resulting SVG. Restore original geometry with UI Undo, reselect the path as above, and use the following matched HID control. Save again and compare the two files, and compare per-phase frames after excluding unrelated chrome.

```sh
.work/fixture-coordinate coordinate-probe "$pid" "$wid" org.inkscape.Inkscape \
  native-click-trace drag .work/phase3-marquee-matched.png 318,229 319,229 320,229 376,229 376,291 393,302
.work/fixture-coordinate coordinate-probe "$pid" "$wid" org.inkscape.Inkscape \
  native-click-trace drag .work/phase3-move-hid.png 345,266 346,266 347,266 356,246 380,225 397,210
```

Evidence: [held marquee proxy](phase3-node-evidence/marquee-held-proxy.png), [selection after next click](phase3-node-evidence/marquee-next.png), [held node move proxy](phase3-node-evidence/move-held-proxy.png), [move next click](phase3-node-evidence/move-next.png), [saved SVG](phase3-node-evidence/move-saved.svg) (both saves SHA-256 `0989a5102a1c9b8387e7edc182399c5084d484bb6cb5688412cc58d70307a279`). The evidence directory includes the two background run summaries; full phase sequences and raw taps are under the two output directories above on the VM.
