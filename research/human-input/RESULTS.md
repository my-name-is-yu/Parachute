# Human-input virtualization — Chrome drag in the same GUI session

**The §7 synthetic interaction worked.** With the real system cursor on the extended display, Chrome A on the primary display selected exactly `青い空に白い雲が流れる` (anchor 4, focus 15 in the fixture text node) while a nonactivating panel accepted three real-system-cursor clicks. Two delivery paths produced the correct selection **3/3** and the AI clicks **9/9**: Chrome DevTools Protocol (CDP) and stamped, window-local SkyLight. CDP preserved Chrome's DOM button semantics; SkyLight did not. Neither result is a stock-Skydive coexistence result.

## Measured facts

Apple Silicon VM, macOS 26.6.2 (25G83), Chrome 154.0.8037.93; primary 1600×1200, extended `CGVirtualDisplay` at (−1280, 0), 1280×720. Three interleaved repetitions per route, fresh disposable Chrome profile each time. All arms had the same 11 human waypoints (move, down, eight drags, up). For the overlap, the AI target acknowledged down/up in three slots inside the intended human gesture; the working routes had a nonempty selection reported before the first AI click and a Chrome mouse-up after the last. The AI target had no relationship to Chrome A's renderer.

| Human route / AI route | Exact selection | AI clicks | Unmatched human events / 11 | Drag callbacks with wrong `buttons` / 8 | Human samples where system cursor left AI waypoint / 11 | First selection-marker frame, ms | Probe CPU / RSS |
|---|---:|---:|---:|---:|---:|---:|---:|
| Native / none | 3/3 | — | 0 | 0 | — | 47.1 (40.8–60.9) | 2.60% / 38.3 MiB |
| `CGEventPostToPid` + window fields / native | 0/3 | 9/9 | 11 | — | 0 | — | 3.40% / 38.5 MiB |
| Stamped `SLEventPostToPid` + window-local location / native | 3/3 | 9/9 | 1 (pre-down move) | 8 | 0 | 38.5 (35.3–49.9) | 1.90% / 38.5 MiB |
| HID tap rewrite / native | 0/3 | 9/9 | 7 | 0 of matched drags | 10 | 54.6 (46.7–62.0), partial selection | 2.10% / 38.6 MiB |
| Native / targeted SkyLight to owned panel | 3/3 | 9/9 | 0 | 0 | —; human cursor sample error 0 pt | 42.3 (33.7–46.9) | 1.15% / 38.4 MiB |
| CDP / native | 3/3 | 9/9 | 0 | 0 | 0 | 39.5 (39.0–44.7) | 1.70% / 38.6 MiB |

- **Geometry and focus:** 0 pt maximum error for matched Chrome event waypoints in all delivered arms; 0 pt sampled overlay-hotspot error and 0 pt sampled native AI click aim error. Chrome stayed frontmost at checkpoints with no page blur in all 18 runs. Before cleanup, native, SkyLight, inverse, and CDP had one DOM mouseover, zero mouseleaves, and hover still active in **3/3** each. Rewrite produced two mouseovers and four mouseleaves per run; it left a partial selection and missed the human mouse-up. PID never established hover/drag; the successful AI clicks in that arm are not concurrency successes. The native and inverse arms each had one extra move callback per run.
- **Button independence:** SkyLight's eight DOM motion callbacks advanced Chrome's selection with `buttons=0`; neither SkyLight nor CDP set the WindowServer left-button sample for the human gesture. CDP explicitly supplied the renderer's button mask and reported `buttons=1` for all eight drags. The inverse route preserved the native Chrome button state while the targeted panel handled independent clicks. It targets a panel owned by the probe, not arbitrary AI windows.
- **Presentation:** A separate CDP run captured the physical display crop during overlap; the selected range and I-beam overlay are visible in `.work/overlay.png`. This is one frame showing the overlay, not proof of no transient flicker or third-party cursor-shape parity. The fixture chooses I-beam intentionally.
- **Recovery:** Independent Python watchdog killed the input helper with **SIGKILL** mid-native drag while the system left-button latch was set. A fresh helper checked the same Chrome PID/window and physical location, released the latch, delivered one new Chrome recovery-button click, verified no button remained held, and restored the system point from and to **(10, 10)**. The ordinary harness restored the starting position in **18/18** runs. There is no physical-input seizure or cursor hiding in that harness. Losing the fixture identity aborts recovery posting rather than sending a global release to an unrelated window. Recovery of an arbitrarily killed runner, system services, or a physical device grab is not implied.

The table shows medians of three; frame times also show ranges. Point error matches DOM coordinates against the requested viewport points, not against an independent hardware sensor. The frame clock is first drag post to first ScreenCaptureKit callback with a color-calibrated selection marker; the marker changes on the first nonempty selection. It is neither display scanout nor input-to-photon latency. CPU is the median of per-run `ps %cpu` samples for the probe; RSS is median sampled peak. Neither includes Chrome, WindowServer, the Node CDP process or Python. Load varied and no route is ranked by the small timing differences.

## Broader probes and decision

| Rank / approach | Measured evidence and next discriminant |
|---|---|
| **1. Renderer-local human stream, real AI cursor** | CDP was the only tested AI-real-cursor route with exact text, complete callbacks and correct DOM button mask. Works inside this disposable browser tab, not on Chrome toolbar/native UI, Finder or OS gestures. Next: test click/drag on canvas, native drag-and-drop boundaries and real device sourcing, then compare with an opt-in app adapter. |
| **2. Inverse: native human gesture, targeted AI** | Preserved the complete human control path and passed the overlap. Try it with a separate-process target and drag capture, then keep the native cursor with the human throughout gestures wherever the AI ingress permits it. No mid-gesture handoff. Not transparent to a stock client that insists on the real cursor. |
| **3. Window-local SkyLight** | The strongest non-browser-specific candidate: native Chrome selection succeeded without shifting Quartz, but missing move/button semantics rule it out as a native-equivalent input layer today. Bisect window fields, stamping and recipient drag state with sender/recipient button snapshots; use canvas DOM button behavior as the next failure gate. |
| **4. In-process adapter** | A dylib loaded via the loader into the harness's own unhardened binary. With its AppKit window key and Quartz on V, both direct `NSWindow.sendEvent:` and `NSApplication.sendEvent:` delivered down/drag/up at the programmed window-local positions, with global buttons **0**. The programmed enter, move, and exit did not reach the view. This is a plausible per-app adapter, not proof of native tracking, nor injection into Chrome or a stock client. Installed Chrome has hardened runtime/library validation. |
| **5. HID virtualization / association** | The non-seizing IOHID manager found no raw mouse/pointer device; a distinct simple HID event-system client listed one pointer-class service out of five. Entitlement-free virtual HID creation returned null (SDK documents a virtual-device entitlement); no reports were injected. Monitor/filter symbols resolve, but ordering and the ability to consume before WindowServer were **not tested**. Global cursor disassociation/reassociation returned 0 in the foreground fixture, with no raw motion input. A second device is not evidence of a second seat. |
| **6. Cursor/window-server ownership** | `SLEventPost`, `SLEventPostToPid`, `SLEventPostToPSN`, window owner, connection-property setter and cursor-seed probes resolved. The tested names for connection-local position, direct window/connection post, and private mouse capture did not. Name lookup is neither an ABI check nor proof of absence under other names. A physical-ID hide returned success while Quartz was on V, and the global visibility sample changed 1→0. It was still 0 immediately after show, and 1 after warp-back and settling. The active fixture's local I-beam setter was also reflected by the system cursor query. Prefer overlay with the system cursor left visible on V until a display-selective rendering route is proven. |

**Inference, not a product conclusion:** A practical architecture can keep separate *application* gesture state without a second native OS cursor. The unresolved problem for general third-party apps is native tracking and global gesture/shape queries, not just getting an event to the right coordinate. For arbitrary system UI, use an isolated GUI session/VM as the quality floor and compare it against per-app adapters and the native-human hybrid. Do not deploy speculative connection-property writes, interpose anything into hardened Chrome or stock Skydive, change SIP/TCC, or bypass stock stop/steering. If stock pauses on observed human input, that is a compatibility result.

## Reproduce

Run only in an isolated, unlocked macOS VM with normal Accessibility, Input Monitoring and (for capture) Screen Recording grants. Keep physical inputs idle, and leave other experiments and stock clients stopped. The runner builds with Xcode command-line tools; CDP needs Node with built-in WebSocket (measured with Node 24). Chrome must be at the normal `/Applications` path.

