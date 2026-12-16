# Real-cursor borrowing (degraded experiment)

This is not receiver-local virtualization or a broker route. Run only in a disposable GUI session with a physically idle mouse and synthetic targets. Do not use while a person is working.

For each synthetic drag sample, the diagnostic warped the shared pointer to the sample's global position, posted the existing targeted event, waited 34 ms, and tried to restore the pointer before taking the receiver window snapshot. It did not borrow for down or up. The sender checked foreground, the expected cursor position, and the primary three button states before each warp/restore; it refused to start if the HID moved-event idle interval was under a second. The matched control parked on the same owned human fixture pad and did not warp during the gesture. The logged interval is between post-warp and post-restore readbacks, not the duration of a receiver getter invocation. There was no cursor hiding, overlay, disassociation or session setting change.

| Receiver | Sampled jump from the human pad | Borrow interval | Human pad hover enter/exit during gesture, borrow vs control | Receiver effect |
|---|---:|---:|---|---|
| Blender 5.3.1 | 925–979 pt | 38–43 ms | 4 exits and 4 enters vs 1 exit | From Z=0, borrowed drag reached **+1.6879 m** (matching the earlier foreground HID final value); stationary pointer at the human pad produced **−20.595 m**. Position readback alone does not establish equivalent capture semantics. |
| Tiled 1.12.2 | 508–579 pt | 39–41 ms | 3 exits and 3 enters vs 0 | Both routes ended with the same visible rectangle. The rectangle was already present and the stationary pointer was far beyond the admission threshold, so this does not show that borrowing was necessary or improved selection. |

All seven borrow/restore pairs returned to the starting coordinate in readback. Both apps' two arms preserved 70/70 synthetic foreground characters, with no observed foreground switch, key-state loss or AX focus notification. The hover exits/enters are actual human-side tracking callbacks, not merely receiver notifications. They prove that borrowing disrupts hover routing even with an idle human mouse. Pixel-visible hover flicker and cursor appearance were not recorded directly: the screenshots capture the receiver window and exclude the system cursor. The jump metric measures the global pointer's location, not the onscreen visibility of each jump.

**Synthetic overlap:** In a separate arm, the harness posted one tagged absolute HID move 12 ms after entering the first borrow window. The destination was an unobscured point 18 pt to the right of the initial pointer in our owned foreground pad. The pad received the matching marker and location in **both 1/1 trials** (one per receiver). The restore guard did not warp back over the move, sent the targeted up, and ended each receiver gesture as incomplete. Human typing was 70/70 in both arms. This is zero lost **tagged absolute moves in two attempts**, not a physical relative-movement or event-stream guarantee. A real relative move may instead land near the borrowed coordinate; behavior in that case remains unmeasured.

## Reproduce

Build the probe fixtures as in [README](README.md). Reset Blender to Z=0 before each arm and verify the pre-gesture screenshot; use a disposable Move gizmo scene. For Tiled use a disposable map with Rectangular Select active.

```sh
python3 focus_stock_trials.py .work/borrow-blender Blender Untitled org.blenderfoundation.blender \
  drag 660,459 660,434 660,410 660,384 660,356 --minimal --diagnostic borrow
python3 focus_stock_trials.py .work/borrow-tiled Tiled untitled.tmx org.mapeditor.Tiled \
  drag 500,286 530,307 570,329 592,344 --minimal --diagnostic borrow
```

Use fresh output directories and repeat with `--diagnostic borrow-control`, then `--diagnostic borrow-overlap` for the separate guarded-move test. Evidence: `.work/reset-blender-borrow{,-control}*`, `.work/idle-Tiled-borrow{,-control}*`, and `.work/guard-{blender,tiled}*`.
