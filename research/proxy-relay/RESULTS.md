# Proxy relay, Phase 2

## Scope

**Parachute internal API (VM):** macOS 26.6.2, Chrome 154, synthetic A/B windows in one Chrome process. The external reference senders are separate processes using standard macOS APIs without a Parachute tag or RPC. They are not stock Skydive or Codex. A non-key, nonactivating panel streams Chrome B with ScreenCaptureKit; success means an actual Chrome DOM effect, not merely event receipt. The video-only variant exposes no mirrored AX descendants; AX still runs **inside** the relay against Chrome B. The prototype runs beside the main Parachute app without changing its code; actual co-running with the main app was not verified here.

**Unmodified external client (user-reported real Mac; one trial per condition, three Skydive and five Codex):** both clients recognized and operated moving pixel-only UI on a non-key proxy. Skydive sent ordinary click/drag/scroll (no AXPress seen), typed in a normal window, activated the owner about a second before the first click, and did not discover the accessory owner. Codex sent AXPress when given an AX target, clicked by coordinates without activating the owner, and could target the accessory app directly even though it did not list it. Neither virtual-display operation nor simultaneous human input was measured there. The VM did not run either stock client.

## Untagged delivery

**Parachute internal API (VM):** each operation below had three repetitions. Entries count completion of the whole event sequence in the recipient named. C/D/S/K = click/drag/scroll/key; omitted means not attempted. The AppKit fixture is a normal foreground key window. Chrome effects are from the bridge configuration; the unmodified panel also relayed all HID/session clicks.

| Sender | AppKit fixture view | Stock AppKit dispatch to proxy view | Proxy view with bridge | Chrome B effect with bridge | Cursor on mouse tests |
|---|---|---|---|---|---|
| PID+screen point | K 3/3; C/D/S 0/3 | C/D/S/K 0/3 | C/D/S 3/3; K 0/3 | C 3/3; D/S/K 0/3 | Unchanged |
| PID+point+both window fields | K 3/3; C/D/S 0/3 | C/D/S/K 0/3 | C/D/S 3/3; K 0/3 | C 3/3; D/S/K 0/3 | Unchanged |
| HID tap | C/D/S/K 3/3 | C/D/S 3/3 | C/D/S 3/3 | C 3/3; D/S 0/3 | Moved 3/3 per operation |
| Session tap | C/D/S/K 3/3 | C/D/S 3/3 | C/D/S 3/3 | C 3/3; D/S 0/3 | Moved 3/3 per operation |

**Parachute internal API:** On this path, the app actually received untagged mouse events but AppKit reported `windowNumber=0` even when both raw CG window fields held the correct ID. The same failure on the key fixture rules out non-key status alone. Native HID/session events had the expected window number and window-relative location. The local adapter checks the inactive owner and human foreground state, converts the raw global point to view coordinates, and calls the view for PID mouse events; it does not make AppKit route the original event through `NSWindow`. Events near the current physical cursor are left to normal dispatch, an experimental heuristic rather than a general distinction between PID and physical input. Drag has no downstream action; wheel hit testing at the tested point did not resolve an AX page-scroll target. Key posting to the non-key panel was not relayed, and the experiment does not send HID/session typing while A owns foreground merely to test relay.

**Parachute internal API:** for bridge clicks, mouse-up post → loopback Chrome DOM receipt p50 (range), ms: PID 42.2 (40.4–43.9), PID with fields 33.7 (33.5–40.7), HID 41.9 (38.3–41.9), session 43.4 (34.7–52.3). These are three-run VM observations, not a comparative latency benchmark or video latency. PID click runs used a committed synthetic draft in A; no sampled cursor, focus, order or frame difference was detected. HID/session mouse runs failed the cursor criterion even though click reached B.

## Activation is not key state

**Parachute internal API (VM):** all cells are owner activations / Chrome A DOM blurs out of three, in the committed-draft matrix. The panel became key **0/96**, including when the owner became active.

| Request | Accessory | Regular helper | Accessory + immediate yield | Prohibited |
|---|---:|---:|---:|---:|
| None | 0/0 | 0/0 | 0/0 | 0/0 |
| NSRunningApplication (no options) | 3/3 | 3/3 | 3/3 | 0/0 |
| NSRunningApplication (ignore other apps) | 3/3 | 3/3 | 3/3 | 0/0 |
| AXFrontmost=true | 3/3 | 3/3 | 3/3 | 0/0 |
| `open -a` | 3/3 | 3/3 | 3/3 | 3/3 |
| AppleScript activate | 3/3 | 3/3 | 3/3 | 0/0 |
| HID click | 0/0 | 0/0 | 0/0 | 0/0 |
| Session click | 0/0 | 0/0 | 0/0 | 0/1 |

**Parachute internal API:** yield restored sampled foreground in 6.5–266 ms (14 paired observations across the five explicit routes; one transient missed by the foreground sampler but logged by app/DOM). All 15 still blurred A. Prohibited reduced activation for tested API requests, but did not block LaunchServices; some routes still changed window order. Accessory explicit activation also diverted a subsequent HID `7` from A: the proxy owner logged the down/up without view delivery, across 15/15 runs where tested. Reporting only the final foreground state would hide these failures.

**Parachute internal API (Japanese IME follow-up):** no-activation control preserved marked `か` until deliberate Return in 3/3. For accessory NSRunningApplication activation, A blurred in 3/3. One trial had a verified marked `か` and Chrome emitted `compositionend` before that Return could be sent; the other two received plain `ka` and did not measure IME. No IME-preservation claim is made for the committed-draft matrix.

**Parachute internal API (TextEdit control):** with a committed synthetic document, NSRunningApplication interrupted focus 3/3 for each of accessory and yield, and 0/3 for prohibited. HID click caused no activation or focus loss under any of the three policies (three runs each); those runs did not reset the cursor to an off-panel point, so they do not challenge the cursor-movement result above. No TextEdit IME result.

## Pixel-only multi-step relay

**Parachute internal API (VM):** the separate reference client received only the proxy app/window names (plus the synthetic color templates and chosen standard posting route). It resolved the window through CGWindowList and ScreenCaptureKit and never queried proxy AX. It located and clicked the magenta, green and blue buttons at new coordinates in successive captures. Each click incremented Chrome B's DOM counter, moved/recolored the button, and updated the video; the client verified the final orange state at a fourth location. The first fixture version stalled on the first click: pixels and view receipts were present but hit testing did not resolve a target. Isolating the moving button from other synthetic controls unblocked the task; this does not prove generic click targeting on cluttered pages.

| Owner | PID: complete task | Session: complete task | A observed with PID / session |
|---|---:|---:|---|
| Accessory | 3/3 | 3/3 | No recorded focus/order/frame/cursor change / cursor moved 3/3 |
| Regular helper | 3/3 | 3/3 | No recorded focus/order/frame/cursor change / cursor moved 3/3 |

**Parachute internal API:** These were inactive owners and committed drafts, not stock-client or concurrent human input trials. Both owners stayed non-key and Chrome A had no DOM blur. No generic drag, typing, or scrolling to B was demonstrated.

**Parachute internal API (Japanese IME follow-up):** all six PID tasks completed. With the regular owner, both trials that achieved a verified marked `か` kept it until deliberate Return (2/2); the remaining regular trial and all three accessory trials produced unmarked `ka` instead. No sampled focus, cursor, order or frame change and no A DOM blur in these six trials. This is not a three-run IME result for either policy.

**Parachute internal API:** mouse-up post → next confirmed pixel capture p50 (range), ms, nine clicks per cell: accessory PID 112.5 (109.5–126.3), accessory session 111.9 (103.4–118.9), regular PID 110.8 (108.0–116.6), regular session 109.8 (102.9–123.1). This includes ScreenCaptureKit screenshot and polling latency, not just relay. The measurements are descriptive; they do not distinguish the speed of the owners/routes.

## Discovery

**Parachute internal API (VM):** the independent API probe found the visible video-only titled window through CGWindowList and ScreenCaptureKit, the owner in NSWorkspace.runningApplications, and the titled window in AXWindows 3/3 each with accessory, regular, and prohibited owners. Showing up in OS APIs is not equivalent to appearing in a stock client's picker.

| Owner topology | OS discovery | Explicit activation | Stock-client picker |
|---|---|---|---|
| Accessory owner (matches current app policy) | 3/3 | A blurred in groups above | Skydive did not discover; Codex direct targeting worked (user report) |
| Separate regular owner | 3/3 | A blurred in groups above | Real-Mac comparison pending |
| Accessory + yield (mitigation) | Same owner policy; not separately listed | Loss occurs before restoration | Not tested |
| Prohibited helper | 3/3 | LaunchServices still activated | Not tested |

**Unmodified external client:** this relay's stock picker behavior and a stock round trip remain open. The [separate real-Mac control](https://github.com/my-name-is-yu/Parachute/tree/yu/stock-client/research/stock-client) found its own regular non-key panel in Skydive; those results are not from this relay.

**Parachute internal API:** the AX-enabled control discovered proxy and direct B by app/window title, located the fixture button, and captured the counter marker flipping red/blue after AXPress (3/3 each). The AX frame was contained in the CG window and the button crop had the expected nonblank drawing; the hit element matched 3/3 on proxy, 1/3 direct B. AXPress → DOM receipt p50 was 7.4 ms proxy (6.9–8.4) vs 2.3 ms direct (2.2–2.3). This control uses the old accessible proxy and does not establish a pixel-only or stock-client operation.

## Reproduction

`make` builds and ad-hoc signs the helper. [REAL-MAC.md](REAL-MAC.md) is the handoff for stock-client tests. VM artifacts are in ignored `.work/`; `summarize.py` reads per-trial JSON. For automated Chrome trials build the existing takeover executable (`bash ../concurrent-window-control/takeover.sh --help`) and, for the mouse matrix, the AX diagnostic client (`bash ../proxy-window/build.sh`) first. Keep experimental runs sequential in one GUI session:

```sh
python3 run.py .work/pixels pixels --draft-only --variants bridge regular-bridge --routes pid session
python3 run.py .work/listing listing --draft-only --reuse-chrome --variants baseline regular-baseline prohibited-baseline
python3 run.py .work/discovery discovery --draft-only --reuse-chrome
python3 run.py .work/activation activation --draft-only --reuse-chrome
python3 run.py .work/mouse mouse --draft-only --reuse-chrome --variants fixture baseline bridge
python3 run.py .work/toggle-list listing --draft-only --reuse-chrome --variants toggle-baseline
python3 run.py .work/toggle-act activation --draft-only --reuse-chrome --variants toggle pre-yield
python3 run.py .work/toggle-pixels pixels --draft-only --variants toggle-bridge --routes pid session
python3 run.py .work/extended mouse --draft-only --variants extended --routes pid session --operations drag scroll text
```

**Biggest open problem:** make the **unmodified external client's** actual discovery and posting route work without owner activation or a cursor move. A regular helper can complete the VM sequence without activating, but cannot force an activating client to leave A alone. Regular-owner testing on stock Skydive/Codex is the next step.

## Follow-up: regular → prohibited and early yield

**Parachute internal API (VM, synthetic A/B).** Same helper PID and window ID across the SIGUSR1 switch. This bundle is still packaged with `LSUIElement=true`; regular is a runtime policy, not a packaging change.

| Listing | Regular | Immediately after switch | Delayed check (~1 s) |
|---|---:|---:|---:|
| NSWorkspace runningApplications / owner AXWindows / CGWindowList (all windows) | each 3/3 | each 3/3 | each 1/1 |
| Dock AX item | 3/3 | 3/3 | 0/1 |
| Cmd-Tab icon (screenshots) | 1/1 | not sampled | 0/1 |

The delayed Dock measurement was a separate trial; the immediate item can persist briefly. The screenshots also show the physical proxy disappearing even though its AX/CG window ID remained queryable. See `.work/toggle-switcher/{regular,prohibited}.png`. The switch changed the sampled onscreen ID/order/geometry list in all 24 activation trials, including all three no-input controls. `NSWindow.isVisible` in the switch log did not establish onscreen presence.

| Request (3 each) | After switch: activated / A blurred | Early yield: activated / A blurred |
|---|---:|---:|
| None | 0 / 0 | 0 / 0 |
| NSRunningApplication, options 0 | 0 / 0 | 3 / 2 |
| NSRunningApplication, ignoring other apps | 0 / 0 | 3 / 2 |
| AXFrontmost | 0 / 0 | 3 / 3 |
| `open -a` | 3 / 3 | 3 / 3 |
| AppleScript activate | 0 / 0 | 3 / 3 |
| HID click | 0 / 3 | 0 / 0 |
| Session click | 0 / 3 | 0 / 0 |

Proxy key: **0/48**. Early yield tried `yieldActivationToApplication:`, `deactivate` and a human-app activation request in `applicationWillBecomeActive:`; it did not veto activation, nor reliably prevent even a transient A blur. A's blur on toggle HID/session is separate from owner activation.

| Pixel-click sender after switch | App | View | Chrome B | A / cursor |
|---|---:|---:|---:|---|
| PID | 2/2 | 0/2 | 0/2 | no sampled A focus or cursor change; one more trial failed setup |
| Session | 0/1 | 0/1 | 0/1 | A blurred and cursor moved; two more trials failed setup |

