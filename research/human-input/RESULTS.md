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