```sh
cd research/human-input
mkdir -p .work
python3 -B run.py --output .work/matrix.jsonl
python3 -B run.py --output .work/visual-trial.jsonl --runs 1 --modes cdp --snapshot .work/overlay.png
python3 -B boundaries.py --local
```

Use fresh output paths for each run. Ctrl-C asks the runner to stop; the child deadline is 16 s and the hold arm verifies the crash path separately. `boundaries.py` bounds its own optional fixture and never submits raw HID reports. [metrics.jsonl](metrics.jsonl) contains the 18 runs plus the separate recovery record and summary; the runner's unfiltered JSONL additionally contains all DOM, tool and display-position samples. The additional probes are recorded in [boundaries.jsonl](boundaries.jsonl). For external testing use the [real-Mac checklist](REAL-MAC-CHECKLIST.md).

## Phase 3: gesture state follows the real button in Chrome

The fixed Chrome fixture compared targeted SkyLight PID delivery, a flags-word change, explicit event number/button number/subtype, the annotated-session tap, PSN delivery, and direct event-record copy/post. Click state and pressure were already stamped in the baseline. All six kept the exact Japanese selection (**18/18**) and the three overlapping AI clicks (**54/54**), but none delivered the pre-down move (**0/18**) or fixed the eight drag callbacks with `buttons=0` (**144/144**). There were no post errors, sampled cursor leaks or focus changes in those arms. Successful record copying and posting did not imply native capture.

The dual-drag control uses the same human SkyLight posting code but replaces AI clicks with one HID drag: AI down **before** human down; three AI drag callbacks while the human drag is held; AI up **after** human up. Chrome reported `buttons=1` for all eight human drag callbacks, with the global left-button latch sampled held on each one. The missing pre-down move persisted. This is evidence that the live latch influences Chrome's emitted mask, not that Chrome consults a particular API internally. The change also alters the AI event stream, so it is not a single-bit intervention. None of these arms demonstrated private WindowServer capture or separate hardware button latches.

