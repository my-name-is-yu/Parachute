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

## Follow-up: HID fields versus window-targeted drag

The listen-only [CGEventTap](evidence/DragTap.swift) sampled two successful foreground HID strokes over the disposable Canvas window. Each stroke had type 1 (down), type 6 twice (dragged), and type 2 (up). The public fields below are those seen at the session tap; the zero window fields there are not a prescription for targeting B.

| Field | Down | Dragged | Up |
|---|---|---|---|
| Event number, button number (left), delta X/Y, instant mouser, subtype, both window-under-pointer fields | 0 | 0 | 0 |
| Click state | 1 | 1 | 1 |
| Pressure | 1 | 1 | 0 |
| Flags | `0x20000000` | `0x20000000` | `0x20000000` |
| HID left state / combined-session left state | true / true | true / true | false / false |
| Canvas `MouseEvent.buttons` | 1 | 1 | 0 |

Mode 7 `drag-fields` sends down, two real `leftMouseDragged` events, and up; it retains the window target and samples the public fields and global button state immediately before posting. Reproduce with `.work/drive 7 drag-fields B_PID B_CGWID A_PID "Parachute Takeover B" 56 412 100,10` at the measured 640×540 fixture geometry. Keep HID posting as a foreground control only. For the tap, run `swiftc evidence/DragTap.swift -o .work/drag-tap && .work/drag-tap` from this directory and park no other windows in the tap's physical fixture region while sampling.

Chromium 159's `components/input/web_input_event_builders_mac.mm` maps `NSEventTypeLeftMouseDragged` to a mouse move with a left button, while `ModifiersFromEvent(NSEvent*)` independently adds the held-left modifier from AppKit's `[NSEvent pressedMouseButtons]`. A down/drag/up type sequence and matching pressure are therefore not evidence that Chromium inferred a held button. The global button states sampled by the sender are supporting evidence, not a direct observation of AppKit's state in B.

The marked-IME batch is inconclusive: A received plain `ka` even after the input source reported Kotoeri Japanese and A's fixture field was focused. The guarded HID composition helper and a desktop-keyboard attempt did not establish marked `か` either. No new gesture was dispatched in any of those setup failures. Neither zero early blur events nor a held move in a non-IME control would count toward the two required A-composing trials.

### What reached B with A on ABC

This is a delivery control, **not** a simultaneous-IME result. Counts below are per route, with two trials for each measured effect. AXPress is a semantic action, not a drag, wheel, or text transport; its text alternatives are compared separately. The [synthetic trial records](evidence/proxy-input-followup.jsonl) include the HID dump, both drag variants, and the text delivery comparison.

| B target | Coordinate → AXPress click / drag / scroll / text | SkyLight click | SkyLight drag | SkyLight scroll | SkyLight Unicode |
|---|---|---|---|---|---|
| Same-PID Chrome | Not run / N/A / N/A / N/A | Not run | Not run | Not run | B **0/2**; A's field changed **2/2** |
| Shadow Chrome | **2/2** fixture button / N/A / N/A / N/A | **2/2** fixture button | See Canvas | **2/2**, page moved 220 px | **2/2**, prepared field |
| Electron | Not run / N/A / N/A / N/A | Not run | Not run | Not run | Not run |
| TextEdit | Not run / N/A / N/A / N/A | Not run | Not run | Not run | Not run |
| SwiftUI custom view | Not run / N/A / N/A / N/A | Not run | Not run | Not run | Not run |
| Canvas in shadow Chrome | No AX element for the Canvas gesture / N/A / N/A / N/A | No independent click trial | Held move **0/2** with the observed HID flag, and **0/2** with the initial non-coalesced flag | Page-scroll result above; no Canvas-specific wheel handler measured | No Canvas text field; fixture field measured above |

| Text route | Shadow Chrome B | Same-PID Chrome B |
|---|---|---|
| `AXSelectedText` | **0/2** observed B input, despite status 0 | **0/2** observed B input, despite status 0 |
| `AXValue` | **2/2** exact B page input | **2/2** exact B page input; A remained the AX input recipient |
| PID Unicode | **2/2** exact B page input to the prepared field | B **0/2**; A received input **2/2** |
| SkyLight window-targeted Unicode (mode 2) | **2/2** exact B page input to the prepared field | B **0/2**; A received input **2/2** despite B's window ID |