The probe obtained an initial pixel frame in all three usable trials. In the PID trials it logged down/up at the app, but the window dropped out of the onscreen list. Do not treat app/AX listing or an offscreen capture as evidence of a usable input surface.

## Follow-up: fixture-specific drag, scroll and text

**Parachute internal API (VM):** the external sender posted ordinary, untagged events; the `extended` surface interpreted them using internal AX on B. This is not generic event forwarding or a stock-client test.

| Sender and action | Complete view sequence | DOM effect in B | Cursor moved |
|---|---:|---:|---:|
| PID: slider drag → AXIncrement/AXDecrement | 3/3 | 3/3 | 0/3 |
| Session: slider drag → AXIncrement/AXDecrement | 2/3 (one coalesced drag sample) | 3/3 | 3/3 |
| PID: wheel → AXScrollToVisible on named anchor | 3/3 | 3/3 | 0/3 |
| Session: wheel → AXScrollToVisible on named anchor | 3/3 | 3/3 | 3/3 |
| PID: input-field click + key pair → AXValue append | 3/3 | 3/3 | 0/3 |

In these committed-draft trials, no sampled front app, A focus, A/B/proxy order or bounds changed; no proxy key or A blur was observed. Session input fails non-interference on cursor movement alone. Key append is scoped to a clicked fixture text field and uses the same PID for the click and key; the tested key was `7`, not shortcuts, selections, arbitrary text editing, IME forwarding or session typing. Slider drag takes one directional step on mouse-up, not continuous drag or drag-and-drop. The initial slider AXValue write returned success without a DOM change (0/3 for each sender); the directional AX action changed the DOM. Median PID sender-to-DOM receipt was 10.9 ms for drag from mouse-up, 47.1 ms for wheel and 16.4 ms for text from key-down.

In a separate IME probe (one attempt per PID action), text append again updated B and A's verified marked `か` survived until deliberate Return. The drag and scroll trials updated B, but A only received plain `ka` during setup and neither counts as an IME result.

**Unmodified external client:** the [real-Mac instructions](REAL-MAC.md) include distinct picker, direct-targeting, runtime toggle and early-yield trials. None of the new relay or toggle conditions were run with stock Skydive/Codex.

## Live generic relay and stock reference