The matching Chromium tag explains the distinction: [Cocoa forwards the accepted event through `WebMouseEventBuilder::Build`](https://github.com/chromium/chromium/blob/154.0.8037.93/content/app_shim_remote_cocoa/render_widget_host_view_cocoa.mm#L1219-L1224). [The builder sets the drag's left `button` from the event type, but builds its modifiers from `+[NSEvent pressedMouseButtons]`](https://github.com/chromium/chromium/blob/154.0.8037.93/components/input/web_input_event_builders_mac.mm#L84-L121), and [Blink derives DOM `buttons` from those modifiers](https://github.com/chromium/chromium/blob/154.0.8037.93/third_party/blink/renderer/core/input/mouse_event_manager.cc#L89-L103). The source plus the dual-drag result explains why stamping a button number is not enough. We did not instrument the installed binary to confirm these calls at runtime. The move failure is distinct: the owned AppKit tracking callback also did not fire, even when the window was key. We have not isolated whether the targeted move is dropped before AppKit dispatch, or rejected by tracking/hit-testing in the recipient.

| Chrome human / AI during dual drag | Exact selection | Missing human events / 11 | Wrong drag masks / 8 | AI drag callbacks / 3 | Paired AI down/up |
|---|---:|---:|---:|---:|---:|
| SkyLight / HID | 3/3 runs | 1 | 0 (global left button held by AI) | 3 | 3/3 runs |
| CDP / HID | 3/3 | 0 | 0 (explicit CDP mask) | 3 | 3/3 |
| HID / SkyLight to owned panel | 3/3 | 0 | 0 (native human hold) | 3 | 3/3 |

These are interleaved synthetic streams against a renderer and an owned panel, not two simultaneous native AppKit capture sessions. An AI completion in this table is a paired down/up acknowledged by the panel, not a click performed during the hold. The Phase 2 click experiment remains the separate click reference.

The private entry point named `SLSEventPost` did **not** resolve on this OS; `SLEventPost` did, but its private ABI was not called. `sky-annotated` uses the public annotated-session post, not a direct `SLEventPost` call. We tested copying and resending the OS's event record, not editing undocumented raw byte offsets. Window-number/PID metadata was exercised; no verified connection-local capture setter was found. We did not alter Chrome, TextEdit, Finder, SIP, or TCC. The in-process result below is only from the owned fixture.

### Capability map

**Native-equivalent** below means parity for the named fixture's measured output, not for the entire app. **Degraded** means the route delivered useful input but failed a measured native gate. **Unsupported in the tested configuration** means no useful outcome under the measured setup; it does not claim universal impossibility. Unmeasured cells are not failures.

| Interaction | Real/HID pointer | Targeted SkyLight | Public PID | AppKit in-process shim | CDP |
|---|---|---|---|---|---|
| Chrome selection + overlapping AI clicks | Native selection reference; no two-native-stream control | **Degraded:** exact 18/18, AI clicks 54/54; move and button-mask gaps | **Unsupported:** 0/3 selections, 0/33 callbacks (Phase 2) | Not tested in Chrome | **Native-equivalent** on fixture DOM gates; Phase 2 exact 3/3 and AI clicks 9/9 |
| Chrome selection + overlapping AI drag | **Native-equivalent for selection and mask** with targeted AI panel; exact 3/3, but one extra move per run | **Degraded:** exact 3/3 and correct held mask only with real AI down; missing move | Unmeasured | Unmeasured | **Native-equivalent** on fixture DOM gates; exact 3/3 and 9/9 AI drag callbacks |
| TextEdit Japanese selection | Reference: exact 3/3 | **Native-equivalent for selection result only:** exact 15/15, no sampled cursor movement from V; hover and focus transitions beyond frontmost readback unmeasured | **Unsupported in this fixture:** 0/3 selections | Not tested in TextEdit | Outside route scope |
| AppKit content down/drag/up | Reference: 3/3 sequences, buttons 1/1/0 | **Degraded:** 15/15 sequences, 0/0/0 buttons, sampled cursor stays on V | **Unsupported in this view:** 0/9 callbacks | **Native-equivalent for event coordinates and held mask only:** 3/3 sequences at programmed points, 1/1/0 buttons, independent logical location and I-beam query | Outside route scope |
| AppKit pre-down tracking / tooltips | Entry callback 3/3; tooltip visibility unmeasured | **Unsupported for tested pre-down entry:** 0/15; tooltip unmeasured | **Unsupported for tested entry:** 0/3 | **Degraded for the whole pointer stream:** forged move reached no view in 3/3; query override does not render the real cursor | Outside route scope |
| AppKit synthetic phased/momentum wheel callbacks | Reference: 18/18; phase 1/4/8 and momentum 1/4/8 | **Native-equivalent at callback level:** 90/90 with matching phase, momentum and delta, cursor on V; no physical trackpad or rendered-scroll claim | **Unsupported in this view:** 0/18 | Unmeasured | Unmeasured for phases/momentum |
| AppKit titlebar move | Reference: expected (+75,+45) pt in 3/3 | **Unsupported in this fixture:** (0,0) pt in 15/15 | **Unsupported in this fixture:** (0,0) pt in 3/3 | Unmeasured | Outside route scope |
| Resize, Finder drag/drop, `NSDraggingSession`, menus/Dock/popups | Unmeasured here | Unmeasured | Unmeasured | Unmeasured | Outside native UI scope |

The owned shim overrides `+[NSEvent mouseLocation]`, `+[NSEvent pressedMouseButtons]`, and `+[NSCursor currentCursor]` while dispatching forged `NSEvent` objects through `NSWindow.sendEvent:`. It restores all original implementations; Chrome and system processes were not injected. A constant returned I-beam is not per-app cursor rendering, and the move failure shows that these three overrides do not reproduce native tracking by themselves. No explicit enter/exit injection or capture forgery was measured in Phase 3.

TextEdit was frontmost on the primary display. Before each arm, AX reset the insertion point to UTF-16 range `(19, 0)` and verified it; AX then read the result of the posted drag. This negative control mattered: an earlier run reused the previous selection, making PID posts appear to pass. With readback after reset, PID left `(19, 0)` in all three trials, while all five SkyLight variants and all three HID controls selected `青い空に白い雲が流れる` at `(4, 11)`. The maximum distance from the virtual cursor waypoint during targeted holds was **0 pt**, versus **1005.3 pt** in the native controls. This does not establish TextEdit's received button mask, independent native capture, or overlap with live AI input.

### Architecture recommendation

1. Prefer the native-human route when AI can use CDP, an application adapter, or measured targeted delivery. Leave physical hit-testing, cursor shape, acceleration, IME, tracking, and momentum on their original paths. A successful content drag is not a reason to switch a whole app to targeted events.
2. When AI must hold the real cursor, start only on a gesture boundary and virtualize the human path only where it has passed the relevant interaction gates. Keep a separate button mask, pinned target window/PID and display generation per stream. Renderer-local CDP is the strongest measured substitute; do not use the AI's coincident physical hold as a substitute for independent button state.
3. Treat titlebar/resize, OS menus, Dock, native drag sessions and opaque popup tracking as ownership boundaries until tested. Do not steal the cursor mid-gesture. If an essential operation requires the real cursor while the other stream needs it too, use separate GUI sessions/VMs or defer the AI operation. Deferral is not full simultaneous-work equivalence.

Phase 3 commands (same isolated VM and grants, fresh path each time):

```sh
mkdir -p .work/phase3
python3 -B run.py --output .work/phase3/chrome.jsonl --modes native sky sky-flags sky-meta sky-annotated sky-psn sky-record sky-dual cdp-dual alternative-dual hold
python3 -B native.py appkit --output .work/phase3/appkit.jsonl
python3 -B native.py textedit --output .work/phase3/textedit.jsonl
```

Run serially. The native runner starts a disposable AppKit fixture or launches TextEdit only when it is not already running, opens a uniquely named synthetic document and checks its PID/window and AX value before posting. Use Ctrl-C to stop, with a separate per-trial watchdog restoring the cursor and clearing a latched button on the experimental display on timeout. The native runner does not install a tap or intercept hardware input.

The Chrome matrix exited 0 with **30/30** normal restores; the separate hold trial deliberately killed the helper (status −9) and verified one fresh click, released buttons, and cursor restore. The AppKit and reset-controlled TextEdit matrices exited 0 (**24/24** and **21/21** trial exits) and restored `(10,10)` with no sampled left-button latch in every trial. A forced crash was verified only in the Chrome hold arm, not in the new native runner.

## Phase 4: logical geometry works; logical pointer queries still do not create tracking

### Capability map additions

Same VM; three runs per route. The geometry fixture was a frontmost, owned, resizable AppKit window. For each geometry run, three requests translated logical deltas to the original window's position or size. The native control used three separate HID strokes with the same endpoints. At the final waypoint the move was `(+75,+45) pt`, or the resize was `(+75,+45) pt` with the origin fixed.

| Interaction / route | Result | Measurement |
|---|---|---|
| Titlebar move / native HID | Reference | **9/9** exact readbacks; median **63.4 ms** (59.0–68.4) |
| Titlebar move substitute / AX position | **Native-equivalent geometry only** | **9/9** exact, 0 pt cursor displacement from V at readbacks; **6.6 ms** (3.5–16.5) |
| Bottom-right resize / native HID | Reference | **9/9** exact readbacks; **134.9 ms** (127.6–145.9) |
| Bottom-right resize substitute / AX size | **Native-equivalent geometry only** | **9/9** exact, 0 pt cursor displacement from V at readbacks; **7.5 ms** (4.1–18.0) |
| Owned AppKit tracking / forged enter, move, exit | **Unsupported by this dispatch path** | Explicit `NSWindow.sendEvent:` with an owned `addTrackingRect` tag and subclassed `mouseLocationOutsideOfEventStream`: **9/9** location-query samples correct at the programmed points, **0/9** view callbacks, cursor unchanged at `(-640,360)` |
| Gesture-boundary handover / native HID move | **Native delivery, single owner** | **3/3** received a native AppKit enter or move. V → primary: cursor sample **4.2 ms** (3.8–4.4), first tracking callback **4.6 ms** (3.9–6.3); warp back to V **0.19 ms** (0.13–0.20), 0 pt return error |

Geometry timing is from operation issuance to the first matching WindowServer bounds readback, not to paint. Native starts at down and includes the programmed 55 ms down-to-drag delay; the AX setter starts directly at the geometry change. The figures are not an AX-vs-native responsiveness comparison. The AX arm addressed this process's own window through AX and did not enter a native drag or live-resize session. Snap behavior, redraw, app constraints, and a simultaneous AI gesture were not measured. The handover timings start with an idle button state and exclude waiting for a gesture to finish, app activation, menu acquisition, and visual latency; hardware input stayed idle.

The tracking dispatch test adds an independently correct window-local cursor query to the Phase 3 class-query shim evidence. It does not prove the OS cannot route forged tracking events: it shows that this override plus a forged legacy tracking tag did not reach this view. Modern `NSTrackingArea` and `cursorUpdate:` were not independently forced. There was no tooltip-rendering check.

### Boundaries and next discriminants

- **Chrome, TextEdit, Finder:** signature inspection showed installed Chrome has hardened runtime and library validation, TextEdit is platform-signed, and Finder is platform-signed with library validation. SIP stayed enabled. No third-party or system process was injected or re-signed, so these are signature observations, not measured loader failures. The clean comparison for native Chrome tracking is an instrumented Chromium build compiled from source: put the logical state provider at the Cocoa event builder and hit-testing call sites, then compare `buttons`, pointer capture across sibling widgets, and tooltip presentation with the Phase 3 controls. CG/Carbon state interposition and independent concurrent native capture remain unmeasured.
- **Window operations:** AX geometry updates are an option when the interaction needs a position/size result, not when it needs native drag/resize semantics. Private SLS window-drag APIs and in-process native window drag were not exercised. Next test AX on a separate-process disposable document, then check resize callbacks and constraints while the AI pointer moves.
- **Dock, menus, popups, drag-and-drop:** Dock and Finder were observed as separate platform processes. This says nothing about a particular menu or popup's dispatch owner. No `NSDraggingSession` overlap, Finder/TextEdit drop, AX-driven menu/Dock action, or popup handover was verified. The AppKit handover result is a lower-scope routing measurement, not a system-menu result. Treat these as native-ownership boundaries pending a per-surface test; defer or isolate the AI if the human already needs the real pointer.

Reproduce with a fresh path in the isolated VM:

```sh
mkdir -p .work/phase4
python3 -B native.py geometry --output .work/phase4/geometry-tracking.jsonl
```

The geometry/tracking matrix exited 0 with **18/18** normal restores to `(10,10)` and no sampled held button. This matrix was not visually verified.

## ChromeLab: the shim loaded; the copied browser did not load the fixture

On the same VM, copied installed Chrome into `~/repos/ext/ChromeLab.app` and ad-hoc signed that copy. The browser and framework both reported `flags=0x2(adhoc)`, in contrast to the installed browser's `0x12a00(kill,restrict,library-validation,runtime)`. The installed bundle was not changed.

`DYLD_INSERT_LIBRARIES` loaded the dylib into the browser process. The runner observed `{"ready":true,"pid":9271}` on the private Unix socket and checked it against the spawned browser PID. The acknowledgement is sent after the AppKit swizzles are installed; it does **not** demonstrate that Chromium called them during input. There was no dyld error and no reason to patch a Mach-O load command.

| Boot control | Result before any human or AI event |
|---|---|
| Installed Chrome; no shim | Requested the loopback fixture and posted **5** telemetry rows by the first successful readback. |
| Ad-hoc copy; no shim | DevTools listed the fixture URL with an empty title, but the server saw **0** requests and **0** telemetry rows during a six-second comparison. |
| Ad-hoc copy with shim; sandbox retained | PID handshake succeeded in the first two launches; the fixture readiness gate expired before input. Removing the injection environment from the browser's child launch environment did not fix readiness. |
| Ad-hoc copy with shim; explicit no-sandbox control | PID handshake succeeded; fixture readiness still expired with **0** human events posted and **0** AI actions. |

Literal diagnostics: `Trying to load the allocator multiple times. This is *not* supported.` and `RuntimeError: Chrome fixture did not load`. The allocator warning also appeared in earlier successful installed-browser runs, so it is not a verified cause. The copied browser without the shim emitted `Tab Killed` at comparison shutdown; that line is likewise not evidence of the initial failure. The copy fails the fixture gate without the shim, and the sandbox-off control did not recover it. The signing change and bundle relocation were not isolated from one another.

**Capability map:** injection startup is demonstrated on this disposable copy. Arms A (human drag with real button released plus AI clicks) and B (human hover during a real AI drag) are **both unmeasured**, not 0%-successful gestures. The first trial stopped before the input stage, so the direct renderer-view dispatch variants did not execute either. No tooltip or visual result.

`ChromeLab.mm` contains the browser-process-only shim and logical-query telemetry. `run.py` exposes `shim-click`, `shim-hover`, and their `-view` variants. Use the isolated VM only and the explicitly named copy with a disposable profile. The raw boot comparison and shim logs are in `.work/phase5/`. The diagnostic no-sandbox option applies only to the copied browser, not the normal Chrome modes.

## Entitlement repair and Chromium snapshot fallback

`codesign -d --entitlements -` showed `allow-jit=true` on the original Chrome renderer and GPU helpers but no entitlements on the first ad-hoc copy. The deepest-first re-sign restored `allow-jit` and added `allow-unsigned-executable-memory` and `disable-library-validation` from `ChromeLab.entitlements`. The shim acknowledged the PID and the renderer and GPU processes were observed alive, but the repaired copy still ended at `RuntimeError: Chrome fixture did not load`. No matching report was found in the user or system `DiagnosticReports` directories. Deep verification still reported `a sealed resource is missing or invalid` in `GoogleUpdater.app/Contents/Helpers/GoogleSoftwareUpdate.bundle`. Neither that resource error nor missing JIT entitlements is established as the cause of the fixture failure.

The fallback was Chromium **162.0.8221.0**, Mac_Arm snapshot revision **1774315**, downloaded unmodified from the snapshot endpoint. Its executable reported `flags=0x20002(adhoc,linker-signed)` without runtime. The sandbox stayed enabled. An early snapshot run loaded the page but disconnected on the first shim event. Crashpad captured two faults with the instruction and link registers inside the shim's recursive button interpose. The framework-specific lookup replaced the self-resolving fallback. No Mach-O load commands were patched.

The first input matrix found a repeatable 56 pt vertical discrepancy between posted points and DOM points on both routes. The matrix below uses the explicitly measured `--shim-screen-y-offset 56` as a fixture calibration, not a general geometry solution.

| Arm and route (three runs each) | Human outcome | AI outcome |
|---|---|---|
| A: `NSWindow.sendEvent:` | Exact `青い空に白い雲が流れる` at 4→15 in **2/3**; `buttons=1` on **24/24** drags with real button released at dispatch; pre-down move **0/3** | **9/9** clicks, **6/9** during an observed selection |
| A: direct `RenderWidgetHostViewCocoa` | Same exact selection **3/3** and mask **24/24**, including pre-down move **3/3** | **9/9** clicks during the observed selection |
| B: `NSWindow.sendEvent:` | **0/33** DOM moves; no `mouseover` or CSS `:hover` | **9/9** drag callbacks |
| B: direct `RenderWidgetHostViewCocoa` | **33/33** trusted DOM moves with `buttons=0` and CSS `:hover`; `mouseover` in **3/3** | **9/9** drag callbacks |

In the failed window-route A trial, the probe estimated the viewport origin at Y=308 rather than Y=252, and the fixed +56 pt calibration overshot the target by 56 pt. The rest of the A trials and all direct-view B trials reported 0 pt maximum error for matched coordinates. In B, **30/33** direct-view moves matched trusted hover with the real button held; the first move in each run preceded AI down. All **12/12** trials restored the cursor normally, with no sampled cursor leaks during the gestures. These are Chromium renderer results, not AppKit tracking-area parity, a rendered title tooltip, independent system drag capture, arbitrary apps, or stock Skydive coexistence. The AppKit getter was exercised; no drag or move was observed reading the CoreGraphics interpose, and Carbon equivalents were not tested.

Reproduce in the isolated VM with a fresh output path. Use the pinned revision; `LAST_CHANGE` moves and the calibration may not transfer.

```sh
ls "$HOME/repos/ext"
curl -fL https://commondatastorage.googleapis.com/chromium-browser-snapshots/Mac_Arm/1774315/chrome-mac.zip -o "$HOME/repos/ext/chromium-1774315.zip"
ditto -x -k "$HOME/repos/ext/chromium-1774315.zip" "$HOME/repos/ext/chromium-1774315"
mkdir -p .work/phase6
python3 -B run.py --chromium-snapshot 1774315 --shim-screen-y-offset 56 --runs 3 \
  --modes shim-click shim-hover shim-click-view shim-hover-view \
  --output .work/phase6/chromium-verified.jsonl
```

The watchdog has a separate shim recovery path for a browser that disappears. It only posts a release at the owned virtual waypoint, and never sends a recovery click when the browser is gone. The final matrix was not visually verified and does not exercise forced shim recovery.

## Phase 7: Chromium lease loss, cursor, wheel and native UI

Same Chromium snapshot and isolated VM. The runner kept the browser alive, terminated the process holding the controller socket with SIGKILL during a selected drag, and sent a separate native move/down/up to the recovery button. Chromium reported synthetic mouse-up followed by a trusted native button click in **3/3**. Browser stderr printed `chrome-lab: controller loss release=1 realButtons=0` in **3/3**. Each command renews the 1.5 s held-stroke receive lease; EOF also ends it. No forced browser-process crash or deliberately wedged main thread was tested. A shim that crashes its host cannot restore that browser's editing state.

| Interaction | Observed | Boundary |
|---|---|---|
| Cursor artwork (I-beam, hand, E–W resize, arrow) | Hooked `NSCursor` set/push, sent TIFF and point-space hotspot to the overlay. Native vs injected image digest matched **12/12** second samples and **0/12** first samples on entering a zone. | Late updates are real: the first reply used the previous artwork. VM backing scale was 1×; Retina and output pixels were not compared. The original setters still run, so global shape isolation is not established. |
| Browser title tooltip | An initial native screenshot visibly showed `Parachute title tooltip`; the paired direct-view screenshot showed CSS hover without a tooltip. | Neither screenshot in the repeat showed the tooltip; OS prompts overlapped the fixture. Native presentation was observed once, not reproduced reliably. See `.work/phase7/ui-shim-tooltip-{native,view}-1.png`. |
| `scrollWheel:` | AppKit view received **18/18** requested deltas plus `phase` and `momentumPhase`: 1/4/8 in each sequence. Each page saw two trusted 24 px wheel deltas and scrolled 48 px. | This did not establish renderer/compositor momentum parity; the other phase/momentum events produced no extra DOM deltas in this fixture. |
| Context menu, real-cursor handover | **3/3** trusted DOM `contextmenu` events and Chromium-owned menu-layer windows. Median **201.3 ms** from handover start to window readback (191.2–265.6 ms), including the programmed 60 ms pause and polling; Escape sent only while Chromium remained frontmost. | Not a two-pointer menu route, not input-to-paint. |
| HTML5 DnD | `dragstart` **3/3** from direct view and **3/3** from native synthetic input; all six ended with `dropEffect=none`, no correct drop. | The native positive control did not complete, so this does not isolate the shim as the cause. `NSDraggingSession`, Finder and TextEdit destinations unmeasured. |

The 21-trial matrix reported **21/21** normal cursor restores. Use fresh result paths:

```sh
mkdir -p .work/phase7
python3 -B run.py --chromium-snapshot 1774315 --shim-screen-y-offset 56 --runs 3 \
  --modes shim-fault-view shim-wheel-view shim-cursor-native shim-cursor-view \
          shim-menu-native shim-dnd-native shim-dnd-view --output .work/phase7/final.jsonl
python3 -B run.py --chromium-snapshot 1774315 --shim-screen-y-offset 56 --runs 1 \
  --modes shim-tooltip-native shim-tooltip-view --output .work/phase7/tooltip-final.jsonl
sh platform-signatures.sh
```

`platform-signatures.sh` inventories macOS security posture without changing it. TextEdit and Finder were platform-signed; Finder had library validation and SIP was enabled. None of those static checks proves a particular loader refusal. No SIP/AMFI change, loader bypass or system app injection was attempted. A separate Electron download was blocked by the release query's HTTP 403, and no Electron binary was installed locally.

## Phase 8: What generalizes without changing the app bundle?

Reviewed `d5c2f4d` without switching branches. Universal-control's `StateProbe.swift` used a local down/up latch to paint even when AppKit and CG held-button queries reported zero. `RoutingProbe.swift` showed that arrival at an app and window is not sufficient: first-mouse policy, key responder state, and tracking-loop delivery still matter. The untouched CotEditor holdout verified **2/8** semantic operations with **6/8** pre-dispatch refusals. Use observable, interaction-specific capabilities rather than treating a successful post or a correct selection as proof of independent state.

| Route | Measured result | What the result does not establish |
|---|---|---|
| Unmodified TextEdit; stamped SkyLight with private, combined-session and HID-system event sources | Exact selection **18/18** from an AX-verified empty range; **0 pt** sampled real-cursor displacement from the virtual waypoint. AI panel held the real button for **72/72** drag samples across nine held trials; it was released for **72/72** samples across nine idle trials. | Selection succeeded under both conditions, but there was no in-process query of the state TextEdit actually read. Hover/native tracking and system drag-and-drop remain unmeasured here. |
| Unmodified installed Chrome; same three source states | Exact selection **18/18**, no sampled system-cursor leaks, but pre-down move missing **18/18**. All **72/72** human drag callbacks carried `buttons=0` when the real button was released; all **72/72** carried `buttons=1` during the real hold. No source choice reversed that result. | The source ID on the event does not isolate the state Chromium consumes on this route. This does not rule out other WindowServer connections, event APIs or dispatch paths. The Chrome runner also uses the selected source ID for its AI posts; the real latch is measured, not inferred from that ID. |
| Unmodified installed Chrome; targeted hover with private source | **0/33** trusted human moves reached the page; all **9/9** AI drag callbacks arrived. | This rules out this hover route, not a missing human button mask in a delivered hover. |
| Unmodified Chromium snapshot; AppKit hit-test inside the opt-in shim | AppKit selected the Chromium content view without a class-name check. Exact selection **3/3**, human drag buttons=1 **24/24**, AI clicks **9/9** during observed selection; trusted CSS hover with human buttons=0 for **30/30** AI-held moves, AI drag callbacks **9/9**. No sampled cursor leak or coordinate error. | This is class-agnostic targeting, not a general tracking engine. It retains Chromium-only launch gating and fixture calibration, and only the Chromium renderer was tested. It pins direct callbacks to the hit view, not to a WindowServer capture. |
| Direct Chromium class-lookup control, same run | Hover **30/30** during AI hold. Exact selection **2/3**; one trial showed a **56 pt** mismatch. | Both shim variants use the same fixed offset; the result is not evidence that hit-testing corrected geometry. |
| Platform apps | TextEdit exercised without injection. Finder and Safari reported platform signatures and library validation; Notes reported a platform signature but not library-validation flags. | Static classification only for Finder, Safari and Notes. No runtime loader tests and no user data opened. |

The smallest common mechanism that worked inside Chromium was **hit-test + captured view + dispatch-scoped state queries**. The smallest common mechanism without injection was **stamped delivery + independent effect readback**; it gives useful selection but not isolated hover or button state. Prototype the former next on an opt-in non-browser receiver with an AppKit tracking loop before claiming cross-app support. Do not infer per-app injection coverage from signatures or bypass a loader refusal to make a capability appear supported.

Reproduce with fresh paths:

```sh
mkdir -p .work/phase8
python3 -B native.py textedit --source-overlap --output .work/phase8/textedit.jsonl
for state in -1 0 1; do
  python3 -B run.py --source-state "$state" --runs 3 --modes sky sky-dual \
    --output ".work/phase8/chrome-$state.jsonl"
done
python3 -B run.py --chromium-snapshot 1774315 --shim-screen-y-offset 56 --runs 3 \
  --modes shim-click-hit shim-hover-hit shim-click-view shim-hover-view --output .work/phase8/hit.jsonl
python3 -B run.py --runs 3 --modes sky-hover-dual --output .work/phase8/chrome-hover.jsonl
```

## Phase 8 follow-up: signing controls and browser drag/drop

VM: macOS 26.6.2 (25G83), SIP enabled. The launch probe tested an owned executable and an owned, inert dylib that emits a marker when loaded. None of the three variants used a library-validation exception.

| Target | Launch without DYLD environment | Launch with `DYLD_INSERT_LIBRARIES` |
|---|---|---|
| Owned ad-hoc, no hardened runtime | Main entered, exit 0, empty stderr | Marker and main both observed, exit 0, empty stderr |
| Owned ad-hoc, hardened runtime | Main entered, exit 0, empty stderr | Main entered but no marker, exit 0, empty stderr |
| Owned ad-hoc, hardened runtime with `get-task-allow` | Main entered, exit 0, empty stderr | Main entered but no marker, exit 0, empty stderr |

The hardened results are silent non-loads, not loader crashes or measured debugger failures. The probe does not distinguish at which policy stage the request was omitted. It did not set session-wide launch environment, use root attaches or remote threads, patch Mach-O load commands, or replace app bundles. TextEdit, Finder and Safari were not launch-injection targets; the prior signature inventory is not runtime evidence.

| Runtime and route | Observed |
|---|---|
| Installed Chrome, **without shim**, synthetic system-pointer route | **3/3** trusted HTML5 drops with the exact payload, and `dragend.dropEffect=copy`. The fixture explicitly agrees on the copy operation and the native arm dwells 600 ms inside the target before releasing. This rules out a blanket VM limitation on synthetic HTML5 drop. |
| Chromium snapshot, native synthetic pointer with shim loaded | **2/3** dragstarts, **0/3** drops. In both started attempts, drag tracking left the page and ended before the cursor reached the destination even though the real button was still sampled as held. An ordinary mouse-up later reached the drop element. This does not isolate the cause from build, geometry, or loader differences. |
| Chromium snapshot, direct-view route | **3/3** dragstarts, **0/3** drops, no DOM `dragenter` in these runs. |
| Chromium snapshot, dedicated title tooltip affordance | Native tooltip visibly present in **3/3** captures after a 1.5 s dwell. Direct-view route reached the intended button in **2/2** valid captures; neither showed a tooltip. One more direct-view trial exited during setup (status 3, no capture). Screenshots: `.work/phase9/controls-shim-tooltip-{native,view}-*.png`. |
| Electron 45.7.0, owned offscreen fixture via Electron's debugger API | One run: exact Japanese drag-selection (4 → 15), trusted CSS hover with `buttons=0`, 48 px scroll, and a trusted exact drop from `Input.dispatchDragEvent`. This is a renderer positive control without in-process injection, native tracking, OS drag capture, tooltip presentation, or simultaneous AI input. |
| Owned plain AppKit dispatch control | Both `NSApplication.sendEvent:` and `NSWindow.sendEvent:` delivered down/drag/up at requested local coordinates with the system cursor fixed on the virtual display; **0/6** requested enter/move/exit callbacks. Global buttons were **0/6** across delivered callbacks. This control has no swizzles and does not test text selection or wheel behavior. |

The aggregate Chromium snapshot runner exited 1 for the failed tooltip setup, not because an operation-level drop gate fired. The new `native-dnd` arm is gated on a single trusted drop with an exact payload. Firefox and the Chromium shim on Electron and plain AppKit were not tested.

```sh
mkdir -p .work/phase9
python3 -B boundaries.py --launch-policy
python3 -B boundaries.py --local
npm install --prefix .work/phase9 --no-audit --no-fund electron@45.7.0
.work/phase9/node_modules/.bin/electron "$PWD/electron-control.cjs"
python3 -B run.py --runs 3 --modes native-dnd --output .work/phase9/stock-dnd.jsonl
python3 -B run.py --chromium-snapshot 1774315 --shim-screen-y-offset 56 --runs 3 \
  --modes shim-dnd-native shim-dnd-view shim-tooltip-native shim-tooltip-view \
  --output .work/phase9/controls.jsonl
```

## Phase 9: Simultaneous input outside the Chromium snapshot

Arm A is synthetic human drag-selection through the shim while AI clicks with the real pointer on the virtual display. Arm B is synthetic human hover while AI holds and drags with that pointer. The shim socket handshake identifies the main process; it does not measure shim loading in helpers. SIP remained enabled.

| Target | Arm A | Arm B |
|---|---|---|
| npm Electron 45.7.0, visible fixture with a disposable profile | Exact Japanese selection (4 → 15) **3/3**, trusted drag moves with `buttons=1` while the real button was released **24/24**, AI clicks during observed selection **9/9**. An earlier series before the disposable-profile/focus changes yielded **2/3**, so repeatability outside the final series is not established. | Trusted CSS hover with `buttons=0` during real AI hold **30/30**, AI drag callbacks **9/9**. |
| Firefox 162.0.1 official DMG, ad-hoc signed copy without hardened runtime | Main-process handshake **3/3**, `ChildView` dispatch replies **33/33**, exact selection **0/3**, expected DOM events **0/33**. All **9/9** AI clicks reached the panel independently. | Handshake **3/3**, `ChildView` dispatch replies **33/33**, expected DOM moves **0/33**, AI drag callbacks **9/9**. |
| Owned non-hardened `NSTextView` | The text view recorded down with logical `buttons=1` but the command did not return: `socket.timeout: timed out`. No drag/up or overlapping AI click ran. The watchdog reported `cleared: true`, `wasHeld: false` and matching actual/expected cursor points. | **11/11** direct moves, including **10/10** during real hold with logical `buttons=0`; **3/3** AI drag callbacks. The view read the I-beam on **10/11** direct moves; no `mouseEntered:` or `cursorUpdate:` callback was recorded. A local cursor read is not evidence of native tracking or the correct on-screen artwork. |

Electron had a maximum matched coordinate error of **0 pt** and **6/6** normal cursor restores. Firefox also restored normally in **6/6** with no sampled cursor leaks, but it had no matched DOM coordinates and the fixture reported unfocused. Suppressing Firefox's first-run/default-browser UI did not restore delivery; a separate `NSWindow.sendEvent:` trial per arm also produced no expected DOM events. No native Firefox input control established whether focus, coordinate mapping, or widget routing was the blocker. The valid NSTextView hover trial had **0 pt** matched error and no sampled cursor leaks. Its down timeout is consistent with a synchronous text-tracking loop, but there is no stack trace confirming why the handler did not return.

Scroll, tooltip and inter-app drop parity were not rerun on these targets. The existing owned launch-time policy matrix is the only hardened-target measurement; no privileged remote-load results were collected. No system app was targeted.

With the npm runtime copied to `~/repos/ext/electron-lab` and the ad-hoc copy from the official Mozilla DMG at `~/repos/ext/FirefoxLab.app`:

```sh
python3 -B run.py --target electron --runs 3 --modes shim-click-hit shim-hover-hit \
  --output .work/phase9/electron-isolated.jsonl
python3 -B run.py --target firefox --runs 3 --modes shim-click-hit shim-hover-hit \
  --output .work/phase9/firefox-isolated.jsonl
python3 -B run.py --target text --runs 1 --modes shim-hover-hit shim-click-hit \
  --output .work/phase9/text-final.jsonl
```

## Phase 10: Queued AppKit tracking

The shim posts window-local events using `NSApp postEvent:atStart:NO`. The socket handler schedules posting in the main run loop's tracking mode as well as its default mode. The shim scopes button/location overrides to dispatch and the nested tracking loop, and rejects untagged mouse events addressed to the window holding the synthetic gesture. Posting acknowledges enqueueing, not execution.

| Target and route | A: drag-selection and real-pointer clicks | B: logical hover during real-pointer drag |
|---|---|---|
| Owned `NSTextView`, queued | Exact selection **1/1**, **3/3** AI clicks; no mouse-down timeout. | **11/11** matched logical moves with `buttons=0`, **10** sent during the real hold, **3/3** AI drag callbacks. The view reported its local I-beam on the last **10/11** tagged moves; no enter or cursor-update callback, and no visual parity check. |
| Firefox 162.0.1, real-pointer control | Exact selection **3/3**, max matched error **1 pt**. The initial move was missing in each trial. | Not an overlap arm. |
| Firefox, queued | Exact selection **3/3**, **24/24** drag callbacks with `buttons=1`, **9/9** AI clicks during selection. One pre-down move missing per trial. | **0/33** expected DOM moves, **9/9** AI drag callbacks. |
| Firefox, key-equivalent direct hit-test | Exact selection **3/3**, **24/24** drag callbacks with `buttons=1`, **9/9** AI clicks during selection. All **33/33** expected DOM events arrived. | Trusted CSS hover with `buttons=0` during the real hold **30/30**, **9/9** AI drag callbacks. |
| Electron 45.7.0, queued | Exact selection **3/3**, **9/9** AI clicks during selection, **0 pt** matched error. | **0/33** expected DOM moves, **9/9** AI drag callbacks. |
| Chromium snapshot 1774315, queued | Exact selection **2/3**; one trial missed by **56 pt**. **9/9** AI clicks reached the panel. | **0/33** expected DOM moves, **9/9** AI drag callbacks. |

Firefox's early trace showed its viewport origin move from `[4,115]` to `[4,153]` during an unsuccessful native drag. The runner waits for repeated stable viewport telemetry and maps from Firefox's reported screen origin; the calibrated native and both shim selection controls matched within **1 pt**. The main process was already frontmost at dispatch. Direct hit-test with callback-scoped `isKeyWindow`/`isActive` overrides worked under those conditions; this does not prove the overrides were necessary or that the route works without actual foreground activation. The runner exited **1** because its native gate requires the missing pre-down move, despite exact selection and all eight drags per trial.

The same owned fixture moved an `NSSlider` from **0 to 99.043** (nine pressed value callbacks, one released callback), moved the `NSSplitView` divider from **380 to 605 pt**, and selected table rows **1–7** from an empty selection. Each is one trial. The foreign-up control observed **one** rejection and preserved exact selection and all three AI clicks. This control queued an untagged event in the target process; it is not a physical same-window pointer capture test. Dedicated window-drag and NSMenu controls were not run.

All listed trials restored the cursor normally. On controller loss, the queued and direct Chromium routes both logged `release=1 realButtons=0`. The direct route passed the trusted recovery-button check **2/2**; the queued route did not pass it (**0/2**): in both runs the real click reached HTML **56 pt** below the intended target. That establishes a coordinate confound, not queued recovery parity.

```sh
mkdir -p .work/phase10-repro
python3 -B run.py --target text --runs 1 --modes shim-click-post shim-hover-post --output .work/phase10-repro/text.jsonl
for widget in filter slider split table; do
  python3 -B run.py --target text --text-widget "$widget" --runs 1 --modes shim-click-post --output ".work/phase10-repro/$widget.jsonl"
done
python3 -B run.py --target firefox --runs 3 --modes native shim-click-post shim-hover-post shim-click-key-hit shim-hover-key-hit --output .work/phase10-repro/firefox.jsonl
python3 -B run.py --target electron --runs 3 --modes shim-click-post shim-hover-post --output .work/phase10-repro/electron.jsonl
python3 -B run.py --chromium-snapshot 1774315 --shim-screen-y-offset 56 --runs 3 --modes shim-click-post shim-hover-post --output .work/phase10-repro/chromium.jsonl
```

### No-injection follow-up: source state versus the stock query

SIP stayed enabled. The owned AppKit receiver had no shim. The matrix crossed private, combined-session, and HID sources with an idle pointer or a synthetic HID left-button hold on the virtual display. It logged both event metadata and the result of independently querying the sender's actual state-table ID, the combined table, the HID table, and `NSEvent.pressedMouseButtons` inside the callback. For a private source, the query uses the live ID returned by `CGEventSourceGetSourceStateID`, not the `-1` creation sentinel. The sender and receiver are in the same owned process, so this does not prove cross-process access to a private table.

| Path | Delivery and state observation |
|---|---|
| Stamped SkyLight PID post and stamped Quartz annotated-session post | Each delivered tagged down/drag/up in all six cells: **36/36** total, with no sampled cursor movement off V. AppKit, combined-session and HID read **0 on all 18 idle callbacks**, **1 on all 18 held callbacks**. In the private-source cells, the explicitly queried sender table instead read **1/1/0** across each down/drag/up sequence (**4/4** sequences). |
| Public `CGEventPostToPid` | **0/24** expected callbacks in this fixture. The private sender table still changed **0/1/1/0** across the four post-dispatch samples, while AppKit and both shared tables followed the external hold. |
| Quartz HID post, no tap | Both source controls moved the real pointer to the physical target and produced three tagged callbacks. The shared queries changed **0/1/1/0** across move/down/drag/up for both. |
| Quartz HID post, tagged drop at the annotated tap | **6/6** down/drag/up events seen and dropped, **0/6** reached the view. Nevertheless all three shared queries still changed **0/1/1/0** in both trials, and the pointer moved to the physical target. Returning NULL at this tap did not undo either shared state update. Re-emitting after the drop was not measured. |

The separate source table is real, but these routes did not make an ordinary AppKit receiver consult it. In particular, a stamped up reached the receiver with the private table released while all stock queries still reported the virtual-display hold. This extends the idle-only held-bit crossover described in `d5c2f4d`. Earlier connection readback in [POINTER-ARBITER.md](../ai-workspace/POINTER-ARBITER.md) found **432/432** agreeing own-versus-zero cursor reads across two processes and a cursor getter that ignores its connection argument on this OS build. No new second-connection allocation, connection-property mutation, or per-connection button setter was exercised here.

All **22/22** matrix trials exited normally, released the button, and restored the cursor. The event-tap tests simulated HID input; physical hardware and the §7 overlap gates on an unchanged third-party app were not measured for these routes. Prefer verified semantic control for stock apps; treat the shim as opt-in, not an installation or security-policy requirement.

```sh
python3 -B native.py source-state --runs 1 --output .work/phase10-repro/owned-source-tables.jsonl
```

## Phase 11: Swallow and re-emit

With SIP enabled and no target injection, a modifying `kCGHIDEventTap` dropped **6/6** tagged synthetic HID button events (down/drag/up, private and HID source controls). In both trials, AppKit, combined-session and HID queries in the owned, unshimmed process stayed released at all **8/8** post-dispatch samples. The equivalent annotated-session controls updated those queries, as in Phase 10. The HID tap still did not prevent cursor movement: each probe moved from V to the physical target and then **105 pt** during the swallowed drag. These were synthetic HID-tap posts, not physical-device traffic.

In the V-to-V relay trial, the HID tap swallowed **3/3** originals. After each observed drop the controller posted a fresh private-source, window-local SkyLight event to the owned nonactivating proxy. All **3/3** expected down/drag/up callbacks arrived at the intended local points; the drag traveled **25 pt**, and AppKit, combined-session and HID stayed released at **4/4** samples. The proxy received all three with `pressedMouseButtons=0`, so a proxy must latch its own gesture state rather than use the stock getter. **25/25** source-matrix trials released and restored normally.

### Stock apps, with no real AI button

One run per cell, no shim. The targeted AI destination was the owned V proxy, except in the separate stock Chrome menu/drop controls below. “Boundary” gave the cursor to AI only after the human sequence; this is not simultaneous gesture ownership.

| Cursor ownership / AI route | Stock Chrome A | Stock Chrome B | Stock TextEdit |
|---|---|---|---|
| Human native on primary; only the AI action is targeted | Exact selection, **8/8** pressed human drags, **3/3** AI clicks during observed selection | **4/11** expected human moves qualified as trusted CSS hover with `buttons=0` during the proxy hold; **3/3** AI drag callbacks | Exact selection, **3/3** proxy click pairs; **3/3** proxy drags in B, **0 pt** sampled native pointer error. No TextEdit hover readback. |
| Human native; cursor handed over at the boundary and AI action targeted | Exact selection, **8/8** pressed drags, **3/3** AI clicks after selection | **5/11** matched human moves before handover; **3/3** proxy drag callbacks afterward | Exact selection; **3/3** proxy click pairs or drag callbacks after the human sequence. No TextEdit hover readback. |
| AI keeps and moves cursor on V; neither side posts real button events | Exact selection and **3/3** AI clicks during selection, but **0/8** human drags reported a pressed button | **0/11** expected human DOM moves; **3/3** AI drag callbacks | Exact selection with **0/8** global-held samples and **3/3** proxy click pairs; **3/3** proxy drags in B. No TextEdit hover readback. |

Stock Chrome matched **5/11** human moves in both native-cursor B arms. That limitation also occurred before AI took the cursor in the boundary arm; the result does not isolate the cause of the missing moves. The proxy reported global buttons released on **9/9** AI drag callbacks in the three Chrome B variants. All **12/12** Chrome/TextEdit hybrid trials finished and restored normally. The V-cursor route is *not* native human input and does not meet the full §7 gate.

In the separate stock Chrome native-UI comparison, the no-real-button SkyLight route started a trusted HTML drag but produced **0/1** drops, no `dragenter`, and ended with effect `none`. The native control delivered **1/1** exact trusted drops. Targeted right-click **did** open Chrome's context menu **1/1**, with a trusted DOM event and a Chrome-owned menu window in **279 ms**; the native control opened it **1/1** in **690 ms**. These single samples are not a latency comparison. The targeted arm posted no native mouse button and did not move the pointer to the menu; menu navigation, Finder/OS menus and inter-app drop remain unverified.

### Queued controller-loss recovery

After socket-owner loss, the probe now sends movement-only samples and calibrates the native recovery click from trusted DOM `screen − client` readback. It does not click if that readback is missing or window identity/bounds changed. The fixed `56 pt` adjustment had failed **3/3** in the opposite direction when the configured origin was already correct. Live calibration passed the trusted recovery-button gate **3/3** for queued events and **2/2** direct-view trials that reached dispatch. The third direct-view trial stopped at target setup (status **3**), so the combined runner exited **1**.

```sh
mkdir -p .work/phase11-repro
python3 -B native.py source-state --runs 1 --output .work/phase11-repro/hid-relay.jsonl
python3 -B run.py --runs 1 --modes alternative alternative-hover alternative-handover alternative-hover-handover sky-logical sky-logical-hover --output .work/phase11-repro/chrome-hybrid.jsonl
python3 -B native.py textedit --hybrid --runs 1 --output .work/phase11-repro/textedit-hybrid.jsonl
python3 -B run.py --runs 1 --modes native-dnd sky-dnd native-menu sky-menu --output .work/phase11-repro/chrome-native-ui.jsonl
python3 -B run.py --chromium-snapshot 1774315 --shim-screen-y-offset 56 --runs 3 --modes shim-fault-post shim-fault-view --output .work/phase11-repro/recovery.jsonl
```

## Phase 12: Separate-process warp and relay

The disposable sender explicitly warps to V, then HID-posts a tagged mouse event. The arbiter matches the exact sender PID and tag, drops that event at HID, restores the human point when the pointer has reached V, and posts a **fresh** window-local event to the owned proxy. Stock Chrome stays unmodified; its human input is a separate synthetic native HID stream. This is a stream model, not an interception test against stock Skydive or its intervention path.

### Cursor displacement and sampled frames

Two stationary matrices, one at default suppression and one with both deprecated `CGSetLocalEventsSuppressionInterval(0)` (returned 0) and the supported source-specific setter. Each cell is one probe per suppression setting. The 60 Hz requested physical-display stream included the cursor and hashed a 72 × 72 pt patch calibrated at the human point and with the cursor on V. The table counts only complete frames matching the absent calibration.

| Intervention | Sampled Quartz displacement | Absent frames, default / zero suppression |
|---|---|---|
| Warp + posted move, HID drop only | **1,000 pt** at tap and poll | **2/4**, **2/3** |
| Warp + posted move, restore in HID callback | **1,000 pt** at tap, **0 pt** at later poll | **0/9**, **0/10** |
| Same restore with cursor association disabled during the operation | **1,000 pt** at tap in both; **0 / 1,000 pt** at poll | **0/10**, **1/9** |
| Bare warp, request a poll every 2 ms and restore on displacement | **1,000 pt** at poll; first detection **2.40 / 2.32 ms** from controller request | **0/9**, **0/10** |
| Bare warp, no restore until after measurement | **1,000 pt** at poll; **0** matching HID events in both runs | **1/1**, **1/1** |
| Bare warp with cursor association disabled | **1,000 pt** at poll; **0** matching HID events in both runs | **2/3**, **2/3** |

Both association calls returned 0 but did not block explicit warps. Cursor sampling is not a frame deadline: an in-tap cursor correction can precede the next observed frame without preventing an earlier update or routing transition. An absent-hash count of zero does not prove flicker-free output. Suppression settings did not prevent displacement and were not isolated from each other. Physical mouse and trackpad reports were not tested.

The three-run stock Chrome relay control with the titled text still present gave exact A selections **3/3**, median **3** proxy clicks during selection and **0** unmatched human waypoints or wrong drag button states. In B it gave median **4/10** during-hold waypoints, **6/11** unmatched human moves and **3** proxy drag callbacks. All **42/42** observed originals were dropped; the cursor was at the intended human point immediately after each callback, despite a median displacement of **1,236 pt** in A and **1,208 pt** in B at HID entry. Median extra DOM mouse moves were **1** in A and **3** in B. B also had **6** mouse-outs over three runs at an AI coordinate on V; the delayed-handover control had **none** before handover. A Chrome renderer can therefore observe a tracking transition despite a clean post-restore coordinate sample.

There were two distinct hover failures. The physical-coordinate mouse-out reproduced at client **x=385** even in the delayed-handover arm **before** AI moved the cursor, and that coordinate was inside the measured text range. Removing the title in a three-run control did not reliably change the result (**4/10**, **4/10**, **10/10** during the relay hold). This rules out the title or an overlapping AI warp as the sole reason for the original broad-path loss; the reason Chrome stopped targeting the text at that physical coordinate is not established. The V-coordinate mouse-outs are a separate additional regression induced by the warp/restore route.

Using a shorter hover path derived from DOM ranges (client **x=211–335**), the final §7 matrix obtained:

| Arm, 3 runs each | Median human outcome | Median proxy outcome | Median extra DOM moves | Median at-tap / post-tap displacement |
|---|---|---|---:|---:|
| A — native selection, concurrent relay clicks | Exact **3/3**; **11/11** waypoints and **8/8** drags with `buttons=1` in each run | **3** clicks during observed selection | 1 | **1,236 / 0 pt** |
| B — native hover, concurrent relay drag | **11/11** waypoints; all **10/10** sent during the proxy hold matched trusted CSS hover with `buttons=0` in each run | **3** drag callbacks | 6 | **1,096 / 0 pt** |

Arm B starts with one baseline move before the proxy down. It still had **15** V-coordinate mouse-outs in three runs, five per run. The shorter path fixes fixture waypoint delivery, **not** arbitrary-path or uninterrupted native hover. All **12/12** trials including handover controls restored normally.

### Gesture boundary

In three native-human selection trials, the synthetic handover request made during a held drag waited a median **947.2 ms**; the completed warp came **131.8 ms** after the mouse-up was posted, including the harness's 130 ms dispatch settle. In three idle requests, median warp-call time was **0.258 ms** (deferred path: **0.346 ms**). All six warps had zero sampled point error. These measure cursor transfer, not menu or drag completion. No mid-gesture real warp is performed by this policy.

In stock Chrome, both DnD routes produced trusted `dragstart` in **3/3** trials. Native dispatch completed the exact trusted drop in **3/3**; targeted dispatch completed **0/3**, with no DOM `dragenter`. This demonstrates why the tested targeted DnD route needs a native fallback; it does not rule out a different no-warp implementation. Chrome's context menu opened in **3/3** for both routes: median **215.7 ms** native and **111.6 ms** targeted from the start of the input sequence to a matching menu window. The native sequence includes a 60 ms pre-positioning settle. Targeted right-click needs no handover to **open** this menu; selection inside it, system menus and inter-app drops remain unverified.

```sh
mkdir -p .work/phase12-repro
python3 -B run.py --runs 3 --modes alternative-stream alternative-hover-stream alternative-handover alternative-hover-handover --output .work/phase12-repro/overlap.jsonl
python3 -B run.py --runs 1 --modes alternative-motion-stream --output .work/phase12-repro/motion.jsonl
python3 -B run.py --runs 1 --modes alternative-motion-stream --stream-policy zero-suppression --output .work/phase12-repro/motion-zero.jsonl
python3 -B run.py --runs 3 --modes native-dnd sky-dnd native-menu sky-menu --output .work/phase12-repro/ui.jsonl
```

## Follow-up: broad hover and native drop ownership

### Chrome broad-path hover

All routes posted the same 11 human points in the fixture's text range, without AI cursor warps during the path. Chrome's `elementFromPoint` resolved all 11 to `#text`; matched native callbacks had **0 pt** client error. Each row is three trials:

| Route | Matched DOM moves per trial | First observed exit |
|---|---:|---|
| Native with coordinate deltas | **5/11** | client x **385**, screen x **595** |
| Native with posted deltas zeroed | **5/11** | client x **385**, screen x **595** |
| Native, Chrome shifted right 120 pt | **2/11** | client x **280**, screen x **610** |
| Window-local SkyLight, pointer parked on V | **0/11** with computed deltas, **0/11** with zero deltas | no moves |
| Native, same path moved below the overlapping windows | **11/11** | no premature exit |
| Window-local SkyLight below the overlap, pointer parked on V | **0/11** | no moves |
| Same unobstructed path, native human plus no-warp proxy hold | **11/11**, including **10/10** trusted CSS-hover moves during the hold | no exit during the hold; **3/3** proxy drag callbacks per trial |

At the original and shifted placements, the first failed point was the first inside a layer-1000 **SecurityAgent** window above Chrome (bounds **x=583–1017, y=253–439**). A second UserNotificationCenter window started farther right at **x=670**, after the first loss. The move path at screen y=407 hit the SecurityAgent window even when the Chrome client boundary changed. Relocating the same path below it restored every native move, including during no-warp proxy hold. This isolates an OS-window-occlusion effect in the VM, not a Chrome content boundary or a requirement for nonzero **posted** delta fields. No system prompt was interacted with or dismissed. The fixture does not measure WindowServer's internal hit-test decision, and the exact Phase 11 window inventory was not captured. The separate Phase 12 mouse-outs at V coordinates still apply to a warping client.

### Stock Chrome DnD

The trials distinguish a drag source and payload from a cursor-routed drop. In all native/SkyLight source arms the system drag pasteboard generation changed and a text type was present at **6/6** in-run checkpoints per arm; only the type was read, not the content.

| Route | Trusted drop with exact payload | Diagnostic |
|---|---:|---|
| Native, full gesture | **3/3** | Trusted `dragstart` and destination `dragenter` in all trials |
| Window-local SkyLight | **0/3** | Trusted `dragstart`, no `dragenter` |
| Window-local with consistent mouse event number, button and subtype | **0/3** | Same result; the stamped mouse number is not Chrome's private native session token |
| Native down and first drag motion, then window-local motion and up | **0/3** | `dragenter` appeared, including at the drop target, but the real cursor stayed on the source side and the shared button remained held until native cleanup |
| CDP `Input.dispatchDragEvent` to the disposable Chrome page | **3/3** | Trusted destination `dragenter` and exact trusted `drop`; cursor position unchanged at all **33/33** checkpoints. This starts at the renderer's destination, not an AppKit drag source |

The owned proxy also created a real `NSDraggingSession` with the synthetic text pasteboard while the cursor was parked on V. The Chrome destination AX hit-test returned success, but the hit element's exposed action list was empty, so no AX drop action was invoked. Passing the owned session's sequence as the Core Graphics mouse-event number is an explicit hypothesis, not a documented session-binding operation. The first run hit the watchdog before a dispatch was logged; after removing a second pasteboard read, the retry logged the first dispatch request with sequence **1** but still hit the watchdog before a completed dispatch sample. Neither attempt observed `dragenter` or a drop. These are timeout results, not three completed negative trials; they do not identify which internal call blocked.

For **native OS DnD via the tested routes, handover required**: supplying plausible event sequence and text pasteboard data was not enough, and switching to window-local delivery after native drag start did not complete the drop. This is not an impossibility proof for every native API. For a known browser content destination, no-warp CDP is a separate option if the disposable session is explicitly enabled for it. It does not transport Finder files or complete inter-app drops.

```sh
mkdir -p .work/phase13-repro
python3 -B run.py --runs 3 --modes broad-hover-native broad-hover-native-zero broad-hover-native-shifted broad-hover-sky broad-hover-sky-zero --output .work/phase13-repro/hover.jsonl
python3 -B run.py --runs 3 --modes broad-hover-native-unobstructed broad-hover-sky-unobstructed alternative-hover-unobstructed --output .work/phase13-repro/relocated.jsonl
python3 -B run.py --runs 3 --modes native-dnd sky-dnd sky-dnd-sequence sky-dnd-after-native-start cdp-dnd --output .work/phase13-repro/drop.jsonl
python3 -B run.py --runs 1 --modes sky-dnd-proxy --output .work/phase13-repro/proxy-drop.jsonl
```

The last command reproduced the experimental timeout (`_queue.Empty`) on this VM; inspect the watchdog recovery and release rows before continuing.