The text payload was `にほんご比較`, delivered with ABC selected; this verifies that successful B delivery did not need the Japanese IME. It does **not** verify that A can compose concurrently. For all these controls the sampled front PID and A's AX focused-window title matched A; B's external AX readback returned `window=none`, so AppKit key-window state was **unmeasured**. The separate page and AX logs locate the input effect: the click hit B's button, the partial drag moved B's AX descendant focus to the web area, and same-PID raw Unicode went to A's field. An immediate AX readback of the new `AXValue` showed `exact=false` even where the page reported exact input afterward; AX status alone would misclassify the result.

To reproduce the text comparison with disposable windows, build `swiftc evidence/NeverKeyLink.swift -o .work/never-key-link`, then run `.work/never-key-link B_PID fixture-selected-text B_CGWID` and `.work/never-key-link B_PID fixture-value B_CGWID` against the reset fixture field. For raw Unicode, prepare B's field, re-focus A, and use `.work/drive MODE unicode B_PID B_CGWID A_PID "Parachute Takeover B" X Y 'にほんご比較'` (mode 1 or 2; use `same-window-unicode` instead of `unicode` only when both windows are in the same disposable Chrome PID). Verify the actual A/B page recipient after each invocation.

With the observed HID flag, the sender posted all four events in both trials, with both window fields set to B and the remaining listed fields matching the tap. B observed down, two moves, up in trial 1 and down, one move, up in trial 2. All observed moves had `buttons=0`. The sender sampled both global left states as false throughout. This rules out the public fields tested here as a sufficient fix; it does not prove what AppKit reported inside B or rule out all other delivery routes.

Re-signed LSUIElement Chrome was not retried in this loop: the [previous side probe](SHADOW-ACTIVATION-POLICY.md) did not yield a usable window.

## Follow-up: composition preflight and how Chrome computes held buttons

**The composition preflight is still intermittent.** The [setup-only records](evidence/proxy-ime-preflight.jsonl) are from disposable Chrome A before any same-PID relay. The Kotoeri Romaji Hiragana subsource reported selected, the parent was enabled, and the 50-on palette was disabled in the diagnostic and in successful gated samples. The Romaji IME executable was present at PID 2261 before and after the batch. The requested termination did not clear that PID in the observation window, so this was not a controlled restart. The subprocess's presence and TIS's selected source do not tell us what Chrome's text input context used for a particular keystroke. No separate preference toggle for Romaji/Kana was verified, but the same K/A sequence did produce marked `か` with the Romaji subsource, so persistent Kana mode does not explain the whole batch.

Without the post-selection click on A, the diagnostic helper refused to post (`exit 4`, empty AX focused-window title). With the click it delivered marked `か`. In a subsequent run with no AX focus command and a physical-coordinate click after reselecting Japanese, two preflights composed and confirmed `か` on Return, but the third produced plain `ka`. This disproves refocusing as a sufficient recovery. Selecting Japanese once and reusing it produced marked `か` in one launch, but the guarded confirmation found zero AX windows; a fresh launch of that variant again produced plain `ka`. The zero-window error was a confirmation failure, not a plain-text event. The checked-in selector and guarded HID helper are unchanged from the successful shadow follow-up (`192cb271`): the helper guards on front PID, AX focused window and selected Hiragana, then posts physical K/A keycodes to the HID tap. An input-context or timing mismatch remains possible, but the reason the helper sometimes produces Latin text is unverified. Recovery needs a native marked-text control observed alongside the Chrome fixture, not another assumption that selected TIS source plus refocus establishes composition.

No relay was dispatched in these setup-only runs: **0 usable trials** for same-PID never-key B coordinate → AXPress, AXValue + AXPress submit, SkyLight scroll, or SLPS focus-record + SkyLight Canvas click. There are consequently no new activation, B key-window, input-target, or IME-isolation results for those four cells. ABC and the original disabled parent/palette state were restored.

For Chromium **159.0.8154.107**, the mouse path separates the event's button identity from its held-button modifiers:

