# AI-owned pointer arbiter (VM only)

The experiment separates four questions: whether the global event can be filtered, whether a panel can receive an owned gesture, whether the human can keep working during the filter, and whether the client can reread a different cursor position. The arbiter is not a product route and does not modify Skydive.

## Conditions

- macOS 26.6.2 (25G83), one VM GUI session, separate physical and virtual displays, an AppKit human fixture and a non-key AppKit proxy. Synthetic human moves/down/drag/up/scroll go to the HID tap; this is not a physical device. A separate synthetic client warps to V and posts the same sequence. Eight client strokes overlap twenty human strokes per arm.
- The HID tap matches the exact fixture sender PID **and** its sequence tag. The annotated tap is an independent, listen-only downstream observation. Unknown input is passed through. Filtering is scoped to the research run; no input or stop control in the stock client is disabled.
- A standalone warp has no tagged event to intercept. A 2 ms timer requests a readback and restores from V to the last sampled human event location; posted events can also trigger a restore in the HID callback. Neither action runs before the original warp or guarantees that WindowServer will not make a later update.
- Explicit sends can be tested with newly constructed SkyLight or public PID-targeted CGEvents, or with a cooperative private pipe into the specific proxy window. The pipe carries a window number checked by the receiver, proxy-local location, event kind, sequence, owned button state, and scroll delta. It updates Parachute-owned state, not AppKit's native button state or a real Chrome window.

## Measured facts

One [calibrated batch](evidence/pointer-arbiter-run.jsonl), with the earlier repeats noted below. Full AI stroke means down, drag, up and scroll with the same sequence. The unfiltered result counts callbacks arriving at the window before the fixture's ownership guard; the owned result counts accepted local updates.

| Arm | Human events | Full AI strokes | Human enter / exit | Physical cursor-absent patch |
|---|---:|---:|---:|---:|
| Human only | 100/100 | — | 1 / 0 | 0/97 frames |
| Unfiltered explicit | 95/100 | 3/8 native callbacks | 44 / 43 | 24/83 |
| Filter, SkyLight re-post | 100/100 | 0/8 | 46 / 45 | 1/116 |
| Filter, public PID re-post | 100/100 | 0/8 | 44 / 43 | 2/118 |
| Filter, cooperative window ingress | 100/100 | 8/8 | 47 / 46 | 2/115 |
| Filter, global cursor reread | 100/100 | 0/8 | 9 / 8 | 0/94 |

- All 40 tagged events in the cooperative arm were observed at HID, none of their original IDs reached the annotated tap, and all 40 proxy updates arrived with the intended coordinates and button state: down and drag held, up and scroll released. A remained key at all 100 deliveries. An earlier cooperative run delivered 39/40 (one scroll missing at HID), yielding 7/8 complete strokes. Neither fresh native re-post route delivered a tagged event to the proxy in the calibrated batch (40 SkyLight and 39 public submissions). A preliminary route that reused the original event exposed original-tag traffic at the annotated tap; fresh events avoided that ambiguity. A successful submission is not proof of delivery.
- The unfiltered arm lost three human ups and two drags. The exact IDs were present at both taps; the annotated handler field named A's window, but neither the AppKit local monitor nor A's view saw them with those IDs. The three missing ups overlapped an AI down/drag sequence: the AI down was annotated 14.6, 25.8 and 15.6 ms before the respective human up's HID observation. The human-only and filtered controls had no missing ups. This rules out the sender omitting **these** ups and A's view alone discarding them, but does not pin down the internal dispatch rule.
- For cooperative delivery, median / maximum: sender log to HID detection **1.324 / 64.618 ms**; matched bare warp to polling detection **2.206 / 7.264 ms**; cursor restore call **0.141 / 1.810 ms**; sender log to accepted proxy update **2.560 / 65.329 ms**. Immediate restore readback matched in 42/42 calls in that arm. Across other filtered arms some restore calls exceeded 50 ms. The short prior timings are not bounds under load.
- On the physical capture, the calibrated absent signature still appeared with filtering, despite a large reduction versus unfiltered. Physical tracking transitions stayed frequent. The stream requested 60 Hz; median adjacent presentation gap was 16.667 ms, maximum 100–183 ms across arms. Neither capture nor restore readbacks establish invisibility or an exact jump duration.
- In the reread arm, all eight pre-click reads returned a physical-side position; the arbiter dropped all 40 matching posts but none qualified for the V target. The global coordinates on the posted events no longer identified the client's intended panel.

