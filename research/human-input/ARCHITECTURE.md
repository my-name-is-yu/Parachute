# Hybrid human input virtualization

## Decision

Start with a native human pointer. Use an application adapter, CDP or verified targeted routing for AI whenever the AI client supports it. When the AI must use the system cursor, switch only at a gesture boundary and virtualize human input only for interaction × app combinations that passed a fixture gate. Do not advertise a second native macOS seat: the virtual display still shares the WindowServer pointer and button latch.

| Surface | Preferred route | Evidence / fallback |
|---|---|---|
| Browser content selection and hover | CDP when available; in-process Cocoa view adapter when independently injectable | Chromium direct view produced 3/3 exact selections with independent drag buttons, and 30/30 held-AI hover moves with human buttons=0. Window dispatch lost hover. Installed Chrome is not an injection target. |
| Cursor artwork | App adapter reports actual cursor image, logical size and hotspot; overlay owns presentation | Measure native-set vs virtual-set image, hotspot and transition delay at each display scale. A CSS cursor name or `NSCursor.currentCursor` alone is not an image oracle. |
| Phased browser scroll | Direct view wheel events, gated separately from clicks | Compare AppKit phase/delta delivery and renderer scroll outcome. A matching event tuple does not prove compositor momentum parity. |
| Unmodified app with no in-process adapter | Native human with targeted AI first; targeted fallback only for verified effects | The source-state crossover selected correctly in TextEdit and Chrome, but none of the three source states isolated Chrome's held-button query or restored pre-down hover. |
| Move/resize | AX geometry transaction if final geometry suffices | 18/18 exact readbacks in the owned fixture; live resize, snap and redraw parity are not established. |
| Native DnD, menus, Dock, popups, window chrome | Native cursor ownership for the entire gesture; AX only for individually verified actions | A native tracking handover reached the owned view in 3/3 runs; it cannot resolve two simultaneous native gestures. Use separate GUI sessions/VMs if waiting is unacceptable. |
| IME and system gestures | Preserve native human route | Under continuous overlap, input method state, physical touchpad momentum, and system app switching need real-Mac measurements. |

## State and failure boundary

- Maintain separate human/AI logical positions, buttons, pinned target PID/window and display generation; never derive human state from the AI's real button latch. Route transitions require no active stroke, IME transaction or native modal interaction.
- Treat the application adapter as a lease, not a global input preference. Scope overrides to the main-thread event dispatch and always restore real queries on exit. On lease loss, end the last synthetic drag only if its original target is still valid. The controller owns the virtual panel and overlay; an independent watchdog verifies any physical latch it is about to release.
- A process crash is not recoverable in-place: the shim lives in that process. External cleanup can restore the OS cursor/button state and relaunch a disposable app, but cannot preserve editing state. A hung main thread also cannot process an in-process cleanup until it runs again.
- Trust gates: explicit opt-in bundle, same-user private socket, known local fixture, bounded commands, watchdog, no physical-input seizure and no alterations to the stock stop/steering path. Keep unresolved signed apps outside the adapter allowlist.

## Common mechanisms

For stock apps, keep the real pointer with the human when the AI can act through a cooperative proxy or a verified semantic operation. A synthetic HID button can be swallowed before the shared button update and re-emitted to the owned proxy, which latches down/drag/up locally. The HID tap did not undo the pointer coordinate update. If the AI is already cooperative, omit the original HID button entirely rather than relying on a tap to intercept it. Handing over the pointer at a gesture boundary serializes ownership; parking it on V and targeting the human window did not reproduce stock Chrome's held-button or hover behavior.

A separate client's explicit warp is not a filterable tagged event. Restore-at-tap and poll-and-restore are best-effort recovery, not ways to make a stock client's warp transparent to the human. In the VM, Chrome emitted mouse-out at the AI's virtual coordinate despite the tagged stream being dropped and the pointer already restored at the next sampled human waypoint. Use no-warp ingress for cooperative AI and reserve handover for operations whose targeted route fails verified readback.

Inside an opt-in app, route by interaction. Direct AppKit hit-testing pins a view through mouse-up and overrides state during callbacks; it remains the better-tested route for Chromium/Electron hover. For modal Cocoa drag loops, enqueue window-local events on AppKit's main run loop, including its tracking mode, and scope logical state and filtering to a tagged gesture. This let stock `NSTextView`, `NSSlider`, `NSSplitView`, and `NSTableView` act on queued drag samples without waiting for `mouseDown:` to return. Queue acknowledgement is not action acknowledgement. A window-scoped filter rejected a deliberately queued foreign mouse-up inside one owned text gesture; it is not a WindowServer capture or a system-wide filter. Native tracking enter/exit, menus and window chrome still need separate proof.

Outside an app, broker verified effects rather than raw event promises. Follow universal-control at `d5c2f4d`: distinguish semantic readback from responder routing and state attribution, refuse an untested operation before mutating, and do not replay after an uncertain dispatch. A targeted selection can be useful without being a second pointer.

## Open risks and rollout gates

1. Replace fixture coordinate calibration with measured view/viewport transforms under zoom, titlebar changes, windows on either side of display seams, and mixed 1×/2× displays. Refuse stale geometry.
2. `NSCursor` callbacks can arrive asynchronously and currently still call the original setter. Correlate renderer responses to a specific human pointer generation, prevent global shape contamination, and test hotspot, scale, latency and cursor visibility with a second observer. Do not suppress all app cursor setters.
3. Explicitly gate tooltip presentation, `NSDraggingSession` inter-app capture, modal ownership, per-widget pointer capture and true trackpad momentum. CSS hover, DOM drop and macOS drag sessions are different signals.
4. Measure physical input recovery and IME on a real Mac with unmodified stock Skydive. If stock pauses, preserve that behavior and report incompatibility. If both users need native system ownership, separate the GUI sessions rather than force a handover.

See [RESULTS.md](RESULTS.md) for experiment details. The platform inventory script is read-only. Platform signatures, Finder library validation and SIP are distinct restrictions; their presence is not a tested loader refusal, and this work does not establish that turning off SIP or AMFI is necessary or sufficient.
