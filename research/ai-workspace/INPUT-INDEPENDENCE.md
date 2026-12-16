# Same-session input independence

## Measured facts

See [the handoff](HANDOFF.md#isolate-both-directions-of-interference) for the evidence from stock Skydive and Codex at `ad747e2`. The VM client below is a differential test of input routes, not a Skydive emulator.

In the [initial VM batch](evidence/workspace-input-initial.jsonl), the human fixture stayed frontmost. Idle and 24 overlapping synthetic keydowns both allowed a complete non-key proxy click. Physical-side synthetic mouse activity moved the sampled Quartz position off the intended virtual-side point before the click. The route that reread that position sent its down/up to the physical fixture instead; the replay that used the original explicit coordinate reached the proxy on down but did **not** preserve the gesture: its delivered drag and up appeared outside the proxy. Posting an explicit absolute point to the session tap does not confer gesture ownership.

On this build, the external activation request returned true but left the human frontmost at the checkpoints, so that arm is not evidence about a successful activation. A window-targeted SkyLight move and the semantic AXPress/AXValue pair reached the proxy without sampled cursor movement; the initial window-targeted down/drag/up sequence was not received as an accepted gesture. AXValue was read back from the same draft field.

The cursor-excluded window screenshot's byte hash and the selected AX role/title/value tuples changed after proxy work and matched before and after a subsequent human-only mouse-and-key block. OS tracking callbacks could still change without changing pixels or AX values.

In the [tagged follow-up](evidence/workspace-input-owned.jsonl), the proxy rejected an unowned drag while held; its owned down and up both retained `(190, 90)`. A still missed one synthetic mouse-up relative to three downs, so this isolates proxy state, not the human's OS gesture. The AX client found the button by AXPosition and confirmed the element by AX hit test, then pressed it and set/read back the draft, with no sampled cursor movement and 24 A keydowns. The custom draft-selection action is exposed in AppKit but was not invoked cross-process. The stamped window-targeted sequence made no accepted update in this version; it does not establish held drag/scroll or explain whether targeting, event metadata, or the ingress tag was responsible. A positive external activation request still didn't change frontmost; a separate cooperative self-activation did. When the panel's app became frontmost, the panel remained non-key and received the click, but A received zero of the 24 posted keydowns. The follow-up's first capture returned ScreenCaptureKit `-3812`; the two later images and AX trees matched across the human-only block.

### Restoring an already-parked minimized window

In the [restore-context batch](evidence/workspace-restore-context.jsonl), previously-key Chrome B was minimized and its membership read back on V's Space before restore. The installed Parachute status menu's visible AX descendants were present immediately before and after the AXMinimized write in four IME-gated trials. Chrome stayed sampled frontmost. In all four, WindowServer recorded requests for both active key and main appearance for B, and A blurred and ended its composition. The first test key after menu dismissal was observed in B in one of the two trials that sent it; the other had no page keydown. AX focus was B in one post-restore sample and unavailable in the other three. The snapshots bracket the operation but do not prove uninterrupted private AppKit menu-tracking state.

The inactive-Chrome arm had zero verified inactive restores. Clicking a standalone control, requesting its own activation, and opening Finder all failed the sampled foreground gate. The fallback restore is cleanup/control, not an inactive-Chrome result. Pre-activation A was Chrome in these attempts; a positive cross-app IME preservation claim would require a fresh marked-input gate in the actual frontmost app before restore.

## Conditions and interpretation

- Separate standalone AppKit processes in one VM login: a physical key window with a synthetic key-event receiver, and a non-key virtual panel. The first experiment was not Chrome and did not test ongoing Japanese composition; it isolates routing, not text correctness. Keyboard and mouse were isolated as separate interference arms. The mouse source posted synthetic Quartz events at the HID tap, not physical hardware input.
- Reread versus explicit coordinates is the control against attributing every miss to frontmost/key transfer. The cause of the reread-route miss is the position used by **that sender**. Event counts vary in the mouse arms, but there is no tap-to-dispatch correlation here to attribute dropped callbacks to coalescing rather than hit testing, delivery or gesture capture.
- Cursor readings are sampled, not proof of no transient macOS changes. Screenshot equality covers these snapshots only, not intervening frames, display-level capture, or stock-client image acquisition.
- Producer-side event tags in the tagged probe are fixture diagnostics, not authentication or a way to alter the stock client's inputs. A product path would need an explicit ingress contract and safe cancellation. A new target/client or workspace transition must invalidate gesture state rather than keep a global pressed button.

## Unverified

Stock Skydive's interruption trigger, its API choices, stock selection of AX custom actions, real HID concurrency, raw keyboard or IME delivery to a workspace, and sustained target-side Chrome gesture ownership. No global cursor or GUI-session state is virtualized on behalf of an unmodified client by this prototype.

## Reproduction

From the repository root in the research VM, using existing Accessibility and Screen Capture grants:

```sh
swiftc -parse-as-library -O research/ai-workspace/evidence/WorkspaceInput.swift -o "$PROBE"
PYTHONDONTWRITEBYTECODE=1 python3 research/ai-workspace/evidence/workspace-input.py \
  "$PROBE" "$TAKEOVER_DISPLAY" "$EXISTING_OUTPUT_DIRECTORY"
```

`TAKEOVER_DISPLAY` is the existing persistent virtual-display helper from `research/concurrent-window-control`. Run only on the isolated VM; the sender deliberately posts synthetic physical-side input and may request foreground transfer. Use a dedicated writable output directory. The runner cleans up its helper processes and caps snapshot requests at 14 seconds.