## Where the cursor read comes from

On this installed build, `dyld_info -exports` shows CoreGraphics re-exporting `CGEventCreate` as SkyLight's `SLEventCreate`, `CGEventGetLocation` as `SLEventGetLocation`, and `CGSCurrentInputPointerPosition` as `SLSCurrentInputPointerPosition`. Disassembly shows:

- `SLEventCreate` resolves the default source for a null source, calls `SLSCurrentInputPointerPosition`, then writes the coordinates into the new event. `SLEventGetLocation` reads the event record, so a previously created event is a snapshot.
- `+[NSEvent mouseLocation]` calls the same pointer helper through the CoreGraphics re-export, then flips the Y coordinate.
- `SLSCurrentInputPointerPosition` loads the position through `CGSScoreboard`. On first access, `CGSScoreboard` gets event shared memory via the SkyLight server port and caches the local mapping. The exported `SLSGetCurrentCursorLocation(connection, out)` calls that same parameterless pointer helper and does not use the supplied connection ID to select a position.

The per-process mapping is not evidence of a per-connection cursor. Nothing in these three read paths selected a private workspace value. This trace says nothing about other macOS builds, display sessions, or whether an app might use its own cached coordinates.

At runtime the sender and observer had different nonzero connection IDs. All 432 pairs of own-connection vs zero-connection SkyLight reads agreed. Some adjacent APIs disagreed during motion (31 of 432 combined samples), even with the same connection ID; the reads were sequential, not atomic. This does not show a persistent split by connection.

## Inference and remaining gaps

- The reproducible human-up loss lies between annotated observation and AppKit local receipt with the original ID. Shared gesture routing or source-state changes are candidates. The previous experiment did not have sequence IDs at these boundaries, so its specific missing up cannot be attributed retrospectively. The current data do not distinguish broker suppression, changed metadata, dispatch to a different recipient, or coalescing at an uninstrumented boundary.
- Filtering plus a cooperative window ingress can maintain an AI-owned gesture while preserving human fixture delivery in this batch. It does not preserve all human perception, and cannot give an unmodified global-cursor rereader its own values. That would require a different input/read contract; a second event source or a connection ID alone did not suffice.
- Real HID overlap, native per-window held-button delivery, downstream Chrome egress, unmodified Skydive behavior, and device-visible cursor duration remain unverified. Do not use the pipe result as proof that a stock client can operate independently.

## Reproduction

Only run on the isolated VM with its existing Accessibility and Screen Capture grants. This deliberately warps the real cursor. Compile into a persistent directory and use a separate existing writable directory for each batch.

```sh
swiftc -parse-as-library -O research/ai-workspace/evidence/WorkspaceInput.swift -o "$FIXTURE"
swiftc -parse-as-library -O research/ai-workspace/evidence/PointerArbiter.swift -o "$ARBITER"
PYTHONDONTWRITEBYTECODE=1 python3 research/ai-workspace/evidence/pointer-arbiter.py \
  "$ARBITER" "$FIXTURE" "$TAKEOVER_DISPLAY" "$EXISTING_OUTPUT_DIRECTORY"
```

`TAKEOVER_DISPLAY` is the existing persistent helper from `research/concurrent-window-control`. Per-phase traces are saved individually; the runner prints JSON summaries. Each physical SCStream requests 60 Hz with `showsCursor=true` and hashes a fixed patch around the two human test coordinates. A known virtual warp gives the cursor-absent patch hash only when the physical and virtual calibration hashes differ. The patch is not a full-display screenshot and does not measure visibility outside the crop or between frames.