**Unmodified external clients (real Mac, stock reference):** [8fae161](https://github.com/my-name-is-yu/Parachute/blob/8fae161/research/stock-client/ACTIVATION.md) demonstrated that Skydive and Codex could press the pixel-only Orchid control on a virtual-display, non-key regular helper and update actual Chrome state twice. Skydive also preserved the human's marked Japanese input and next keystroke; cursor separation was not established. The [pinned reference](baseline/README.md) retains that synthetic renderer and AX readback unchanged. It did not stream arbitrary windows.

**Parachute internal API (VM):** The [new helper](generic/REAL-MAC.md) streams the chosen real window with ScreenCaptureKit and exposes no mirrored AX descendants. It transforms the local content coordinate into B's AX/CG global space, validates the AX parent chain against the exact B window, and attempts the advertised action. If native hit-testing is coarse or cannot resolve a descendant, the helper can run a bounded, unique geometry hit over B for AXPress. It does not use a PID post to B as a fallback. Bindings are refreshed after restarting the helper; source resize suspends relay. Targeting a resized, minimized, inaccessible or offscreen window is not guaranteed just because video capture succeeded.

The VM pixel-only client followed a button → link → button sequence on a local itinerary page, recapturing after every operation. Both three-run virtual-display series reached the final orange frame and logged three Chrome DOM changes per trial. Physical-display control also completed 3/3. The helper was never observed active or key during the measured intervals, and A's sampled focus, front app, cursor, window order and geometry stayed unchanged. In the series attempting Japanese composition, A retained marked `か` until deliberate Return in both trials where the precondition was established; the third did not establish marked text. This is not a stock-client result. Initial virtual-host attempts failed setup; the measured runs used explicit window placement on the virtual display before ordering.

### Role × operation coverage (VM, internal API)

The coordinate harness used AX frames on **B** to get reproducible test points; unlike the pixel client above it did not discover the controls visually. B stayed on the physical display and each app's proxy was virtual. These are Chrome DOM and separate native AppKit fixture results, not TextEdit/Finder or arbitrary webpages. Twelve distinct elements were tested, three runs each, plus wheel over an already-visible button.

| App | Role / control | Operation | Effect |
|---|---|---|---:|
| Chrome | Button / Review draft | Click → AXPress | 3/3 |
| Chrome | Link / Fare details | Click → AXPress | 3/3 |
| Chrome | Checkbox / Include bag | Click → AXPress | 3/3 |
| Chrome | Slider / Seat preference | Drag → no verified window hit | 0/3 |
| Chrome | Text field / Passenger | Key → AXValue | 3/3 |
| Chrome | Text area / Notes | Key → AXValue | 3/3 |
| Chrome | Image / labeled canvas | Click → advertised AXPress | 3/3 |
| Chrome | Button / Review draft | Wheel → AXScrollToVisible returned success, no scroll | 0/3 |
| AppKit | Button / Native save | Click → AXPress | 3/3 |
| AppKit | Button / Native review | Click → AXPress | 3/3 |
| AppKit | Checkbox / Native checkbox | Click → AXPress | 3/3 |
| AppKit | Slider / Native slider | Drag → AXValue | 3/3 |
| AppKit | Text field / Native text | Key → AXValue + AXSelectedTextRange | 3/3 |

A retained marked `か` until deliberate Return in 3/3 coverage runs; no sampled focus, front app, cursor or window-list change, and no A blur, was recorded during relay. Chrome text insertion succeeded, but Chrome caret advancement was not independently verified. No-action web containers alone are not actionable, and an unlabeled canvas without actions was not separately measured; the successful labeled canvas is not a pixel-only canvas fallback.

**Rejected fallback:** After deliberate Return, a separate diagnostic posted events directly to the shared Chrome PID with B's window fields and canvas coordinates. Click reached neither page in 3/3; the key reached A and inserted text in 3/3, never B. This path is not used by the helper.

**Standalone bundle:** The signed regular bundle launched via `make run` in the VM but stopped at `permissions-required` (Accessibility and Screen Recording both false). The live results above use the CLI-hosted research build, not the LaunchServices-launched bundle. The [real-Mac checklist](generic/REAL-MAC.md) covers granting the two permissions and verifying the stock clients on that bundle.

```sh
make -C generic
python3 run.py .work/live-pixels pixels --mixed --draft-only --variants regular-generic regular-generic-physical --routes pid
python3 generic/coverage.py .work/live-coverage
```

## Follow-up to the real-Mac stock-client run (6a366c0)

The [real-Mac report](https://github.com/my-name-is-yu/Parachute/tree/6a366c0ab575ead7fab040620660a90e91fbb5a6/research/stock-client/live-9f56) is the evidence for unmodified Codex and Skydive. The following are separate VM experiments with the research client on Chrome 159.0.8154.59, not a stock-client rerun.

| Priority | VM result |
|---|---|
| Already-running Chrome | Normal browser windows in disposable profiles, without `--force-renderer-accessibility`: no-write and `AXManualAccessibility` controls exposed no B WebArea within 5 s (0/3 each; manual status `-25205`). `AXEnhancedUserInterface=true` returned `-25208`, read back true, exposed WebArea in 2.00–2.21 s, and stayed available at 5 s; the proxy click changed B's DOM in 3/3. Marked `か` survived until Return in 3/3 enhanced trials and all six controls. A/B resized as the helper's virtual display appeared in all modes, **before** the AX request. After the request, no A blur, non-A AX focus title, frontmost change, cursor move or A/B order/bounds change was seen; occasional AX focus-title samples were unavailable. No existing login profile, LaunchServices Chrome launch, or persistence after exiting the helper was tested. |
| Activated typing | The VM sender clicked the field, activated the helper and sent PID-targeted keys. The non-key helper received `window=0` key events while active; B did not change, A blurred and confirmed composition ended before Return. With early handback using the earlier experimental policy, keys delivered after handback used the existing same-sender bridge in 3/3 marked trials. A blurred and lost its marked composition in all three. Do not bypass the active-app safety gate or treat handback as IME isolation. |
| Wheel | The zero-height option remains scoped to the verified area/window and directional horizontal overlap, still requiring `AXScrollToVisible`. Both VM fixtures, including one with a CSS zero-height destination, reported AX height **1**, not **0**; `scrollTop` went 0 → 185 and 0 → 162, with A's marked `か` intact and no sampled A changes. The real-Mac height-zero case still needs a paired flag-off/on retest. |
| Freshness | PID and session pixel clients each completed three DOM updates. The first changed queued capture hash was logged 9–42 ms after the DOM receipt; the external window screenshot first showed the expected state at 120–133 ms with paired display screenshots enabled. Each first screenshot pair missed the next state. The virtual-display capture sometimes missed on the same poll where the window capture succeeded; the two APIs complete asynchronously and do not establish an exact presentation time. The VM reproduced a measurable stale interval, not Skydive's multi-second stop. |
| Cursor | PID click sequence: no sampled cursor move, unchanged window listing and marked `か` preserved. Session sequence: pointer on the virtual display for at least 602 ms in one trial; session clicks also changed the window order. Immediate sender-side warp restored the cursor but interrupted native mouse-up delivery (0 DOM updates). Waiting 100 ms after posting mouse-up before warping completed 3 DOM updates and preserved A's marked `か`, but the cursor was still on the virtual display for about 119–147 ms per click on the watcher, and the window order still changed. Warping is only in the synthetic sender, not the helper. |

With all new helper flags off, a separate PID pixel-client regression completed all three DOM updates and four pixel states, with no sampled A changes or blur. That run did not establish a marked composition.

Reproduction from `research/proxy-relay` (use new output directories):

```sh
make -C generic
python3 generic/runtime_ax.py .work/runtime-ax
python3 generic/coverage.py .work/key-active --key-active --quick
python3 generic/coverage.py .work/key-yield --key-yield
python3 generic/coverage.py .work/zero-height --zero-height --quick
python3 run.py .work/freshness-cursor pixels --mixed --variants regular-generic-video-freshness \
  --routes pid session session-restore session-restore-delayed --reps 1
```

## Workspace creation, Chrome focus, and native cursor return

**Display:** Creating only the display, without opening a proxy panel, reproduced the resize in 2/2 VM trials. WindowServer frames changed from A `(40,100,700,650)` / B `(790,100,700,650)` to A `(44,74,1200,1044)` / B `(22,52,1200,1044)`. Before/after display snapshots showed the same unmirrored 1600×1200 physical primary at (0,0); the only new display was unmirrored, 1280×720, at (-1280,0). Separate Spaces was enabled but not toggled. This isolates the display-add transition from relay and panel creation; it does not identify the Chrome/AppKit frame-restoration code or exclude transient changes between display snapshots.

Starting one owner before the fixtures and passing `--reuse-display=ID` reused the same ID across three helper launches. Video started, A/B frames and relative order stayed exactly unchanged in 3/3, and A kept marked `か` in 3/3. This avoids new topology changes during the relay launch; initial setup and tearing down the holder are still topology changes.

**Typing:** In the same-PID control, making Chrome B focused while Chrome remained frontmost blurred A and ended marked composition. When the helper actually activated, A blurred and marked composition ended with a regular helper with zero windows, an accessory/LSUIElement helper with zero windows, and a regular helper whose only window was a non-key panel on the virtual display (`SetFrontProcessWithOptions(kSetFrontProcessFrontWindowOnly)`, status 0). The same API also blurred A and ended confirmed composition with the windowless regular helper on the marked retest. Cooperative `NSApp activate` kept the composition in the windowless trial because the helper never became frontmost. The helper was never key in these trials.

[Chrome 159 source](https://github.com/chromium/chromium/blob/159.0.8154.59/content/app_shim_remote_cocoa/render_widget_host_view_cocoa.mm#L2155-L2184) cancels marked composition from `windowDidResignKey:` when the [default-enabled feature](https://github.com/chromium/chromium/blob/159.0.8154.59/content/common/features.cc#L147) is enabled. `applicationDidResignActive:` flushes a deferred key-resign notification; `resignFirstResponder` can also cancel. The retained-frontmost Chrome control shows that application resignation is not necessary. Starting the fixture browser with `--disable-features=CancelCompositionWhenWindowLosesFocus` did not protect marked text in either a same-PID key switch or a windowless regular helper activation (one marked trial each). External observation did not trace which internal callback ran first on the installed binary. Neither a non-key panel nor hiding/moving all helper windows is a fix for a helper that actually becomes frontmost.

**Cursor:** With `--restore-cursor`, the proxy restored the cursor only after native AppKit mouse-up handling. Session and HID senders each completed all 3 DOM updates and returned the pointer to (50,70) after all 6 clicks (all warp statuses 0); sampled displacement lasted about 42–81 ms. The window listing changed in both native routes; neither blurred A, and the HID run retained marked `か` (the session run did not establish it). With the same flag on, PID clicks produced all 3 DOM updates and no warp or sampled pointer move. This is cursor return, not invisible pointer isolation.

```sh
python3 generic/session_probe.py .work/display-late display-late --reps 2
python3 generic/session_probe.py .work/display-reuse display-reuse
python3 generic/session_probe.py .work/activation-virtual virtual-front-window --reps 1
python3 run.py .work/cursor-proxy pixels --mixed --variants regular-generic-restore-cursor --routes session hid pid --reps 1
```

## Staged relay and the covered-window failure (VM)

With a held workspace display, B on an unobscured part of the primary display or on the virtual display reached stable expected proxy pixels for 3/3 clicks each. With B fully covered by A, the first AXPress changed the fixture DOM once in each of two marked-IME trials, but the separate ScreenCaptureKit B screenshot held the same sampled hash; the proxy timed out on that step and did not replay. In the capture comparison, CGWindow returned both the old hash and a different hash but no expected pixels; the proxy window and display captures also lacked those pixels. The installed OS implements the CGWindow call through ScreenCaptureKit (observed in a process stack), so it is not a fully independent compositor check. The incoming stream also recorded a different hash in a covered trial without establishing the expected pixels. First missing stage: observed B render. This supports a visibility-dependent failure, not a finding about Chrome's internal compositor, nor proof of what happened on the stock real-Mac client. An attempted offscreen control using the sibling takeover probe was clamped to a 40 px strip on the physical display; AX worked and three capture-clock hashes changed. Fully offscreen coverage is unverified.

The catalog and travel pixel fixtures each recorded 3/3 `ready` stages. Both retained confirmed marked `か` until deliberate Return, with no sampled A focus, pointer, order, or bounds changes. The former used Cmd+A plus numeric input, submit-by-button, and a same-tab link; the latter used a checkbox, numeric input, and submit-by-button. The AX-text-enabled mixed-click regression completed 3/3. These are not end-to-end tests of native shortcuts, full form navigation, select/radio, alerts, or permission bubbles.

## Wider input and rendering spikes

| Approach | VM UX result | A interference | Incremental code / real-Mac requirements |
|---|---|---|---|
| Tagged HID or session tap → PID proxy | 6/6 tagged events caught per route and seen by the helper app, 0/2 first B steps; no events reached the proxy view. | Both routes moved the pointer. A kept marked text, no sampled blur/focus/order change or leaked fixture key. | About 50 lines in the research pixel sender; input observation/posting permission. Real client PID attribution and any native relative-HID path unverified. |
| `chrome.debugger` extension on already-running Chrome | In fully covered B, input became `7`, one coordinate submit reached DOM, capture hashes differed, six distinct screencast frames arrived, and an inactive tab opened in B. The input-through-screenshot portion took 99 ms. An Enter-only attempt in an earlier fixture did not submit. | Marked `か` held until deliberate Return; no sampled focus, cursor, z-order or frame change. | 83 lines in the extension and 122 for the test driver. Manual unpacked install worked without browser restart; the command-line load did not reach the fixture. Debugger banner, stock-client rendering, and production integration are unverified. |
| Running Chrome's remote-debugging toggle | Chrome 159 displayed the toggle and opened a listener on `127.0.0.1:9222`; legacy HTTP discovery returned 404. Toggled back off; did not attach. | Setup was interactive; no workload or IME trial. | No new code. Needs user consent and a compatible local client; not a silent workstation path. |
| SkyLight focus/targeted window fields | No new SPI in the relay. Prior [same-PID controls](../concurrent-window-control/REPORT.md) found that safe B-only posting did not send usable keys to B; staged focus + primer clicked B but made it key. | Prior tests lost A's input when B became key; non-key focus records alone did not prove delivery. | Reuses existing research probes; OS-version-sensitive. No measured reason to add SPI to the live path. |
| Keep B exposed on a held virtual display | Positive control for fresh AX-triggered proxy pixels; avoids relying on an occluded physical B surface. | No sampled A changes after setup and reuse. Adding the display itself is disruptive. | Existing `--reuse-display` support. Requires advance display setup and does not fix stock cursor routing. |

Next experiment: replace the Chrome branch's terminal capture with verified browser screenshots/frames while preserving the stock pixel receiver. Compare the **expected** target frame, external proxy screenshot and stock client observation; distinct hashes alone are not proof that the screencast carried the intended update.

## Opt-in CDP proxy and tagged redelivery

| Route | VM result | A interference |
|---|---|---|
| Chrome extension → `--chrome-cdp` proxy | With B fully covered, catalog, travel, and controls each produced 3/3 ordered DOM → CDP image → matching proxy frame → external expected-state screenshot sequences. | A stayed frontmost and focused, with no sampled cursor movement. Catalog, controls, and one travel run kept marked `か` until deliberate Return. A later travel run did not establish composition. |
| Tagged HID and session → `--tap-redelivery` | Each route caught 13 tagged events, completed 3/3 catalog DOM changes, and the external screenshot sender recognized states 0–3. Reposted clicks previously reached the app without reaching the view; setting target window fields and allowing the validated research sender through the cursor-distance guard restored delivery. | Both cursors moved about 579 points by the sample 35 ms after the swallowed move. No sampled focus/order change, A blur, or leaked fixture key. Marked IME was not established in either successful arm. |
| Existing AX PID path | Flag-off catalog and travel controls each completed 3/3; AX-text external writes also exercised in three trials. | Travel and AX-text tests kept confirmed marked text; no sampled focus/cursor/order change. Catalog did not establish marked text. |

Chrome for Testing 159.0.8154.107, VM only. The runner installs a disposable copy of the extension and pairs the exact active HTTP fixture tab to the authenticated bridge. This bypasses the incomplete manual setup without enabling file URL access. The live test did not isolate which manual prerequisite caused the old readiness failure. An early attached run still failed to show the changed marker; the periodic `Page.captureScreenshot` fallback supplied the first verified fresh frame for most actions in the successful runs. CDP **bypassed** the stale-video case in these tests; screencast alone and WindowServer capture were not fixed.

| Scenario | Evidence directory under `.work/` | DOM to external screenshot, three actions |
|---|---|---|
| Catalog | `cdp-final-covered-catalog` | 543, 357, 432 ms |
| Travel (marked IME) | `cdp-post-fallback-travel` | 240, 564, 353 ms |
| Shortcuts / selection / select / radio / alert / confirm | `cdp-controls-typeahead` | 513, 407, 269 ms |

See `stages.json`, `page.jsonl`, `bridge.log`, `relay.log`, and `sender.log` in each directory. `cdp-controls-typeahead/proxy-{before,after}.png` shows the initial field and final Complete state. The controls fixture uses Cmd+A/C/V/Z and checks selection, pasted text and undo before advancing. Native macOS select popup navigation did not advance the test; focusing the select and typing a character through CDP verified native select type-ahead instead. The final radio action passed through JS alert and confirm before completion. The Chrome dialog windows appeared in the window-list samples below A, changing that list without changing A/B's relative order or frames.

**Infobar:** `cdp-final-covered-catalog/{a,b}-{before,after}.png` shows the warning appearing in both windows. Catalog A's `innerHeight` and `visualViewport.height` dropped from 587 to 530 CSS px in about 140 ms while its outer frame, focus, and marked text were preserved. B's viewport settled at 335 CSS px, from 392 in the controls run; B remained non-focused during attach. The launch-only warning suppression flag was not tested.

Current [Chromium source](https://github.com/chromium/chromium/blob/main/content/browser/devtools/devtools_http_handler.cc) accepts approval-mode WebSocket connections at `/devtools/browser` without the GUID, and the [server setup](https://github.com/chromium/chromium/blob/main/chrome/browser/devtools/remote_debugging_server.cc) supplies the user-data directory for writing `DevToolsActivePort`. This is source evidence, not a successful connection on Chrome 159. The profile checked without the toggle enabled had no file. The prior toggle run observed port 9222 and HTTP 404, not the approval flow or the file while enabled.

### Cursor sampling (one move per cell, VM)

| Post / tap scope | Cursor at destination on swallow callback entry / after post returns | Swallow: sampled displacement | Immediate warp: sampled displacement |
|---|---|---|---|
| HID / HID | Yes / yes | Still displaced at 100 ms cutoff | 340 µs |
| Session / session | Yes / yes | Still displaced at 100 ms cutoff | 337 µs |
| Annotated / annotated | No / no | Not observed | Not observed |
| HID / agent PID | No callback / yes | Still displaced at 100 ms cutoff | Still displaced at cutoff; no callback |
| HID / agent PSN | No callback / yes | Still displaced at 100 ms cutoff | Still displaced at cutoff; no callback |
| PID-post to self / agent PID or PSN | No / no | Not observed; callbacks did run | Not needed |

Sampling starts after `CGEventPost` returns and polls roughly every 250 µs; these are single-trial sampled intervals, not visible-display duration or precise onset measurements. HID/session had already moved by callback entry and by the first query after the post returned, so returning NULL cannot undo that move. This does not resolve the precise update instant inside WindowServer. Annotated did call the matching tap without moving in this probe; this is not proof of proxy click delivery. PID/PSN scopes caught events posted **to** the process but not its own global HID post. This was a tagged test sender on the VM, not the stock agent.

## Normal Chrome debugger comparison

| Normal Chrome 159.0.8154.59 route | VM result | A-visible change |
|---|---|---|
| `chrome://inspect/#remote-debugging` → approval-only browser WebSocket | The VM's macOS Local Network prompt blocked the interactive setup. No listener or `DevToolsActivePort` was observed for that profile; no approval handshake completed. | Unverified live. Chromium source shows a prompt on each connection in the last active browser, then a global bar until the last approved connection closes. |
| Developer-mode unpacked extension, single B tab | The same prompt blocked loading and pairing. | Unverified in normal Chrome. Both the legacy and migrated warning paths in this Chrome version's source display the extension notice globally, even on a single-target attach. The preceding Chrome for Testing trial observed the two-window bar. |
| Launch control: `--remote-debugging-port=0`, browser WS, `Target.attachToTarget` only B | The port file contained the port and GUID path. The helper attached, read B's title and viewport, then detached. | A and B's before/attached window PNGs were byte-identical; neither showed a bar. Focused A with marked IME was not established in this control. Relaunch is required and this is not the approval path. |

Evidence: `.work/normal-chrome-local-network-blocker.png` and `.work/normal-chrome-launch-cdp/{a,b}-{before,attached}.png`. Exact-version source: [approval WebSocket and connection count](https://github.com/chromium/chromium/blob/159.0.8154.59/content/browser/devtools/devtools_http_handler.cc), [approval dialog and global connection bar](https://github.com/chromium/chromium/blob/159.0.8154.59/chrome/browser/devtools/chrome_devtools_manager_delegate.cc), and [extension global warning](https://github.com/chromium/chromium/blob/159.0.8154.59/chrome/browser/extensions/api/debugger/debugger_api.cc). No tested no-relaunch route established zero A-visible change.

### Normal Chrome live follow-up, no relaunch

Allowed the macOS Local Network prompt in the desktop GUI. Both debugger tests used the same already-running Google Chrome 159.0.8154.59 process (PID 3404) with disposable data and loopback-only fixtures. Viewport numbers are settled CSS pixels; A and B were separate windows. The earlier “blocked” results above are historical.

| Route | Visible result and A impact | Can it go away without stopping CDP? |
|---|---|---|
| `chrome://inspect/#remote-debugging` → browser WebSocket → attach only B | The toggle advertised `127.0.0.1:9222` and wrote `DevToolsActivePort`. Both WebSocket attempts raised **Allow remote debugging?** over A, including the second while the first remained open. The first dialog blurred A and committed marked `か` **before approval**. After Allow, focus returned to A and **Chrome is being controlled by automated test software** showed in A and B; both viewports went **959 → 903**. | **Yes, for the already approved connection.** After dismissing the second prompt, clicking the bar's × in A removed it in both windows and restored both viewports to **959**. The first WebSocket was still attached; its later protocol detach succeeded without another prompt. This does not eliminate the initial IME/focus/layout effects or the approval on new connections. |
| Developer-mode unpacked extension → `chrome.debugger.attach` only B | **“Parachute Debugger Fixture” started debugging this browser** appeared in A, B, and C (separate `Profile 1` in the same PID, without the extension). All three viewports went **959 → 903**. A stayed focused; marked `か` survived until deliberate Return. | **No.** Clicking × in A logged `extension-detached` in B with `reason: canceled_by_user`. Separate profiles inside one browser process did not contain the banner. |

Window captures: `.work/normal-live-debug/{a,b}-{before,attached}.png`, `approval-dialog{,-2}.png`, `a-dismissed.png` and `b-after-a-dismiss.png`. The second attempt was canceled, not approved. Extension and profile capture: `.work/normal-live-extension/{a,b,c}-{before,attached}.png`. The logs in each directory record viewport and IME events independently of CDP.

| Suppression candidate | Requirements / verdict |
|---|---|
| [`DeveloperToolsAvailability`](https://chromeenterprise.google/policies/#DeveloperToolsAvailability), [`CommandLineFlagSecurityWarningsEnabled`](https://chromeenterprise.google/policies/#CommandLineFlagSecurityWarningsEnabled), extension allowlist | The first changes which targets can be inspected (per-profile, dynamic refresh); the second controls warnings about startup command-line flags (browser-wide, not dynamically refreshed); the allowlist changes install eligibility. None sets the extension's manifest install location to policy or supplies the debugger suppression switch. The exact-version [infobar manager](https://github.com/chromium/chromium/blob/159.0.8154.59/chrome/browser/infobars/browser_infobar_manager.cc) only checks its generic policies for promotional bars. No managed values changed in this VM. |
| [`ExtensionInstallForcelist`](https://chromeenterprise.google/policies/#ExtensionInstallForcelist) | **Source-supported candidate for the extension path, not for the approval WebSocket.** Chrome's attach checks `Manifest::IsPolicyLocation`, independent of the startup flag. Use a signed extension with stable ID and an approved update source, configured by a trusted administrator in managed Chrome preferences (`com.google.Chrome`). The policy supports dynamic refresh, so a newly policy-installed extension may not need a browser restart; reattach after confirming the install in `chrome://policy` and `chrome://extensions`. Off-store force-install on macOS requires MDM, MCX/domain management, or Chrome Enterprise Core enrollment. User defaults, unpacked Developer Mode, and allowlisting are not equivalent. Not deployed or live-tested. |
| `--silent-debugger-extension-api` | Separate startup switch checked by the extension attach path; requires browser relaunch and does not suppress the approval WebSocket dialog/bar. Not tested live this round. |

There is still no measured route with **zero initial A-visible change** on the same running browser. For a long-lived direct connection, one explicit approval plus manual dismissal removes the persistent layout cost. Managed installation is the candidate for avoiding even the initial extension bar.

## Proxy-owned cursor warp (VM)

| Sender / tap | DOM clicks | Sampled move displacement | Post-to-warp, three moves |
|---|---:|---|---|
| HID / HID | 3/3 | 2.47 ms on one; not sampled on two | 5.41, 0.37, 0.40 ms |
| Session / session | 3/3 | 0.71, 0.70, 2.49 ms | 3.69, 0.80, 3.66 ms |

Both returned `status: 0`, with no sampled A focus or window order/geometry change and marked `か` preserved until deliberate Return. A sparse session watch did catch a transient cursor move. The sender sampled from post return through 35 ms, not cursor presentation on the display. Simulated human motion changed the observed position but did not demonstrate that PID-zero events updated the restore point between clicks. Actual hardware tracking and stock Skydive behavior remain unverified. See `.work/agent-warp-sampled/` and `.work/agent-warp-final/` for `host.log`, `sender.log`, `watch.log` and `result.json`. Flag-off PID control completed 3/3 DOM clicks. Early video-metrics runs had pixel stability timeouts; the warp experiment uses the sender's proxy screenshot marker without demanding stable independent B capture.

### Interleaved hardware-like motion (VM)

| Source between each of three agent clicks | Agent click results | Restore point after each move |
|---|---|---|
| VM desktop GUI, session warp | 3/3, `status: 0` | GUI moved to `(250,312)`, `(531,468)`, `(906,703)`, but all three restores returned to startup point `(50,70)`. A listen-only tap showed desktop moves are synthetic PID 627 (`devin-remote`), not PID 0. |
| PID-zero simulation, session warp | 3/3, `status: 0` | `(200,140)`, `(400,280)`, `(600,420)` exactly matched the latest simulated position, both in the proxy callback and independently after each warp. Sampled transit: 0.35 ms, 0.99 ms, not sampled. |
| PID-zero simulation, HID warp | 3/3, `status: 0` | The same three positions matched. Sampled transit: not sampled, 0.33 ms, not sampled. |

Setting PID zero **before** posting did not work: HID/session posts with all three source states acquired the posting PID. The local probe rewrote only its own tagged synthetic move to PID 0 from an upstream HID tap; a separate listener verified PID 0 on both routes. This exercises the proxy's PID-zero tracking branch, not physical mouse hardware. In all three trials A stayed focused with no blur or sampled order change, and marked IME survived until Return. The cursor coordinates changed by design. Stock Skydive and physical-device tracking remain untested.

Evidence: `.work/agent-warp-{human,pid-zero}-interleaved/` (`sender.log`, `host.log`, `result.json`), `.work/cursor-source-round.log` (GUI and direct-post source classification) and the local `.work/cursor-source-round.m` probe.

The separate flag-off PID regression run in `.work/agent-warp-round-pid-control/` timed out before posting a click (`{"stage":"pixel timeout","step":0}`, status 7). All 19 capture samples found the expected marker but consecutive proxy hashes did not stabilize. This run did not reach the new gate (which is only used for warp routes).

### Flag-off PID regression: fixture clock

The base B fixture updates a visible clock every 83 ms. The plain pixel fixture left the clock visible, unlike the mixed and task fixtures. With video metrics enabled, the sender checks successive hashes of the sampled proxy image, not just the matching button. On the unchanged fixture, step 0 passed after one identical pair, but step 1 timed out with 18/19 marker hits and no identical neighboring hashes (`status: 7`). There were no warp tap startup or delivery records. Hiding only the plain pixel fixture's non-button elements, including the clock, preserved the full-frame stability gate. All three post-fix background PID trials returned `status: 0`, three DOM increments, pixel steps 0–3 and three `ready` stages. A did not blur; marked IME survived in the one trial that established it. The unstable stage on the unchanged fixture was timing-dependent; none of the three post-fix trials failed or needed a retry.

```sh
python3 run.py .work/pid-clock-hidden-regression pixels --variants regular-generic-video-freshness --routes pid --reps 3 --video-target background
```

Evidence: `.work/pid-clock-live-repro/` and `.work/pid-clock-hidden-regression/` (`sender.log`, `host.log`, `result.json`, and `stages.jsonl`).

### Browser WebSocket follow-up (normal Chrome 159.0.8154.59, VM)

Used a disposable profile, with the debugging toggle and connection approval operated explicitly by the tester. No extension was installed.

| Trial | Result |
|---|---|
| Keep the approved WebSocket open, close the bar manually | A and B viewports went 957 → 901 → 957 CSS px. The same socket returned distinct flattened session IDs for B and C, and concurrent `Runtime.evaluate` calls returned their respective fixture titles after dismissal. |
| New client process, same running Chrome, first socket already closed | The approval dialog reappeared. The tester canceled it; the handshake did not complete. Earlier evidence also shows a new approval while the first socket is still open. |
| Restart disposable Chrome with the same profile | The listener came back on port 9222 without toggling again. The connection still prompted; explicit approval allowed attach and detach. |
| `Target.createTarget` with `background:true,newWindow:false` | The new inactive tab landed in **A**, not B, as verified with `Browser.getWindowForTarget`. Chrome 159's [Target schema](https://github.com/chromium/chromium/blob/159.0.8154.59/third_party/blink/public/devtools_protocol/domains/Target.pdl) has no `windowId` argument for creation; [the Chrome handler](https://github.com/chromium/chromium/blob/159.0.8154.59/chrome/browser/devtools/protocol/target_handler.cc) selects an eligible window in activation order for the chosen profile. Background alone does not satisfy B-only placement. |

Evidence: `.work/ws-round-fixture/` (`multiplex.mjs`, `multiplex.log`, `page.jsonl`, `a-bar.png`, `a-dismissed.png`, `reconnect-prompt.png`, `chrome-restart-prompt.png`, and `chrome-restart-probe.log`). This is a protocol/setup probe, not a proxy executor or a covered-window IME test. No automatic debugger approval or bar dismissal was added. The no-extension catalog, travel and controls paths were not tested.

### Native browser WebSocket executor (normal Chrome 159.0.8154.59, VM)

B started fully covered by A. One loopback browser socket carried B's flattened session, input and video; no extension was loaded. Before connecting, the harness held marked `か` for six seconds without a connection attempt or early commit. After deliberate commit and focus on the fixture's idle button, the last logged deferral preceded the approval attempt by 5.06–5.57 seconds in the table's runs. The operator clicked Allow and closed the bar. In catalog, A's viewport went 643 → 587 → 643 CSS px and B's went 448 → 392 → 448. The HID/AX gate does not detect an exact marked range or prevent input resuming between the gate and the prompt.

| Trial under `.work/` | Staged result | A during workload |
|---|---|---|
| `cdp-ws-catalog-final` | Status 0, 3/3 stable stages; DOM → external proxy screenshot 354–370 ms | Marked `か` preserved until deliberate Return; no sampled change in focus, cursor, frames, or order. |
| `cdp-ws-travel` | Status 0, 3/3 stable stages; 356–584 ms | Marked `か` preserved until deliberate Return; no sampled change in focus, cursor, frames, or order. |
| `cdp-ws-controls-dialog` | Status 0, 3/3 stable stages; 314–436 ms; alert accepted and confirm canceled | No sampled focus or cursor change. Temporary dialog windows appeared below A; A/B relative order and frames stayed unchanged. Setup composition was verified, but workload composition did not start. An earlier marked workload reached 2/3 and timed out at the dialogs (`cdp-ws-controls-settled`); another attempt produced Latin `ka` and stopped at setup (`cdp-ws-controls-ime`). |
| `cdp-ws-catalog-middle` | CDP middle-click opened the link in B's window: `Browser.getWindowForTarget` returned 940350751 for both targets. Stage chain reached 3/3; inactive status was not verified. | **Failed isolation.** B rose ahead of A, focus changed, and A's marked text committed before deliberate Return. Normal mode does not dispatch this link gesture. |

Stable stages pair independent DOM effects with new screencast hashes, matching proxy hashes, and changed external screenshots with stable expected pixels. See each directory's `result.json`, `stages.json`, `relay.log`, `page.jsonl`, `watch.log` and `proxy-{before,after}.png`. Screenshot fallback is implemented; screencast supplied the matched frames above. The extension catalog regression (`cdp-extension-ws-regression`) reached 3/3 with no sampled A change, without marked IME. Physical Mac behavior and native relay reconnect were not tested; reconnect approval behavior was measured by the separate protocol probe above.

### New-tab isolation and practical workflow (normal Chrome 159.0.8154.59, VM)

In `.work/ws-new-tab-matrix/`, A held marked `か` before each case. The protocol probe checked the new target's window ID and sampled page focus/visibility; the independent watcher checked A's focus, cursor and ordering. The initially measured destination was a fixture URL that returned 404; the window results are observations of target creation and placement, not of destination usability. The practical run below verifies a working destination.

| Strategy | Destination | A focus / marked text / original window order |
|---|---|---|
| `window.open` with user gesture and `noopener` | B, focused destination | A lost focus in samples, committed early, and window order changed |
| `Target.createTarget` with `newWindow:true,background:true`, then virtual-display placement | Separate inactive window, outside A/B | No sampled A focus change or early commit; original order unchanged |
| CDP middle-click and Cmd-click | B, hidden destination | Both lost A focus in samples, committed early, and changed window order |
| Middle-click and Cmd-click with CDP focus emulation | B, hidden destination | Same interference in both cases |
| Prior inactive-tab `ax-link` experiment from `concurrent-window-control` | B, focused destination | A lost focus in samples, committed early, and window order changed |

Chromium's mouse injection calls `widget_host_->Focus()` before forwarding the event; Blink focus emulation did not remove the measured interference. The ordinary WebSocket relay instead requests a separate inactive window with virtual-display bounds at creation, verifies the actual bounds and window ID, and switches the proxy's flattened session on the original approved socket. It does not use the prior AX path in production. The new window adds a stack entry on the virtual display; that is not an A/B reorder.

| Trial under `.work/` | Staged result | A during workload |
|---|---|---|
| `ws-controls-marked-final` | Status 0, 3/3 ready; alert accepted, confirm canceled; DOM → external screenshot 313–536 ms | Marked text preserved; A/B order and frames unchanged despite temporary dialog windows |
| `ws-practical` | Status 7, 2/7 ready; new window placed and proxy attached, but the server rejected the destination query (404). No submit attempted. | Marked text preserved; A/B unchanged |
| `ws-practical-fixed` | Status 0, 7/7 ready; separate window 629963144 on display 41, then search/result/form/submit workflow completed. DOM → external screenshot 149–420 ms. One injected unknown Return, one independent submit, no replay. | B started covered; A retained marked text until deliberate Return. No sampled A focus, cursor, or A/B order/geometry change. |

The older marked-controls timeout occurred after the radio was verified, before dialog completion and the final marker. Its logs do not identify whether opening or handling the dialog stalled. The passing executor explicitly acknowledged both dialog operations; reselecting Hiragana and composing manually addressed a separate marked-text setup failure. The practical run used the same manual IME fallback. See the per-run DOM, relay, watch and stage logs plus the final proxy screenshots. The practical test's submit evidence is fixture-local, not a guarantee that arbitrary sites offer a reliable readback. Physical-Mac behavior remains unverified.

## Video and coordinate relay (normal Chrome 159.0.8154.59, VM)

Capture measured B for three seconds **before** requesting CDP reference screenshots. A was foreground. A heartbeat proves B's JavaScript was alive; rAF and Canvas draw-call counters do not prove a surface was presented to WindowServer. Numbers in the capture columns are distinct fixture colors per valid run, not frame counts.

| B condition | n | rAF Δ / draw Δ | SCStream | SCScreenshotManager | CGWindowList | CDP (later) |
|---|---:|---|---:|---:|---:|---:|
| Fully covered, same Chrome | 3 | 0 / 0 | 1 | 1 | 1 | 3 |
| Partially covered (42%), same Chrome | 3 | 167–169 / 18 | 6 | 6 | 6 | 3 |
| Extended virtual display reused across trials | 3 | 167–168 / 17 | 6 | 6 | 6 | 3 |
| Minimized, same Chrome | 3 | 0 / 0 | No images | 1 | No images | 3 |
| Fully covered, separate Chrome process and profile | 4 | 0 / 0 | 1 | 1 | 1 | 3 |
| Fully covered, diagnostic `--disable-backgrounding-occluded-windows` | 3 | 167–168 / 17 | 6 | 6 | 6 | 3 |
| Fully covered, timer writes instead of rAF writes | 3 | 0 / 2 | 1 | 1 | 1 | 2–3 |

In the ordinary rAF fixture the first missing stage is **rAF/draw**, not SCStream callbacks: covered B was `hidden`, and SCStream still returned 21–23 samples with one unchanged marker in the same-process runs. The diagnostic flag restored rAF and fresh pixels across all three OS capture sources at the same full cover; a separate Chrome process/profile did not. The timer control disproves “hidden B cannot update Canvas at all”: B issued two draw calls, but no OS source showed the new markers. That leaves compositor submission/presentation vs OS capture of the hidden surface unresolved; Canvas writes alone cannot separate those stages. Minimized B also had no SCStream image despite a successful start and no legacy CG image. Another Space was not tested.

CDP snapshots were taken afterward for a reason: rAF advanced during the CDP interval (e.g. +2–7 in ordinary covered trials), without a measured A/B placement change. CDP can get fresh pixels, but is not a passive reference for whether B was presenting before capture. Keep a virtual display or explicit CDP fallback as candidates; do not ship the diagnostic Chrome flag on this evidence.

Evidence: `.work/video-matrix-final/` (`page.jsonl`, `capture.jsonl`, `cdp-*.png`, `result.json`). The partial row uses three valid captures in `.work/video-matrix-vm/` for the source comparison; the draw count uses the two later instrumented trials. The separate-profile row includes two valid repeats from `.work/video-gesture-measured/`. Discarded runs never established the intended window order.

Repro from `research/proxy-relay`:

```sh
clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations \
  generic/VideoProbe.m -framework AppKit -framework ScreenCaptureKit -framework CoreMedia \
  -framework CoreVideo -framework IOSurface -framework ApplicationServices -o .work/video-probe
python3 generic/video_probe.py .work/video-repro --reps 3
python3 generic/video_probe.py .work/gesture-repro --cases ax-gesture pid-gesture hid-gesture --reps 3
```

### Canvas while A was operated in the same Chrome process

The external native sender interleaved three A mouse/typing bursts with eight agent coordinates (hover, down, five drag points, up). B was partially visible; the generic proxy was on the reused virtual display. No CDP input was sent. The two direct event routes bypassed the proxy receiver but still sampled the same proxy video.

| Route | n | First missing stage | B and proxy result |
|---|---:|---|---|
| PID post to generic AX/geometry proxy | 3 | In-window hover, press and four drag points reached the view; outside drag/up reached the helper app but not the view. The bridge bounds guard sends outside events back to AppKit and clears its held state. | No B pointer events or painted press, trail, or release. AX resolves objects at press; it does not forward a raw Canvas pointer stream even inside the view. |
| Direct PID post to Chrome B (native control) | 3 | No B pointer event after posting. | No target or proxy marker. PID targeting alone did not route the gesture to inactive B. |
| Direct global HID to B (native comparison) | 3 | Hover reached B; received moves showed no held button. | No matching press/capture/trail/outside release. Not an isolated input path. |

Through the generic proxy and direct PID, A received three presses and typed `111` in each run; no sampled A key-window loss, frontmost change, reorder/geometry change, helper activation, or agent cursor displacement. Global HID moved the cursor by about 1,132 points, lost A key-window focus in samples, and delivered only two of the three A presses despite the three text updates; Chrome still sampled as frontmost. No pointer cross-delivery was identified by coordinate matching and no unexpected B keydown appeared. A missed press is interference, not proof of where it went.

No successful end-to-end trajectory or event-to-frame latency could be measured: there was no B gesture marker to time. In the generic probe, in-window receipt and the external proxy were independently checked; the screenshots before/after remained visually blank in the Canvas area. See `.work/video-gesture-measured/ax-gesture-1/proxy-001.png` and `proxy-018.png`. The table uses `.work/video-gesture-repeat/` for AX/HID and `.work/video-gesture-measured/` for direct PID; initial placement failures are logged separately. Timestamped sender coordinates, view receipts, B event sequence/buttons/capture, and 180 ms external proxy sampling are in the per-trial `driver.jsonl`, `host.jsonl`, `page.jsonl`, and `proxy.jsonl`. The next experiment should keep bounds-independent gesture ownership through release **and** compare a real pointer executor; changing the bounds guard alone would not make AX emit a Canvas trail.

Physical mouse and stock-client tests are separate: [Stock Skydive checks](STOCK-SKYDIVE-CHECKS.md).

### Continuous WebSocket pointer relay (VM follow-up)

The bridge now retains the synthetic sender that pressed inside the proxy until that sender releases. Drag and up stay with the owned view even outside its bounds. The WebSocket executor sends each move during the gesture, not as a replay on mouseup. Drag moves use the held button as both the CDP `button` and `buttons` state. In the first diagnostic trial, `button:"none", buttons:1` drew the inside trail but did not retain Blink pointer capture or deliver outside events; the held-button variant did both. Coordinates are extrapolated, not clamped: the fixture's 600-CSS-pixel canvas received its last drag at x=648 and release at x=678. AX actions were not changed.

Both conditions use normal Chrome with a disposable profile and separate windows A/B in the same browser process. The diagnostic harness uses an explicitly launched loopback DevTools port (`--cdp-ws-test-launch-endpoint`), not Chrome's approval listener. The ordinary `--chrome-cdp-ws` endpoint still requires manual approval. In the virtual condition `--cdp-ws-native-video` keeps the native SCStream proxy and uses CDP for input only. In the fully covered condition CDP supplies both input and video.

| B placement / proxy video | Valid trials | Ordered Canvas path | Outside release / capture | Distinct blue trail sizes before up | Press / first trail / release to sampled pixels (ms) |
|---|---:|---|---|---|---|
| Reused virtual display / native | 3 | 8/8 per trial, max error 0.00 CSS px at 0.01 px resolution | 3/3 / 3/3 | 5, 5, 5 | 94.0–116.1 / 46.7–199.5 / 62.2–72.3 |
| Fully covered / CDP | 3 | 8/8 per trial, max error 0.00 CSS px at 0.01 px resolution | 3/3 / 3/3 | 3, 4, 3 | 26.5–457.8 / 161.0–179.4 / 66.8–222.7 |

Eight events are hover, down, five held moves, and up; both capture transition events arrived separately, with one pointer ID. Latency is host receipt of the fixture's DOM event log to the first external proxy screenshot with the corresponding marker. HTTP logging delay and screenshot cadence limit precision; these are not compositor timestamps or timings for every drag point. A received three human presses and the expected `1 → 11 → 111` in each trial. Across 149–155 watcher samples/trial there was no sampled A focus, frontmost app, relative order, geometry, or helper activation change and no coordinate-matched cross-input or unexpected B keys. Sender pre/post cursor samples showed 0.00 pt movement. This run did not exercise physical input, marked IME, high-rate drags, or arbitrary viewport layouts.

Evidence: `.work/ws-continuous-final/ws-{virtual,covered}-{1,3}/` plus replacement trials in `.work/ws-continuous-repeat/` and `.work/ws-covered-replacement/`. Two initial placements (one per condition) failed the pre-trial global window order check and are excluded. That gate is now only required for overlapping windows; the virtual replacement still required A focused before driving. External screenshots show the growing trail and release marker in both valid first trials.

### Presentation versus capture follow-up

IOSurface IDs/seeds are from **ScreenCaptureKit output buffers**, not Chrome's CALayer contents. In both valid covered timer runs and all three visible diagnostic runs, SCStream recycled two surface IDs while seeds and display timestamps advanced and every sample reported status 0. Covered timer B still returned one color (22 samples per trial), vs six colors (40 samples per trial) with occlusion backgrounding disabled. Output-buffer turnover alone therefore does not show fresh source presentation.

A browser-level Chromium trace ran during native capture, before any target screenshot. In `.work/ws-presentation-trace/timer-covered-1/`, B's renderer emitted four Canvas user-timing marks across the trace, but no renderer-local commit or submit-to-presentation trace events; SCStream saw one color in 23 samples. The virtual-display positive control (`.work/ws-presentation-visible-control/virtual-1/`) emitted 27 marks, renderer commit and submit-to-presentation events, and six colors in 33 SCStream samples. Browser/GPU/other-renderer activity remained visible in the covered trace, so the missing events were not a global trace failure. This points upstream of native capture for covered B in this diagnostic, but does not trace the exact Chrome layer through WindowServer or rule out additional capture issues. No CALayer or CARenderer hook, video-frame callback test, or separate Space run was completed.

```sh
make -C generic
clang -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations \
  generic/VideoProbe.m -framework AppKit -framework ScreenCaptureKit -framework CoreMedia \
  -framework CoreVideo -framework IOSurface -framework ApplicationServices -o .work/video-probe
python3 generic/video_probe.py .work/ws-gesture-repro --cases ws-virtual ws-covered --reps 3
python3 generic/video_probe.py .work/ws-trace-repro --cases timer-covered diagnostic-covered --trace --reps 1
```

### Approved WebSocket and marked Japanese Canvas follow-up (VM)

Normal Google Chrome 159 launched with disposable profiles and no launch-time debugger flag. A and B shared the same Chrome process. In each measured placement the operator enabled remote debugging in `chrome://inspect/#remote-debugging`, tabbed from the draft to the idle button, approved Chrome once, and dismissed the automation bar. The relay opened the ordinary approval endpoint and reused one browser WebSocket across three drags and the click control in that placement (one attempt, one attachment). Approvals were not scripted. The fixture reports viewport sizes directly; the harness opens no inspection WebSocket.

```sh
python3 generic/video_probe.py .work/approved-canvas-repro --approved --cases ws-virtual ws-covered --reps 3
```

Follow the shell's two operator checkpoints for each disposable profile. Verify A/B's original viewport heights before starting the workload; A returned from 567 to 623 CSS px, and B from 357 to 413. The harness resets both fixtures between trials without navigating or reattaching. A real Hiragana composition of `か` is required before every drag; the movement-only workload interleaves three simulated human pointer moves in A without editing its draft. Return is posted deliberately after outside release.

| B placement / video | Ordered pointer events; capture and outside release | Marked `か` until Return | Trail sizes before release | Press / first trail / release to sampled proxy pixels |
|---|---|---|---|---|
| Reused virtual display / native | 8/8 each; 3/3 | 3/3 | 5 each | 41.1–209.1 / 130.6–150.7 / 176.8–199.6 ms |
| Fully covered / CDP | 8/8 each; 3/3 | 3/3 | 3 each | 356.3–407.1 / 89.5–153.3 / 192.5–371.1 ms |

Mapped errors rounded to 0.00 CSS px. The latency clock starts at host receipt of the B event log and ends at the first external proxy screenshot with its marker. In every movement-only trial A received the three intended moves, did not blur, and committed exactly once after Return. In 132–139 watcher samples per trial, there was no A focus loss, foreground change, helper activation, relative window reorder, or geometry change. Agent posts displaced the sampled cursor by 0.00 pt; no coordinate-matched pointer leakage in either direction or unexpected keys in B were observed.

In one extra control per placement, the simulated human also clicked A's own button. Chrome committed `か` without blurring the draft, 1.9–2.2 ms after the human mouse-down post and 73.8–78.6 ms **before** the first agent hover was posted. B still received the full drag. This separates normal human-click behavior from agent interference; the movement-only trials do not claim survival while clicking or typing new characters.

Evidence: `.work/approved-canvas-dismissed/ws-virtual/` and `.work/approved-canvas-final/ws-covered/` contain the one-attempt/one-attach logs, per-drag results, Canvas and composition events, window samples, sender traces, and external pixels. An earlier virtual set established isolation but included two drags before the bar was dismissed; it is not included in the table. A separate Space and physical-Mac/stock-Skydive behavior were not tested.

### Concurrent held Canvas drags: approved WebSocket, virtual B

`python3 generic/video_probe.py .work/dual-held-repro --approved --dual --cases ws-virtual --reps 3`

Same setup as the approved virtual row: normal-launch Chrome, A/B in one process, manual approval with A idle, bar dismissed, one socket, and B video captured natively from the reused display. A now uses the same Canvas fixture as B (plus the marked-text editor). The probe posts A's held gesture globally with `CGEventPost(kCGHIDEventTap, ...)`; B still receives PID-targeted events at the proxy, relayed to Chrome by CDP. The probe uses three held moves in A and the original eight-event B drag, with roughly 230 ms between B posts; this is not the 32 ms/8 ms headless test. Each drag ends with an outside release and a separate inside click. The A-only control uses the same press and starts with marked `か`.

All host-side times use `CLOCK_UPTIME_RAW`: sender posts in `driver.jsonl`, B proxy arrival (`surface-input`) in `host.jsonl`, DOM report receipt in `page.jsonl`, and window-screenshot observations in `human.jsonl` and `proxy.jsonl`. DOM receipt includes the fixture's loopback reporting delay; screenshot observation includes sampling and readback, not compositor presentation time.

| Starts first | Trials | Matched path including next click (A / B) | Distinct growing trail sizes while **both** buttons were held (A / B) | A's IME commit after A press |
|---|---:|---|---|---|
| A alone | 3 | 9/9 per trial / no B posts | Not applicable; three A trail sizes before release | 15.9–17.3 ms |
| A | 3 | 9/9 / 10/10 per trial | 2–3 / 3–5 | 8.1–16.8 ms |
| B | 3 | 9/9 / 10/10 per trial | 2–3 / 3–4 | 1.7–1.9 ms |

In all six overlaps, both Canvases drew before either released. Each Canvas gained capture with `buttons=1`, received every held move with capture and `buttons=1` (A three, B five), received an outside up and lost capture with `buttons=0`, and registered the separate next inside click. A's controls had the same capture, outside release and next click; one control also logged an extra uncaptured `buttons=1` move at its next-click position. In B-first runs `か` remained marked for 236.8–237.0 ms after the B press, then committed after A's press. The A-only control shows the A press is sufficient to commit; the paired runs do not show a B-induced commit.

| Clock interval | Observed range |
|---|---:|
| A post → A DOM report (including A-only controls) | 1.9–63.5 ms |
| B post → proxy arrival | 0.3–98.0 ms |
| B proxy arrival → B DOM report | 1.9–23.6 ms |
| A DOM press / first held move / outside up → A window pixels | 68.9–229.3 / 30.9–388.6 / 114.3–281.7 ms |
| B DOM press / first held move / outside up → proxy window pixels | 81.2–304.5 / 71.8–433.3 / 132.8–390.1 ms |

Across 138–146 watcher samples per paired trial there was no sampled A focus loss, foreground change, helper activation, or A/B/proxy reorder or geometry change. B posts displaced the sampled cursor by 0.00 pt; A's simulated moves intentionally drove it. Every paired press, held move and release matched its own path, with no unmatched button-bearing Canvas input or unexpected key in B.

Evidence: `.work/dual-held-final/ws-virtual/` has all nine trials on one attachment (one approval attempt), plus raw logs and screenshots. In `a-first-1/`, compare `human-{004,007}.png` and `proxy-{005,007}.png`; both trails visibly grow during the overlap. Earlier attempts did not produce dual-drag runs: concurrent ScreenCaptureKit screenshot sampling stalled, and the legacy A capture attempt did not yield pixels. The reported run used `screencapture -l` for both external observations without changing B's native proxy-video route. Physical mouse and stock Skydive were not tested.

### VM stand-in: act on newly visible pixels

On `eb14e74`, normal Chrome 159 used one manually approved WebSocket (one approval attempt, one attachment), with the automation bar dismissed. Both B and the interactive proxy stayed on the reused virtual display. The stand-in posts the first stroke, then scans external `screencapture -l` PNGs of the proxy for a purple square. B chooses its location randomly only after the first stroke's release. The stand-in does not consume DOM/CDP data; fixture reports are for scoring and confirming the A workload.

| A workload | Confirmed second-stroke hit and visible teal ink | A updates after target reveal and before B's second release | Target draw report → first positive stand-in image |
|---|---:|---:|---:|
| Idle | 3/3 | — | 224–234 ms |
| Continuous typing | 3/3 | 6–7 input updates | 220–232 ms |
| Continuous Japanese composition | 3/3 | 4 marked updates | 53–65 ms |
| Held drag | 3/3 | 4–5 held moves | 67–229 ms |

Host monotonic clock: target draw report → next rAF report **0.9–14.3 ms**; target draw report → independent positive proxy sample **75–204 ms**. The two external samplers poll independently, so either can see the target first: these are first *observed* images, not the first compositor frame. Stand-in image detection → decision **0.02–0.05 ms**; decision → request **0.03–0.05 ms**; request → proxy entry **0.32–3.29 ms**; entry → B pointerdown report **2.05–3.22 ms**. B pointerdown → first Canvas ink report **122–140 ms** includes the intentional 120 ms drag pacing; ink report → external proxy readback **92–322 ms**. The largest unexplained intervals are in pixel observation, not decision or delivery. DOM times are loopback receipt, not compositor presentation timestamps.

The physical preview opened and closed in all 15 trials without becoming key. In the final run there were no sampled A focus, foreground, A/B/proxy order or geometry changes, draft blurs, or unexpected B keys. Native video kept queuing, with a maximum logged frame gap of **171 ms** (typing trial 2); this does not prove every frame was fresh. No agent-post cursor displacement was sampled. No IME commit preceded B's second release; later commits did occur while simulated typing was still running. An earlier complete run had three empty AX focused-window samples in one IME trial without changing the foreground PID or blurring the draft; their cause was not established.

**Stop (VM stand-in queue only):** In 3/3 trials, stop arrived with the second stroke queued in the stand-in. The preview reopened and reclosed. Each trace shows one proxy down and one B down total (first stroke), no post-stop stand-in posts or B pointer events, and no second ink. This does not show that an already dispatched CDP command can be recalled.

Reproduce with `python3 generic/adaptive_probe.py .work/adaptive-repro --reps 3` after building the relay and native probe. See `.work/adaptive-approved-final/` for shared-clock logs, per-trial scores, and `idle-1/{preview-open,proxy-008}.png`. The initial launch that failed at B readiness is excluded.

**Stock Skydive (physical Mac): not tested.** `generic/realmac.sh stock-adaptive` uses the same fixture and scorer; see [STOCK-SKYDIVE-CHECKS.md](STOCK-SKYDIVE-CHECKS.md) for how to correlate client-side waiting or cancellation with host-stage logs.

### Parking and stop boundaries (VM diagnostics, not integrated)

①: `origin/devin/1797343259-virtual-windows` at `6e7e488` (`VirtualWindows.mm`, `ChromeEngine/transplant.js`, `research/ai-workspace/HANDOFF.md`). The diagnostic uses an AX move stand-in for direct parking and runs the branch's transplant routine with a disposable unpacked extension. Chrome for Testing 159 uses a launch-time loopback endpoint here, not the prior normal-Chrome manual approval. The browser socket stays open throughout the trial.

| Test | Observed |
|---|---|
| WebSocket first / extension first | Three each. Both could read the same page; explicit detach left the other attachment able to read. Adding the extension reduced the CSS viewport from 610×357 to 610×300; it was still 610×300 after the detach observation. Do not infer bar dismissal or restored mapping. |
| Direct AX move | 3/3 retained CGWindowID, Chrome window/tab, CDP target and document. |
| Tab transplant | 3/3 changed CGWindowID and Chrome window ID, retained tab, CDP target, document and tested page session. |
| Same-tab navigation | 3/3 kept window and target IDs, changed document time origin. |
| Background new window | 3/3 yielded distinct CDP target and Chrome window IDs. Native/AX adoption and proxy retargeting of that new window were not tested. |

Stop samples used native proxy screenshots and a separate, test-only epoch gate with direct CDP dispatch. The gate deliberately withheld frame updates in the stalled control; this did not induce a native capture stall. It also did not exercise the production receiver queue.

| Boundary | Observed |
|---|---|
| No new frame / stop during decision | 3/3 each blocked the stale ticket, including after resume; B received no down, move, or up. |
| Drag sent, acknowledgement outstanding | 3/3 sent the move before stop and received the wire reply after stop. B logged a held move, then cleanup up and capture loss; the cleanup sequence generated a Canvas click. No queued old down was admitted after resume. Release is not rollback. |
| Press only, button expected held | Unresolved. The CDP API acknowledged down, but no independently observed DOM down arrived in the press-only control. A previous attempt sent cleanup and got acknowledgements without an observed DOM down or up. No clean-next-click claim. |

Evidence: `.work/parking-press-control/` and `.work/parking-stop-two/` (browser/extension transitions, fixture receipt, wire acknowledgements and native proxy traces). Repro: `python3 generic/parking_probe.py .work/parking-repro --browser "$CHROME_FOR_TESTING"`. This diagnostic does not claim combined adaptive/parking success under production-equivalent permissions. See [PROCEDURE.md](PROCEDURE.md) for portable invariants and remaining physical-Mac work.

### Three windows fully within one virtual display (VM native-video control)

Normal Chrome 159, one process, three 500×375 windows fully contained on the same 1280×720, 1× virtual display; preview closed. The table is back-to-front. Each proxy used native window capture, with a separate color and changing-width interior marker on its source. Counts are queued frames vs distinct native-proxy screenshot marker readings over about three seconds per trial.

| Placement | Trials | Queued frames per window | Distinct marker readings, back / middle / front |
|---|---:|---:|---|
| 0 px | 3 | 78–96 | 1–2 / 1–2 / 5–6; the two-value cases changed only at the beginning |
| 1 px stagger | 3 | 88–97 | 6–7 / 5–6 / 5–6 |
| Broad strips (365 px stagger) | 3 | 92–95 | 5–6 / 6 / 6 |

One pixel was one point at this display scale. The narrow-strip trial refreshed interior pixels that were covered by the neighboring windows, with no overlap with the physical display. The broad-strip row is not a no-overlap control: the installed Chrome clamped these windows to at least 500×375 and three such rectangles cannot fit without overlap on this workspace. This extends `0a33d46`'s narrow-strip result (its windows intersected the physical screen behind A), but is a native-video-only comparison: no approved WebSocket, pixel-target click/drag, delivery/latency correlation, or human workload was scored. The foreground PID differed at two sampled checkpoints while a separate regression was running; the measured B placements and relative order matched the requested layouts. Evidence: `.work/stack-native-measured.log` and `.work/stack-native-measured/` (screenshots and per-proxy native queue logs). Repro: `python3 generic/stack_probe.py .work/stack-repro --browser "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"`.

### Three-window routing with one manually approved connection (VM)

Normal-launch Chrome, one manually approved browser WebSocket per session, three page sessions and three native video proxies. All B windows were 500×375, fully on a 1920×1080, 1× virtual display, with preview closed. The stand-in used only outside proxy PNGs for target selection; a diagnostic router sent CDP coordinates directly rather than exercising the production proxy receiver. DOM reports scored delivery and latency. Each admitted target received a click followed by a drag with a captured held move; the Canvas emitted a click at drag completion too.

| Placement (3 trials per session) | Earlier approved control: queued frames / distinct marker readings (back to front) | Control: admitted targets / draw report → proxy sample | Typing: admitted targets / latency | Marked IME: admitted targets / latency |
|---|---|---|---|---|
| 0 px | 94–96 / 1 / 1–2 / 5–6 | 3/9, front only; 90–304 ms | 3/9, front only; 473–671 ms | 3/9, front only; 530–642 ms |
| 1 px | 92–99 / 6 / 5–6 / 6 | 9/9; 113–619 ms | 9/9; 586–1027 ms | 9/9; 667–1039 ms |
| No overlap (520 pt pitch) | 97–98 / 6 / 6 / 6 | 9/9; 87–322 ms | 9/9; 602–1084 ms | 8/9; 503–1033 ms |

All sessions blocked their six fully covered back-window decisions even though their video queues kept advancing. Where targets were admitted, each of the 124 observed downs matched the only in-flight request's intended window and hit its target. In the IME no-overlap miss, B0 logged a new draw but the decoded old and new target centers were identical at the detector's resolution. The gate made no request; native marker content still changed six times. Latency is from host receipt of the Canvas draw report to a positive screenshot/decode, not compositor presentation, and includes probe wait and serial sampling. Do not compare those ranges as an IME overhead benchmark. A had 5–14 ordinary or marked updates per routed batch; no composition end, draft blur, sampled focus/order/bounds/cursor change, or A pointer event occurred in those intervals. The earlier control's typing fell between deliveries, not during them.

Evidence: `.work/stack-wide-approved/`, `.work/stack-approved-typing/`, and `.work/stack-approved-ime-manual/`. Repro with `python3 generic/stack_probe.py .work/stack-approval-repro --relay --human ime --browser "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"`. Follow the printed approval and input-source checkpoints; use `--human typing` for the separate typing workload.

### Stop after a DOM-acknowledged press (VM)

Chrome for Testing with the launch-time loopback endpoint, Japanese input and production receiver not exercised. Waited for trusted Canvas `pointerdown` in a synchronous page event buffer before invoking cleanup. A priming cycle plus settling before the measured press made 12/12 downs observable; the priming cycle itself did not reliably emit down. The matrix does not isolate which timing change mattered.

| Method | Result between stop and next input (n=3 each) | Next mouse click |
|---|---|---|
| Mouse release at last position | Up and capture loss with `buttons=0`, but also a click in 3/3 | 3/3 normal |
| `Input.cancelDragging` after mouse down | No up, cancel, or capture loss in 3/3 | 3/3 looked normal after a fresh unpressed move; not proof of cleanup at stop |
| Leave mouse alone | Same lack of a terminal event in 3/3 | Same result as `cancelDragging` |
| `touchCancel` after touch start | Trusted cancel and capture loss, no click, 3/3 | 3/3 normal |

No tested mouse approach both terminated the stopped gesture and avoided a click. A normal subsequent click is insufficient evidence that an old press was cleared before resume. Evidence: `.work/press-dom-ack/probe.jsonl`; reproduce with the earlier parking command plus `--press`.

### Manual approval with evacuation (VM)

**Original failure.** In `.work/parking-adaptive-approved/`, direct AX evacuation produced the first and second strokes. After transplant and navigation, the B Canvas reported hover, a held move and up at the requested first-stroke coordinates, but no down or capture. This is the first observed difference in input receipt. The fixture starts drawing on down and creates the random target only after an inked stroke ends; the absent target therefore does not identify a video freeze. The new native window (1721) was the origin of all 145 queued video frames, with seven logged hashes; its proxy screenshot showed the orange release marker but no purple target. Move and up from the same flattened session also argue against an entirely wrong or detached session. The failing press was not instrumented inside Chrome, so the exact reason for the missing down remains unknown. The other historical attempt, `.work/parking-adaptive-approved-primed/`, stopped at `probe extension worker missing` before evacuation.

**Paired diagnostic.** With normal-launch Chrome, one manual approval and one browser WebSocket, each pair ran the same random-target Canvas task after AX move and after transplant. The worker was discovered by polling after a fixture content script woke it; its manifest name was checked before using it. Extension and page WebSocket attachments were exercised in both orders before the adaptive trials. This is not a test of approved-connection retention in ①'s integration.

| Concurrent synthetic workload in A | Direct AX move: hit, DOM ink and proxy ink | Tab transplant: hit, DOM ink and proxy ink | A updates during B's gesture sequence |
|---|---:|---:|---:|
| Continuous typing | 3/3 | 3/3 | 4–9 per trial |
| Japanese Romaji/Hiragana | 3/3 | 3/3 | 7–9 marked-text updates per trial |

Direct AX move retained the native and Chrome window IDs; transplant replaced both, the earliest identity difference, while retaining tab, target, page session, main frame and document at the move. The following navigation replaced the document and loader. Native bounds were 610×500 points and DPR was 1 in both paths. The settled CSS viewport was 610×357 for all transplants and 610×357 once / 610×413 five times for direct moves. An earlier iteration stopped when a 610×413 viewport still had a 610×409 Canvas backing. The probe now waits for a settled matching Canvas, checks the first queued frame from the expected native origin, verifies the binding again after reading the target screenshot, and discards the sampled point if the layout changed. The theory team's Tiled comparison (20/20 when recapturing after motion, 0/20 when acting on the pre-motion image) motivates this rule; it is not a VM result here.

In the completed run, each of the 12 documents reported two downs, two capture gains, two ups and two capture losses. The second coordinate came from the proxy screenshot, DOM confirmed delivery and ink, and the next screenshot showed the separate teal ink color. Hover receipt gates press and down receipt gates held movement; on a missing down the diagnostic does not retry the press. No drop in press-only delivery remained in these trials at `clickCount:1`, so the conditional 1 vs 0 comparison was not run. The combined fix does not isolate which timing change prevented the historical miss.

A's draft was focused at the end of each trial; no draft blur or B key receipt was logged during scoring. Four of six IME trials had composition ends during B's sequence (five in total); each arrived within 1.5 ms of A's own synthetic `a` key report. That timing alone does not establish the cause or prove uninterrupted marked-text survival. See the matched A-only replay below.

**Boundary of this run:** confirmed evacuation → rebind → target chosen from newly observed proxy pixels → second-stroke delivery, capture release and reflected ink. Stop and resume were measured in the follow-up below, not during these concurrent A workloads. Restoration of the original native identity after transplant and production receiver reuse remain untested.

Evidence: `.work/parking-d6-rebound/` (`parking-complete`, six paired repetitions). Reproduce with `python3 generic/parking_probe.py <out> --manual --adaptive --human both --browser "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"` and follow the printed manual extension, approval, automation-bar and input-source checkpoints.

### Evacuation through resumed click in one trial (VM)

Normal-launch Chrome, one manual approval, one browser WebSocket and native proxy video. A was idle for this matrix. In each of 24 trials, the probe parked B, re-identified the native window, document and CDP input binding, and completed two Canvas strokes. The second stroke came from the newly visible purple target chosen only from proxy pixels. After its ink appeared in the proxy, the fixture produced a separate stop target. Resume used a new decision from a screenshot showing a newly positioned target in the same document. DOM events scored receipt, capture and effects; DOM did not supply either target coordinate.

| Stop point | Observed result in both evacuation paths (six trials per point) | Next click: direct / transplant |
|---|---|---|
| Decision, before any input for the stop target | Zero pointer events, clicks or drops | 3/3 · 3/3 |
| Held move dispatched, before its CDP ACK | Move still reached Canvas; its ink report arrived after stop in all six trials. Cleanup released the button and lost pointer capture. One Canvas click event in every trial, but no target click effect at the release coordinate. | 3/3 · 3/3 |
| Ordinary held press with observed down | Release terminated capture and committed one visible target click in every trial. | 3/3 · 3/3 |
| Captured HTML5 DnD | `dragCancel` → release → interception off; `dragend` and `pointerup`, no drop or click. Does not undo `dragstart` effects. | 3/3 · 3/3 |

The old ticket was rejected both while stopped and after resume in 24/24. Acknowledgement of the already dispatched held move followed stop by 1.09–1.51 ms (host timestamp at stop to host timestamp at CDP reply, not Chrome processing time). Each next click produced exactly one scored target effect and teal ink in the proxy. This is the diagnostic admission gate and explicit cleanup on a disposable fixture, not a product stop guarantee or permission to resume unresolved ordinary mouse input. Preview, original-window restore, and the product receiver were not exercised in this chain.

Evidence: `.work/parking-chain-001/` (`parking-complete`, 12 paired repetitions; `chain-stop`, `chain-cleanup`, `chain-result`, timed CDP dispatch and fixture reports). Reproduce with `python3 generic/parking_probe.py <out> --manual --adaptive --chain --browser "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"`.

### Matched A-only IME replay (VM)

Replayed every observed HID key down and up from `.work/parking-d6-rebound/`, including the preceding ABC typing, all inter-burst gaps, and the timed switch to Japanese Romaji/Hiragana. A was the only Chrome window in the disposable profile; no agent, proxy, extension or debugger was attached. The draft entered the IME phase with the same 52-character prefix. All 106 key downs were received in order, no blur was logged during replay, and the maximum key-down post error against the recorded schedule was 15.13 ms (not DOM-receipt latency).

| Original B operation window, applied at the same replay offsets | A with B active | A alone |
|---|---:|---:|
| direct-4 | 0 | 0 |
| transplant-4 | 0 | 0 |
| direct-5 | 1 | 1 |
| transplant-5 | 1 | 0 |
| direct-6 | 1 | 3 |
| transplant-6 | 2 | 1 |
| Total | 5 | 5 |

Counts are `compositionend` reports received between the first B dispatch and the last B acknowledgement in the original trial (817–848 ms per window); both runs also had five ends over the entire trace. A can therefore end composition under this script without B. The matching totals do not imply identical per-trial behavior or rule out interference with other input, apps or timing. This is one replay of one accumulated sequence, not six independently initialized A-only trials.

Evidence: `.work/parking-ime-alone-002/` and `.work/parking-ime-alone-002.log`. Rebuild `.work/video-probe` from `generic/VideoProbe.m` with the same compiler command as in `generic/realmac.sh`, then run `python3 generic/ime_replay.py <out> .work/parking-d6-rebound --browser "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"`. Follow the printed ABC checkpoint and IME switch cue.

### Intercepted HTML5 drag versus ordinary mouse gestures (VM)

[Agent Screen's `drag.rs`](https://github.com/Fanzzzd/agent-screen/blob/54f8879/apps/macos/src/mac/devtools/drag.rs) uses `Input.dispatchDragEvent(type: "dragCancel")` with intercepted drag data, **not** `Input.cancelDragging`. It then releases the button and turns off interception, attempting each step once even if the preceding one failed; [its tests](https://github.com/Fanzzzd/agent-screen/blob/54f8879/apps/macos/src/mac/devtools/tests.rs) check the command order on a fake wire, not browser effects. Turning off CDP drag interception is separate from DOM pointer capture loss.

The disposable fixture used one launch-time loopback WebSocket to Chrome for Testing. At stop, the probe had independently observed down and either confirmed intercepted drag data, confirmed Canvas ink, or sent no held move (ordinary click). No production receiver behavior was changed.

| State at stop | Commands after stop | Page receipt and committed effects (3 trials each) | Next click |
|---|---|---|---:|
| Intercepted HTML5 DnD | `dragCancel` → release → interception off | `dragend`, `pointerup`; zero drops or clicks; drag-start effect was already recorded | 3/3 |
| Intercepted HTML5 DnD | `Input.cancelDragging` → release → interception off | All commands acknowledged, but no terminal DOM event, drop or click observed | 0/3 |
| Intercepted HTML5 DnD, commit control | `drop` → release → interception off | One drop effect, then `dragend` and `pointerup` | 3/3 |
| Canvas captured stroke | Release → interception off | `pointerup`, capture loss and a click effect; existing ink remained | 3/3 |
| Ordinary click held down | Release → interception off | `pointerup` and a click effect | 3/3 |

This supports a cleanup route for an **observed intercepted** drag, not a generic mouse cancel or rollback. The evidence is host receipt of fixture reports; an external proxy image might show ink or a successful drop but would not prove button/interception state, event receipt, or absence of invisible effects. Evidence: `.work/delivery-drag-final.log`. Reproduce with `node generic/delivery_probe.mjs <out> <Chrome-for-Testing-executable> drag`.

### Hover receipt before pressing (VM)

[Munim's `hoverSeen`](https://github.com/munimtechnologies/munim-computer-use/blob/a41b6d2/chrome-extension/background.js) waits for a trusted hover on the intended element (event-driven, with a 400 ms timer). On a miss it sends a 1 CSS px move and returns to the coordinate; without positive hover it refuses to press. The source describes a Chrome 159 Linux background cross-site frame miss; its separate post-press fallback uses the presence or absence of page observations. We did not copy that fallback. This nudge is input motion, unrelated to the 1-device-px window placement experiment.

Same launch-endpoint VM setup as the drag test, with a top-level Canvas and a disposable out-of-process iframe (`127.0.0.1` parent, `localhost` child; separate CDP iframe target observed). Neither was a background tab. “Effect” below is one fixture click changing the target's state; all sent input acknowledged, including the unsuccessful iframe presses.

| Input sequence (3 trials per surface) | Top-level Canvas | Cross-site iframe |
|---|---|---|
| Direct press and release | 3/3 intended downs and effects | 0/3 child downs, 0/3 effects |
| Pre-move, then press on send acknowledgment | 3/3 intended downs and effects | 0/3 child downs, 0/3 effects |
| Pre-move and wait up to 800 ms; require hover | 3/3 intended downs and effects | No intended hover; no press in 3/3 |
| Pre-move; after 400 ms miss only, nudge 1 px and return; require hover | 3/3 intended downs and effects without nudge | 3/3 needed the nudge; then intended hover, one down and one effect each |
| Off-target overlay, same conditional nudge | Overlay hover observed; no press/effect in 3/3 | Overlay hover observed; no press/effect in 3/3 |
| Withhold outcome from decision, same conditional nudge | No replay; scorer saw one effect per trial | No replay; scorer saw one effect per trial |

No double execution was observed. Withholding the outcome exercised the no-replay rule, not an actual connection failure; a second press was deliberately not sent. The wait-only control argues against elapsed time alone explaining the nudge result in this fixture, not against later delivery in other settings. DOM observations were fixture controls, not a proposed production prerequisite. Video can prove a distinctive hover or click effect is visible in fresh pixels, but not that no unseen receipt or side effect occurred. Evidence: `.work/delivery-hover-verified.log`. Repro: same probe with `hover` instead of `drag`.

### Capture during a held cross-site Canvas stroke (VM)

Normal-launch Chrome 159.0.8154.59 on macOS 26.6.2, with one manual browser WebSocket approval and A idle. B was wholly on a 1280×720, 1× virtual display, with preview closed. The disposable page used a top-level Canvas control and a separate cross-site iframe target (`127.0.0.1` → `localhost`). The same top-page CDP mouse sequence ran against both. A gesture began only after observed hover and down; every move was sent once. Each capture mode tested 24 held gestures of six measured moves, with mode order and the three nominal delays rotated. All screenshot arms ran alongside the existing native proxy stream; the no-capture arm had no proxy stream during its gestures. The video component was the existing relay; the diagnostic issued CDP input directly rather than exercising the proxy input receiver.

| Capture mode | Child receipt and ink, nominal +0 ms | +4 ms | +9 ms | Next uncaptured held move / next click |
|---|---:|---:|---:|---:|
| None | 48/48 | 48/48 | 48/48 | 24/24 each |
| Existing full-window native `SCStream` only | 48/48 | 48/48 | 48/48 | 24/24 each |
| Native full-window `SCScreenshotManager`, then crop | 48/48 | 48/48 | 48/48 | 24/24 each |
| Native `SCScreenshotManager.captureImageInRect` | 48/48 | 48/48 | 48/48 | 24/24 each |
| CDP full screenshot, then crop | 48/48 | 48/48 | 48/48 | 24/24 each |
| CDP top-page screenshot with a 102×77 CSS px clip | 0/48 | 0/48 | 6/48 | 24/24 each |

Each delay cell is the number received and inked out of the number sent. **All 1,728 measured moves were acknowledged**, including the 138 clip-arm moves missing from the child. Exactly those 138 moves surfaced as coordinate-matched pointer moves in the parent; the parent saw none of the other measured child moves. The top-level Canvas received and drew all 864 moves, including all 144 clip-arm moves. Across the 288 gestures, pointer capture acquisition and release, the next uncaptured ink move and the following click were all observed. Ink means the fixture ran its Canvas draw call; it does not certify when a proxy pixel changed.

The direct CDP clip result matches the theory team's loss at +0 and +4 ms, but not complete loss at +9 ms. Measured CDP clip reply → send was 0.001–0.002 ms, 3.46–6.91 ms and 9.63–13.85 ms. Receipts and misses overlapped in the last interval; this does not establish a safe delay. Full CDP reply → local crop → immediate send cost 1.05–1.76 ms, still earlier than the shortest +4 ms clip send. Native one-shots verified the intended Canvas region by pixel color and dimensions; the direct native path is a **display-coordinate** rectangle, not a window-local ScreenCaptureKit source crop. Nominal offsets for asynchronous `SCStream` are relative to sampling the latest queued frame, not forcing a new capture; actual frame-log → send ranged from 1.01–65.10 ms. That row tests the normal streaming condition, not an exact screenshot-relative timing threshold.

The child-versus-parent receipt and full/native controls localize the observed failure to delivery into the child after top-page CDP clipping, not a general input drop or an interruption of the held gesture. The exact Chrome compositor or hit-test mechanism was not traced. The existing native-video route uses a full-window independent `SCStream` (no CDP capture) and did not exhibit this loss. Do not introduce CDP clip capture into that route on the basis of these results, use a fixed wait as a fix, or replay uncertain input.

Evidence: `.work/capture-input-003.log` and `.work/capture-input-003/*-proxy.jsonl`. Build the relay with `make -C generic` and build `.work/video-probe` using the compiler command in `generic/realmac.sh`. From this directory run `node generic/capture_input_probe.mjs .work/<new-run> "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"`; save stdout to a separate log. Enable remote debugging at `chrome://inspect/#remote-debugging` in the disposable A window and approve once. At `dismiss-bar`, return to A, dismiss its automation bar, leave A idle, and touch the run directory's `operator-ready` file.

### Phase 3: Connection ownership and stand-in chain

**Launch-time debugging, not normal-launch manual approval.** Chrome for Testing 159 was launched with a fresh disposable profile and the unpacked `ff6790f` extension. Before connecting, the runner matched A/B's WindowServer identities, the extension path/ID in the profile, the browser command line and the local listener PID. After connecting it matched the worker and B page/extension tab before dispatch. Earlier manual-approval evidence remains separate. No real cursor or system input-source settings were used.

**Same B, two debugger owners.** In `.work/phase3-live-002/`, PID 2814, profile `.work/phase3-live-002/profile`, initial A/B WindowServer IDs 106/95 and extension `jikhmopeakgdejeeaaanojppaicmfffd` were attested. External flattened page CDP and ChromeEngine's extension debugger both read the same B document. Holding the extension attachment and invoking placement directly failed before moving B (the extension could not attach twice), while both owners could still read. Releasing that existing extension attachment was the control: the actual `transplantTabs` function attached its temporary extension debugger, and both it and the original external page session could read during the move checkpoint. After each move, the extension attachment was gone and the original page session still worked; the tab, target, frame, loader and document stayed the same. The native window changed 95 → 115 → 118 and the Chrome window ID also changed each time. The CSS viewport changed even though the restored native outer bounds matched the original. This isolates placement ownership, not the options-panel or product relay workflow. The worker's actual `release` behavior is described below.

| Evidence | What it establishes | Does not establish |
|---|---|---|
| [① `ff6790f` HANDOFF](https://github.com/my-name-is-yu/Parachute/blob/ff6790f/research/ai-workspace/HANDOFF.md), approved K/D and installed preview d/e | K held an approved browser-only socket; D was disconnected. The debugger-free K/D adapter completed two round trips per arm without claiming a page session. In installed d/e, ChromeEngine owned the tab debugger operations while an approved browser socket stayed connected. Both retained live documents/drafts, showed/hid the preview, restored B and observed A's next input. | A retained external CDP page-input owner on the same B tab during installed ChromeEngine placement, or a held route change and stop/resume in d/e. |
| ② prior parking ownership and stop controls above | Both attachment orders on the same page and detach independence were observed with the launch-endpoint diagnostic; approved adaptive parking and stop/resume were observed separately. | The installed dual-owner route or the full Phase 3 chain. |
| ② `db5bf85`, capture comparison above | Native full-window stream and child pointer delivery coexisted; CDP clip changed delivery to the parent in the cross-site fixture. | Capture generation safety on an actual rebind, or pixel updates after a held route change. |

The installed `ff6790f` worker awaits its old parked relay's `release` before calling `transplantTabs`. Placement takes its **own extension debugger attachment** to measure and repair scroll and detaches the successful attachments in `finally`. The diagnostic browser client's flattened page session is a different handle; a browser socket being connected is not evidence of a page attachment, and coexisting attachments are not permission to issue competing input. The installed worker's release clears its pressed bookkeeping and detaches; it does not send mouse-up there. Do not infer a terminal event or harmless cancel from that transition.

**Offline controls:** From this directory, fetch the reference commit with `git fetch origin` if needed, then run `node --test generic/phase3_offline.test.mjs`. The test runs the exact `ff6790f` transplant function with fake Chrome calls: one pre-move duplicate extension-attach rejection leaves the source untouched, versus a successful move when the extension attachment is free. This tests the failure boundary, not whether a live external WebSocket causes it. The other cases use proposed offline image admission and the existing diagnostic `StrokeGate` to inject a late old-binding frame of valid dimensions, a pre-bind sample, a preview-stream sample, stale decisions and an outstanding move with failed cleanup. These checks are not live ScreenCaptureKit, browser effects, preview, or interception. The existing native callback already rejects a non-current stream on its own video instance; this is distinct from guarding a late sample or decision across proxy replacement.

Historical trace cross-check: `.work/parking-press-control/probe.jsonl` contains six paired attachment checkpoints and three extension readbacks after WebSocket detach. `.work/parking-chain-001/probe.jsonl` contains 24 stop-chain results, not 24 Phase 3 results. These checks used event kinds only and did not contact the recorded endpoints.

**First divergence in early chain controls.** In `.work/phase3-live-003/` the first held move was ACKed but no qualifying ink event was observed when the probe used `button:"none"` for a held move. The existing probe's left-button parameter was used in the next run; this is a diagnostic contrast, not a Chrome-internal causal isolation. In `.work/phase3-live-004/` the third trial stopped before sending a press: its sampled target prompted an ACKed hover at the previous trial's resume coordinates, and the live DOM recorded it off-target. The proxy was bound to the new native window; the sample was from the right window but showed the previous task. Requiring a target-free sample before each new target addressed that condition. No press or release of unknown outcome was retried.

The old marker still recurred once after a target-free sample (`.work/phase3-live-007/`, first drag trial); the sampled center exactly matched the prior trial's final marker. The final control used alternating x bands with randomized centers to distinguish consecutive tasks from proxy pixels. The preview-size control (`006`) also showed why the full-size localization threshold is not valid for the panel: color sampling found purple in the panel crop even though the localization detector rejected it.

**Single-trial stand-in results.** In `.work/phase3-live-008/`, identity was PID 4125, profile `.work/phase3-live-008/profile`, initial A/B WindowServer IDs 650/636 and extension `obabpgddbfhaoijaccnojkagcjmlgogj`. The run exited and this PID was gone. A stayed on the main display; B was parked at `[-1222,88,610,500]` on the virtual display. Each trial below was one round trip, not a combination of successes from different runs.

| Trials | Evacuate, rebind, pixel-selected click/text/drag, preview | Held path turn, stop, fresh resume click, restore and A's next operation |
|---|---|---|
| `cdp-ime-0..2` | 3/3 | 3/3 |
| `cdp-drag-0..2` | 3/3 | 3/3 |

- Each trial matched the same B document/tab/page session after replacement, detected a new randomized target in the native proxy, delivered the click and draft, opened the non-key preview with marker pixels from this trial, and closed it. The witnessed held B drag has two ink receipts and visible proxy ink. The scripted additional instruction turned the path without releasing or changing transport/owner.
- All six rejected stale source tokens, and old drag tickets both while stopped and after resume. Before fresh resume, stop released the ordinary press; all six produced `pointerup`, lost capture, and an **off-target Canvas click** rather than silently canceling. Each next click hit a new marker and the draft survived restore. The test waited for both moves' receipts before stopping; it does not measure a move or native video callback still in flight on stop. Offline controls cover injected old, late and wrong-source samples, not observed cross-process callback races.
- A received four scripted composition updates or four held-drag moves during the trial, then composition replacement/commit or drag release after restore. No unexpected A pointer/input events were seen; the drag's A editor blur was already present before parking. A bounds, onscreen status and front PID matched at sampled stages. A/B native relative order **changed on one restore**; focus independence and absolute z-order preservation are not established.
- B's parked bounds did not touch the main display in the sampled geometry. The preview intentionally showed B pixels; pre-/post-move physical-display pixels and transient exposure were not sampled. The harness does not use the system Japanese IME or physical drag, verify AX identity separately, or exercise the installed relay/UI or stock Skydive. No visual inspection was performed; image checks use the recorded PNG pixel detector.

### Phase 3 follow-up: in-flight input, restore order, and physical pixels

**Nine end-to-end stand-in trials before adding the three-part exposure gate.** Evidence: `.work/phase3-follow-002/` (launch-time Chrome for Testing, PID 4941, initial A/B WindowServer IDs 775/761, attested endpoint-free identity in `identity.json`). Each row completed its own park → first proxy task → preview → stop → fresh resume click → restore → A next input; no rows were assembled across attempts. CDP sends and ACKs, DOM receipts/effects, and native samples are in separate records.

| Trial | DOM listener minus host stop request (ms, uncalibrated) | Cleanup click | Main-display marker-positive / complete frames: park transition · parked interval · restore transition · restored interval |
|---|---:|---|---|
| press-inflight-0 | +1.2 | on target | 0/6 · 2/19 · 0/15 · 0/5 |
| press-inflight-1 | +0.5 | on target | 0/6 · 2/18 · 0/15 · 0/4 |
| press-inflight-2 | +0.6 | on target | 0/6 · 2/21 · 0/13 · 0/4 |
| move-inflight-0 | +1.1 | off target | 0/6 · 2/21 · 0/17 · 0/7 |
| move-inflight-1 | +0.5 | off target | 0/6 · 2/20 · 0/15 · 0/5 |
| move-inflight-2 | +1.1 | off target | 0/6 · 2/19 · 0/14 · 0/5 |
| receipt-control-0 | −1.7 | off target | 0/6 · 2/18 · 0/15 · 0/4 |
| receipt-control-1 | −1.6 | off target | 0/6 · 2/18 · 0/14 · 0/5 |
| receipt-control-2 | −2.0 | off target | 0/6 · 2/19 · 0/15 · 0/5 |

The host requested stop after sending but before receiving the CDP response in all six in-flight arms; the receipt controls awaited the matching DOM move before stop. All six in-flight edges were received, with a target press or held-move ink respectively, and all nine stale tickets were rejected. The two clocks in this completed run were not calibrated, so the millisecond differences are descriptive and **not** proof that the DOM receipt itself happened after stop. The current probe brackets the clock offset; the stricter follow-up did not reach input. Cleanup ended capture in all nine and did not cancel the already sent input. All nine fresh resume clicks landed and B's draft survived. A used scripted composition then an explicit replacement/commit; per [③'s schema](https://github.com/my-name-is-yu/Parachute/blob/a343c93/research/human-input/OBSERVATION-SCHEMA.md), no claim about A's release-only, idle, or subsequent-move effects is supported.

**Old source vs. new source.** Per trial the old native proxy was left running through restore. It emitted 9–11 callback records after restore started, but none after the new WindowServer ID was verified. Replaying each trial's real retained old callback **record** after the rebind rejected 9/9 (also rejected if presented with the current token); its corresponding new native callback was accepted 9/9. This is not an observed spontaneous post-rebind callback or reinjection of a raw native frame. It tests diagnostic admission, not the renderer or an installed end-to-end generation guard.

**Restore order: the blank placeholder determined the result.** For `move-inflight-1`, A preceded B before park; on restore, `chrome.windows.create({focused:false,…})` installed an **empty** physical placeholder above A, before any tab move or activation. A remained Chrome's focused window. The new B inherited that native rank through tab move, placeholder removal, active-tab check and scroll repair. The disconfirming control is `move-inflight-0`: its parked B likewise preceded A at the before-create checkpoint, but the blank was inserted **below** A and B restored below A. Across all nine stopped-at-stage traces, the placeholder's side of A at creation matched the final replacement's side. This identifies where the observed wrong slot was chosen, not why Chrome/WindowServer chose it. Candidate safe restore: compare the blank's native slot to the pre-park order before moving any tab; if it is wrong, leave B parked and remove only the verified unused blank. A way to force the right slot non-disruptively is unverified; `focused:false` is insufficient.

**Pixel and start-gate limits.** The two positive parked-interval samples in each of the nine trials matched the intentional preview window; no B marker was detected in the sampled park or restore transitions. The actual outgoing tail may still be obscured or unsampled, and marker scoring does not cover blank browser chrome. The later strict-gate runs (`003`, `004`) both re-identified the replacement but stopped before B input: the old native ID remained listed. In `004`, old ID 1026 was still present about 3.4 s after rebind, with no onscreen flag, while new ID 1033 matched B; 25 complete post-rebind samples were marker-negative. Offscreen is not disappearance. The three-part start gate (following ①'s reported ~120–135 ms historical examples) was therefore **undetermined**, no fixed delay was substituted, and neither run qualifies as an additional end-to-end trial.