1. [`web_input_event_builders_mac.mm`](https://github.com/chromium/chromium/blob/159.0.8154.107/components/input/web_input_event_builders_mac.mm#L398-L423) maps `NSEventTypeLeftMouseDragged` to `kMouseMove` and sets `result.button = kLeft`. The constructor gets modifiers separately. [`ModifiersFromEvent`](https://github.com/chromium/chromium/blob/159.0.8154.107/components/input/web_input_event_builders_mac.mm#L105-L116) does `NSUInteger pressed_buttons = [NSEvent pressedMouseButtons]; if (pressed_buttons & (1 << 0)) modifiers |= blink::WebInputEvent::kLeftButtonDown;`.
2. [`PointerEventManager`](https://github.com/chromium/chromium/blob/159.0.8154.107/third_party/blink/renderer/core/input/pointer_event_manager.cc#L1115-L1146) passes the mouse event through `WebPointerEvent`; its [mouse constructor](https://github.com/chromium/chromium/blob/159.0.8154.107/third_party/blink/common/input/web_pointer_event.cc#L64-L74) copies both the modifiers and `WebPointerProperties`, and sets `hovering(true)`.
3. [`PointerEventFactory::ConvertIdTypeButtonsEvent`](https://github.com/chromium/chromium/blob/159.0.8154.107/third_party/blink/renderer/core/events/pointer_event_factory.cc#L237-L278) uses `MouseEvent::WebInputEventModifiersToButtons(web_pointer_event.GetModifiers())` for hovering events and passes the result to `setButtons`. [The converter](https://github.com/chromium/chromium/blob/159.0.8154.107/third_party/blink/renderer/core/events/mouse_event.cc#L238-L254) maps `kLeftButtonDown` to the left bit. It does not read `WebPointerProperties::button`; setting the drag type or button identity alone cannot make `pointermove.buttons` equal 1 on this path. The factory's non-hovering fallback is not reached by the mouse constructor.

The VM SkyLight export list contains `SLPSPostEventRecordTo`, `SLEventGetEventRecord`, `SLEventRecordPointer`, `SLEventSourceButtonState`, `SLSGetCurrentMouseButtonState`, and `SLSInputButtonState`. Symbol names alone do not establish a target-only state setter. Mode 7 sends focus records through SLPS, **not** mouse records. The source trace explains why a fix must change the held modifiers seen by unmodified Chrome, not just produce `leftMouseDragged`.

## Paired native drag and AppKit button-state control

For the separate [Safari, Electron, and AppKit paired-stroke control](evidence/cross-app-drag-state.jsonl), use `canvas-window-probe native B_ID ax-content paired-private` or `paired-session` on the disposable web fixtures. Both send the same left down, 18 left drags, and up, with one event number, left button number 0, click state 1, pressure 1 until up, and Command only on down. For the AppKit receiver, build `evidence/CommandView.swift`, run it with `--workspace --cross-regular`, and pass inset `0` instead of `ax-content`. Chrome remained foreground in the AppKit control; the receiver was inactive and never key during delivery.

| Receiver | Private-source drag moves | Combined-session-source drag moves | Held state |
|---|---:|---:|---|
| Safari 26.6.2 | 17 | 18 | DOM `buttons=0` on every move and on down |
| Electron 45.7.0 | 18 | 14 | DOM `buttons=0` on every move; down had `buttons=1` |
| AppKit fixture | 10 | 17 | Received actual `mouseDragged` calls, paired event number 2, button 0, click count 1, pressure 1; `NSEvent.pressedMouseButtons=0` and Quartz HID/combined left state false on every callback |

The sender likewise saw both Quartz states false across all six strokes, with no sampled cursor displacement. Fresh marked `か` in A survived each of the four browser strokes until Return; AppKit did not use the IME gate. The fixture disproves the idea that the targeted route rewrites every drag into an ordinary move or that the AppKit held bit is required for all drag handlers. Creating an event with a combined-session source is not the same as updating the session's held state.

Electron 45.7.0 pins [Chromium 156.0.8078.129](https://github.com/electron/electron/blob/v45.7.0/DEPS). Its [Cocoa view](https://github.com/chromium/chromium/blob/156.0.8078.129/content/app_shim_remote_cocoa/render_widget_host_view_cocoa.mm#L1138) builds web mouse events with the [builder](https://github.com/chromium/chromium/blob/156.0.8078.129/components/input/web_input_event_builders_mac.mm#L105), which reads `NSEvent.pressedMouseButtons` for held modifiers independently of drag type and button identity. Upstream WebKit's [macOS mouse event factory](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/Shared/mac/WebEventFactory.mm#L177) also uses [`NSEvent.pressedMouseButtons`](https://github.com/WebKit/WebKit/blob/main/Source/WebCore/platform/mac/PlatformEventFactoryMac.mm#L163) for native, non-touch events. That path matches Safari's result; the exact shipping Safari build was not traced in process. Treat this as a shared OS button-state constraint for the tested non-CDP web paths, not a ban on all native drags. The experiment does not identify whether AppKit implements the query using the HID table or the combined-session table; both stayed false.

## Direct mouse-record delivery

On this macOS build, disassembly showed `SLSEventRecordLength()` returning `0xf8` and `SLEventGetEventRecord(event, buffer, length)` copying that many bytes after checking the length. [Drive.m](Drive.m) uses those exported routines to copy each stamped synthetic mouse event, then passes it to `SLPSPostEventRecordTo` with the window owner's PSN, independently checked against the requested PID. It aborts if the runtime record size differs. The direct route does not issue the mode 7 focus records or call `SLEventPostToPid`.

Run `.work/drive 8 drag-record B_PID B_CGWID A_PID "Parachute Takeover B" 56 412 100,10` against the disposable 640×540 parked Canvas fixture with A on ABC and frontmost. Do not count a zero copy/post status as a drag; verify actual B events and held buttons separately. The generated record is private ABI research, not a shipping input path.

The direct probe completed on the parked shadow fixture with A frontmost and ABC selected: four records (down, two drags, up) each returned `recordCopy=0` and `recordPost=0`, and B received the same Canvas sequence as the mode-7 control. Both routes produced `buttons=1` on down but `buttons=0` on both moves; neither made a held Canvas drag. The mode-8 route left the sampled front PID and A AX focus unchanged. This validates record serialization/posting, not a B-only pressed-button state.

A fresh parked shadow fixture repeated the direct route first, before any mode-7 focus records, with private, HID, combined-session and tagged private sources (`drag-record`, `drag-record-hid`, `drag-record-session`, `drag-record-tag`). All four sequences reached Canvas; every move had `buttons=0`. Both sender button-state samples were false for all events, and the sampled pointer, front PID and A AX focused window stayed unchanged. The tag was visible in the sender's CGEvent before posting; receiver-side tag retention and Chrome's in-process AppKit state were not measured.

## Bounded same-PID composition preflight

The [retry gate](evidence/ime_retry.py) prepares A up to five times, verifies the field cleared before retyping, and requires a fresh page `compositionupdate("か")` with no `compositionend` or blur during that attempt. Plain text and helper refusal are setup failures, not relay trials. The initial run with B created in the background hit the five-attempt cap on two trials each of click, text + submit and scroll; it was stopped after three more plain inputs in the first Canvas setup. This run had **0 usable A-composing trials**. In a separate setup-only run the gate subsequently composed and confirmed `か` three times, after 3, 1 and 1 attempts.

The [ABC controls and direct-record evidence](evidence/proxy-ime-retry.jsonl) keep activation, window key appearance and input recipients separate:

| Same-PID route with A on ABC | B effect | Focus |
|---|---|---|
| Coordinate hit test → validated AXPress | **2/2**, increment button | A kept AX input focus; B's local DOM/AX focus changed to the button. |
| AXValue → AXPress submit | **2/2**, exact synthetic text and form submit | A kept AX input focus; B's local DOM/AX focus changed to Submit. |
| Window-targeted SkyLight scroll | **2/2**, 220 px | A kept AX input focus; no B DOM focus event. |
| SLPS focus record + SkyLight Canvas click | **0/2** Canvas clicks. B's document focused instead. | A blurred and B took the AX input target **2/2** even though the front PID did not change. |

WindowServer recorded two active key-appearance requests for B, during the two Canvas attempts, none in the preceding six controls. These are external appearance records, not in-process AppKit key-window samples. The second Canvas attempt reused B after it had already taken focus once. ABC controls do not establish IME preservation.

After warming the disposable Chrome process with three setup-only compose/Return controls before creating B, the next matrix did reach B with verified marked text in A. The AX point press incremented B's button and AXValue + AXPress inserted the exact payload and submitted B's form. Both wheel trials scrolled B 220 px. In each delivered AX and wheel trial, A remained frontmost with its AX focused window and text recipient unchanged, no blur or early `compositionend`, and a subsequent Return committed `か` in A. The first matrix also had two AX-window lookup failures (one during point-press setup, one at AXValue invocation); these are not successful relay trials.

The Canvas route behaved differently. It produced no Canvas click, but B's document took focus, A blurred, and its `compositionend` arrived before Return. Chrome's front PID and the sampled global pointer did not change. There were active key-appearance requests for B. In the first matrix the second Canvas attempt reused the now previously-key B, so it is a repetition of the focus/IME failure but not a second never-key control.

A fresh Chrome and B supplied the missing controls. Counting only trials with verified composition and a fresh or still-never-key B before dispatch:

| Route | Result while A was composing |
|---|---|
| Coordinate → AXPress | **2/2** delivered with A's mark preserved until Return. |
| AXValue + AXPress submit | **2/2** exact text and submit with A's mark preserved until Return. |
| SkyLight window-targeted scroll | **2/2**, 220 px with A's mark preserved until Return. |
| SLPS focus record + SkyLight Canvas click | **0/2** Canvas clicks; **2/2** took B key appearance and AX input focus and ended A's composition early, with no front PID change. The two counted attempts used different B windows. |

The fresh window logged one active key-appearance request, matching its Canvas focus change. These results do not make a statement about future Chrome-created windows or prove the source of the intermittent IME setup; the warm-up and verified retry are a fixture procedure, not a product prerequisite. ABC was restored.

## Same-PID non-AX click: Command prevents the observed key transfer

Each route used two fresh, parked Chrome B windows, a frontmost A with verified marked `か`, and the same Canvas point. The click variants posted only down/up; the only command-modifier change was `kCGEventFlagMaskCommand` on those two events. No physical Command key was pressed. See the [timestamped results and WindowServer records](evidence/proxy-focus-drag.jsonl).

| SkyLight probe | B Canvas events | A and B focus |
|---|---|---|
| B's two SLPS focus records, no mouse events | None, **2/2** | A retained its recipient and committed on Return; no B active key-appearance request. |
| Plain down/up, no SLPS record | No Canvas click, **2/2** | B requested active key appearance and took AX input focus; A blurred and ended composition early. |
| Plain down/up, SLPS record pair targeting A or a different never-key B | No Canvas click, **2/2 each** | The clicked B requested active key appearance and took AX input focus; A blurred and ended composition early. |
| Plain down/up, B's own SLPS record pair | No Canvas click, **2/2** | Same focus and IME interruption as without the record. |
| ⌘ down/up, with or without B's SLPS record pair | Canvas down/up/click, all with `metaKey=true`, **2/2 each** | No observed B key-appearance request; A preserved its AX input recipient and committed `か` on Return. |

No trial changed the sampled front PID or global pointer. The focus records alone were insufficient to cause the interruption; the plain click sequence without the records was sufficient. This isolates the click path, not the private AppKit selector or the exact down-vs-up boundary. The ⌘ route can reach the fixture without key transfer but is **not** an unmodified click: sites can interpret the modifier (notably ⌘-click on links). It is not a generic fallback for arbitrary controls.

In Chromium 159, [`BrowserNativeWidgetWindow`](https://github.com/chromium/chromium/blob/159.0.8154.107/components/remote_cocoa/app_shim/browser_native_widget_window_mac.mm#L147-L200) has a separate `makeKeyAndOrderFront:` path when its fullscreen toolbar becomes key, not for a normal Canvas hit. [`NativeWidgetMacNSWindow::sendEvent:`](https://github.com/chromium/chromium/blob/159.0.8154.107/components/remote_cocoa/app_shim/native_widget_mac_nswindow.mm#L745-L842) handles a blocked hit on a parent with a child modal by explicitly making the child key; the normal nonmodal branch falls through to `[super sendEvent:event]`. `canBecomeKeyWindow` checks `_preventKeyWindow` and otherwise asks the host; [`NativeWidgetMacNSWindowHost::GetCanWindowBecomeKey`](https://github.com/chromium/chromium/blob/159.0.8154.107/ui/views/cocoa/native_widget_mac_ns_window_host.mm#L1928-L1933) delegates to `Widget::CanActivate`. `orderFrontKeepWindowKeyState` temporarily sets that prevention bit across a Space switch, not as a general mouse-event suppression policy. [`RenderWidgetHostViewCocoa::acceptsFirstMouse:`](https://github.com/chromium/chromium/blob/159.0.8154.107/content/app_shim_remote_cocoa/render_widget_host_view_cocoa.mm#L922-L938) explicitly accepts foreign-posted events when **the app is inactive**; that exception is not reached when the active app owns both A and B. Otherwise it uses `acceptsMouseEventsOption` (normally active-window only). These are eligibility and event-dispatch paths, not evidence that any particular private AppKit `_shouldMakeKey…` selector ran. The observed difference is consistent with AppKit's background-window Command-click convention; the closed-source decision was not traced.

To repeat, load [the Canvas fixture](evidence/canvas-policies.js) after the local [takeover fixture](../concurrent-window-control/takeover-fixture.html). After parking a fresh B and verifying A's mark, run `.work/drive 7 same-focus-probe PID B_CGWID PID "Parachute Takeover B" X Y VARIANT`. Use the Canvas center as window-local `X Y`, and `record-only`, `no-record`, `record`, `alternate:CGWID`, `command`, or `command-no-record` as `VARIANT`. Record the front PID and AX focus before and after the action, and compare key appearance and page IME events between dispatch and the Return confirmation.

## Canvas drag: down flag vs. held-button bit

The [fixture](evidence/canvas-policies.js) records two independent draw policies over the same mouse events: paint when a left down has been received without its up, and paint when the move has `buttons & 1`. Counted trials used A with verified marked `か` and a virtual-display B. The shadow route used `drag-fields`; its same-PID equivalent is `same-window-drag`. Both use mode 7 and the same 100×10 pt delta.

| B | Down-flag policy | Held-button policy | Focus and IME |
|---|---|---|---|
| Shadow Chrome, separate PID, parked | **2/2** drew, two move samples each | **0/2** drew; both moves had `buttons=0` | Front PID, sampled A AX input and cursor unchanged; A committed on Return. |
| Same-PID fresh B | **0/2**, no Canvas down or moves | **0/2**, no moves | B requested active key appearance and took AX input **2/2**; A blurred and committed before Return despite unchanged front PID. |

The shadow route can serve canvases whose handlers recognize a drag from down/up and accept these coordinates; it does not serve handlers that require the browser's held-button bit. This compares two policies, not their prevalence in production sites. A Command-modified drag was not part of this comparison.

## AppKit and Blink read Command from the mouse event

On macOS 26.6.2 (25G83, arm64e cache), `xcrun dyld_info -disassemble /System/Library/Frameworks/AppKit.framework/Versions/C/AppKit` shows this path for an ordinary, non-delayed left mouse-down:

| Cache address | What the instruction sequence shows |
|---|---|
| `0x184B15E90`, `0x184B16220` | `-[NSWindow sendEvent:]` calls `_reallySendEvent:isDelayedEvent:`, which dispatches to `_handleMouseDownEvent:isDelayedEvent:`. |
| `0x184B86E24`–`0x184B86E9C`, `0x184B87038` | The handler saves its event argument from `x2`, calls **instance** `modifierFlags` with that event as receiver, and saves the result. It does not ask the `NSEvent` class for the flags used in this test. |
| `0x184B871FC`–`0x184B87218` | The normal single-click predicate is `clickCount == 1 && (eventFlags & 0x5e0000) != 0x100000`. Command alone clears it, affecting window-ordering and activation branches at `0x184B87290` and `0x184B87558`–`0x184B87580`. |
| `0x184B878C4`, `0x184AE803C`, `0x184AE854C` | A key-change path calls `_changeKeyAndMainLimitedOK:`, whose visibility/eligibility check can tail-call `canBecomeKeyWindow`. There are separate branches for `_isNonactivatingPanel` and the hit view's first-mouse eligibility. |

This is a static trace of the installed AppKit binary (UUID `B6B4BDAD-6428-3E64-8747-275700109B46`), not a breakpoint trace of every window state. `_isNonactivatingPanel` reads bit 7 of `styleMask` at `0x184AE0FC4`–`0x184AE0FC8`; the hit view's first-mouse test is separate at `0x184B878DC`. No `_ignoresActivation` or `_shouldMakeKey…` call was identified on the inspected mouse-down path. For comparison, `_reallySendEvent:isDelayedEvent:` dispatches flagsChanged through a distinct responder route at `0x184B1620C`. This routing alone does not establish that the posted flagsChanged reached B's responder or changed AppKit's current flags.

Chromium 159's [`ModifiersFromEvent`](https://github.com/chromium/chromium/blob/159.0.8154.107/components/input/web_input_event_builders_mac.mm#L87-L118) converts the **instance** `[event modifierFlags]` Command bit into `kMetaKey`. [Blink](https://github.com/chromium/chromium/blob/159.0.8154.107/third_party/blink/renderer/core/events/ui_event_with_key_state.cc#L85-L99) uses that bit for DOM `metaKey`. Chromium gets held mouse buttons separately from `+[NSEvent pressedMouseButtons]`. Command on down can therefore suppress the key transition while a flagless up yields a flagless DOM click, but the page still sees the modifier on **mousedown**.

For key eligibility, Chromium's `_preventKeyWindow` is temporary: the [cross-screen show-inactive branch](https://github.com/chromium/chromium/blob/159.0.8154.107/components/remote_cocoa/app_shim/native_widget_ns_window_bridge.mm#L1017-L1032) orders the window and clears the bit on a Space change. Otherwise the native window asks `Widget::CanActivate` through the bridge. [`BrowserView::CanActivate`](https://github.com/chromium/chromium/blob/159.0.8154.107/chrome/browser/ui/views/frame/browser_view.cc#L3738-L3753) ordinarily returns true; a visible app-modal dialog can make it return false, but also schedules activation of the modal browser. That is not a non-interfering mode. Neither branch establishes a persistent external switch for an ordinary Chrome window that preserves both rendering and Canvas delivery.

The fixture invocation above also accepts `command-down` (private source), `command-down-hid` (HID source), `command-down-session` (combined-session source), `command-down-drag` (two moves with no modifier), and `command-change` (targeted Command flagsChanged before flagless down/up, then flagsChanged release). Changing the event source does **not** imply posting at the HID tap: all variants use the same window-targeted SkyLight route with the same SLPS focus-record pair.

The [modifier trials](evidence/proxy-modifier-ablation.jsonl) each used a fresh B and passed the marked-`か` retry gate. No trial changed the sampled front PID or global pointer.

| Variant | Canvas, two usable trials per variant | Key appearance, AX input target, and IME |
|---|---|---|
| Command only on down, private / HID / combined-session source | Each source produced **2/2** down/up/click. `metaKey` was true on down and false on up and click. | No B active key-appearance request observed; sampled AX focused window stayed A and A committed `か` on Return in every trial. |
| Command only on down, then flagless drag and up | **2/2** down-state draws, **0/2** held-button draws. Down had `metaKey=true`; both moves and up had `metaKey=false`. Both moves had `buttons=0`. | No B active key-appearance request observed; sampled AX focused window stayed A and A committed `か` on Return. One confirmation was recovered from the page log after the immediate readback. |
| Command flagsChanged before flagless down/up | **0/2** Canvas down/up/move; no Canvas `metaKey` sample. | B requested active key appearance and took the sampled AX focus in **2/2**; A blurred and ended composition before Return. |

Sender-side AppKit, HID, and combined-session Command snapshots were all false before down, including after the targeted flagsChanged. This tests the flagsChanged route, **not** a condition with global Command independently held true; B's actual flagsChanged receipt and AppKit key-window/first-responder state were not measured directly. Taken together with the disassembly, Command on down is sufficient without observed global Command. A flagless DOM click is useful for click-only handlers but does not make the down event transparent to the page.

## Guarded relay prototype and operation policy

`Drive.m` mode 7 can route a request carrying a validated PID, CG window ID, expected front PID, window title, and window-local point. The new relay operations are scoped to the disposable `Parachute Takeover B` fixture. They revalidate bounds and the front PID, never activate the target explicitly, and do not fall back to per-PID typing. Pointer routes report posting, not delivery; verify the B-side effect and A's input state separately.

| Request | Prototype route | Limit |
|---|---|---|
| Single click on the known increment button | `relay-click … ax`: hit-test, verify ownership by B's window ID, enabled role/title and AXPress capability; send one AXPress | An AX action's existence does not establish semantic safety; this prototype only approves the synthetic increment button. A failed press is never retried as a mouse click. |
| Single click on a known non-AX Canvas | `relay-click … canvas`: permit Command-on-down as an explicit fallback for a missing hit or an approved container role in B | This policy relies on the caller knowing the surface, not classifying arbitrary content from coordinates. The page still sees Command on down. An AX error other than no value is not treated as non-AX. |
| Canvas drag | `relay-drag … dx,dy`: Command down, flagless drags/up | Use only for a known down-state handler, not a held-button handler. |
| Scroll | `relay-scroll … signed-pixels`: window-targeted SkyLight wheel | Verify actual scrolling; does not take the click fallback. |
| Text replacement or selected-text insertion | `relay-value … text` or `relay-selected-text … text`: set the requested AX property on the resolved focused editor **only if** it belongs to B, is non-secure, and supports the setter | Refuse if only A owns the exposed focused element. AX success and exact immediate readback are reported separately; neither proves an app input event or model update. |
| Explicit two-display fixture approvals | `relay-fixture-canvas … approve` or `relay-fixture-value … text`: resolve a unique named Canvas or editor inside the exact B window's AX tree, with reported bounds containing the request point | Only the disposable fixture is eligible. This is not a generic fallback for a failed hit-test or for an unfocused editor. The original operations retain their stricter hit-test/focus prerequisites. |
| Links, text-field caret placement, double-clicks, right-click/context menus, or unknown controls | No automatic Command-down fallback | Navigation and menus can activate or move the input target. A page can act on modified down even when DOM click is flagless. A double-click has a distinct AppKit click-count predicate. AXPress is not a substitute for coordinate caret placement or text selection. |

For example: `.work/drive 7 relay-click B_PID B_CGWID A_PID "Parachute Takeover B" 62 155 ax`. Use the measured control coordinate, not the example point, in an actual trial. Fixture-only `probe-command-click`, `probe-command-double`, and `probe-right` enable explicit destructive-to-composition controls without adding them to the automatic relay. The custom AppKit receiver is [CommandView.swift](evidence/CommandView.swift); its same-PID target is an ordinary key-eligible window and its cross-app target is a nonactivating panel that cannot become key.

The [new loop](evidence/proxy-command-relay-setup.jsonl) did not reach relay dispatch: disposable Chrome remained on the untitled loopback seed page; an independent HTTP request to the fixture returned 200, while Chrome logged allocator and network-service startup errors. The AppKit fixture did not reach its ready signal in two attempts. A subsequent native batch timed out before the virtual display was ready, so Electron, Safari, and TextEdit did not run. These setup outcomes do not retest the earlier Chrome routes or resolve link, caret, double-click, or menu semantics. No new end-to-end relay result is claimed.

## Same-PID Electron, SwiftUI, and TextEdit

With the Electron synthetic fixture, two launches each yielded one usable coordinate → AXPress trial. The probe resolved the button center, hit-tested at that point and required equality with B's expected AX button. The parked B fixture counter advanced from 0 to 1 in **2/2 dispatched trials**. The sampled Electron front PID, A's AX focused window, and A's AX focused text field stayed the same. A's page reported no early blur or composition end, then committed `か` on Return. The AppKit key window and first responder were not measured directly. A further attempt obtained marked text but was excluded: the hit did not validate, so the probe did not call AXPress. See the [measured trials and exclusion](evidence/proxy-native-relay.jsonl).

On the [native retry](evidence/proxy-native-relay-retry.jsonl), Electron AXValue and SkyLight scroll first stopped after five setup attempts each without verified marked text; a subsequent launch exposed B but timed out resolving A's AX window. An earlier SwiftUI launch could not resolve A's editor rectangle. The later launch did resolve it and dispatched AXValue once: B read back the exact synthetic text, while the sampled front PID and A's AX editor focus stayed unchanged, and A's AppKit key window, first responder, and native marked `か` were still in place after dispatch. The guarded Return helper refused, so next-keystroke delivery and commit were not established. The second AXValue trial, scroll and AXPress stopped at the composition gate. The later TextEdit run matched both synthetic document windows, but A failed the focus check in all five setup attempts; nothing was dispatched. Setup failures are not negative delivery results.
