# Proxy → real app: focus and event routing

These are VM-side relay experiments, separate from the [user's stock-client → proxy observations](HANDOFF.md#for-the-proxy-session). B was parked on an extended virtual display, running unmodified Chrome 159 in a disposable shadow process. A was Chrome in a different PID with native marked `か`. The coordinate probe uses Chrome's local fixture DOM only to obtain geometry; CDP does not deliver the tested actions.

[Trial records](evidence/shadow-policy.jsonl) include the coordinate and foreground Canvas series.

| Route / target | Coordinate click | Canvas drag | Scroll | Text |
|---|---|---|---|---|
| `CGEventPostToPid` with CG window fields / shadow Chrome | Excluded: no marked A input before dispatch | No Canvas event (1 trial) | No scroll (1) | Hardware-keycode form: no input (1). Earlier Unicode-payload path to a prepared field worked **2/2**. |
| `SLEventPostToPid` with window ID and window-local coordinates / shadow Chrome | No count change (1) | No Canvas event (1) | No scroll (1) | Hardware-keycode form: no input (1) |
| Window-only `SLPSPostEventRecordTo` focus pair followed by stamped SkyLight events / shadow Chrome | Count incremented (1) | Down, moves, up reached Canvas (1); both move events had `buttons=0`, so **not a verified held-button stroke** | Not dispatched in this comparison | Excluded: no marked A input before dispatch |
| AX hit-test → expected AXButton → `AXPress` / shadow Chrome | Count incremented (1) | Not applicable to this Canvas | Not tested | Not tested |

In all dispatched rows A's sampled front PID and focused-window title stayed A, no early blur or compositionend was logged, and A committed `か` after Return. B's AX focused element changed from its text field to its button after either effective click, and to the web area after the partial drag. This is **input-target evidence**, not direct observation of `NSWindow.isKeyWindow` or AppKit's first responder. B's external AX window-focus query reported `window=none`; it cannot certify that no transient key change occurred. The successful clicks therefore do not yet establish continuous isolation.

The window-only focus pair was sent with the existing [fixture-guarded `Drive.m`](Drive.m) mode 7; it is not a standalone gesture transport. Mode 7 adds both the focus records **and** additional stamped SkyLight fields compared with mode 2. That comparison does not isolate the effect of either change. The AX hit is an independent counterexample to the claim that B must become the front app for the click to take effect; it does not generalize to Canvas.

To reproduce the coordinate comparison, build `Drive.m` as in [run.sh](run.sh). Use the synthetic fixture titled `Parachute Takeover B`, park it, verify marked text in A, then pass `MODE click B_PID B_CGWID A_PID "Parachute Takeover B" X Y` to `.work/drive`. `X Y` are window-local points including the browser chrome inset, not CSS viewport points. Use modes 1, 2 and 7 separately. For Canvas, replace `click` with `drag`, use an interior Canvas point and append the drag delta (here `100,10`). Refresh B and re-establish A's marked input before each comparison. The helper rejects a changed target rectangle or front PID during dispatch.

**Foreground Canvas positive control:** After clicking B's physical window to activate it, its front PID and AX focused-window title were verified. The Canvas starts at CSS `y=275`; adding the 87-point browser inset puts its bottom at local `y=462`. With the drag starting at local `(56,412)`, the HID control logged down, two moves with `buttons=1`, and up **2/2**. The same generated sequence with plain `CGEventPostToPid` at the same coordinates produced **0/2** even with B foreground. Foreground HID establishes that the fixture can receive a complete stroke; it also shows inactivity alone does not explain the plain PID route's failure. The old `(62,390)` start falls inside the measured Canvas, so don't attribute the earlier no-effect result to a bad coordinate alone.

## Other targets: existing controls and open cells

| Target | What is already measured | What this does not establish |
|---|---|---|
| Same-PID Chrome B | Direct AX click/edit/submit each **3/3** in [the virtual-display fixture](WORKSPACE-STATUS.md#最終順位同じインスタンスと別-pid). A stamped SkyLight Canvas drag series yielded **0/2** effects and **2/2** A blur/early commit; phased wheel was **0/2** effects without IME interruption ([drag](CAPTURE-SWEEP.md), [wheel](WORKSPACE-STATUS.md#最終追試a-がかを変換中に-b-を操作)). | A coordinate AX hit-test, mode 7 and a complete raw gesture matrix in the same browser process. |
| TextEdit B, separate PID | Prior [raw/primer route](UNMODIFIED.md#textedit) selected text by dragging and replaced it in **3/3**, with A's 48 ASCII characters intact and no sampled key loss. | Simultaneous Japanese IME, comparable click/scroll cells or native Save panel completion. |
| Electron B, separate PID | [Two disposable instances](SHADOW-INSTANCE.md#live-copy-and-second-instance-results), no coordinate relay measurements. | All gesture cells. |
| Native custom view | Prior [same-PID AppKit fixture](SAME-INSTANCE.md): events with B's window number entered `NSApplication.sendEvent:`, but keys went to A; raw pointer down moved key to B with no completed Canvas stroke. | An equivalent SwiftUI custom-view capture and gesture test. |
| `NSEvent` via Apple Events | No generic Apple Events command that enqueues an arbitrary `NSEvent` in another app was identified. The AppKit fixture's in-process enqueue above is not an Apple Events result. | A cooperating app could explicitly implement such a command; that would be app-specific, not an unmodified-target transport. |

Prior [unmodified Chrome controls](UNMODIFIED.md#フォーカスprimer-の切り分け) provide a separate complete Canvas result with stamped fields, synthetic focus and primer: **3/3** strokes, **0/3** with either focus or primer alone. They used A's ASCII typing rather than marked input. Keep the two series distinct. Next compare the same Canvas and geometry with raw-only, stamped-only, focus-only and focus-plus-primer, measure left-button state through the full stroke, and pair key-window instrumentation with front PID, AX/DOM focus, and IME logs.
