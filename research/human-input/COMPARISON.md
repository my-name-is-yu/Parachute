# Phase 14 — simultaneous input with the real cursor and with an owned proxy

**Verdict:** Keep the Skydive-compatible ingress as a compatibility path, not as an isolation guarantee. No-warp proxy delivery lets the human keep native Chrome input while the proxy tracks its own drag. Relay and restoration in S did not prevent Chrome from observing extra tracking events. A successful next click or restored pointer position does not erase those events.

## What is being compared

| Arm | Human on the primary display | AI on the virtual display (V) |
|---|---|---|
| H | Synthetic HID sent through the native route | None |
| P-solo / S-solo | Idle after positioning the real cursor | Same AI trajectory as its corresponding overlap arm |
| P | Same native route as H | Deliver coordinates directly to the owned proxy; no AI HID events or cursor warps |
| S | Same native route as H | Separate emitter explicitly warps to V and posts tagged HID movement/down/drag/up; drop only that PID/tag's events at the HID tap, observe and restore the cursor, then deliver to the same proxy |

Runs alternate modes within each of three rounds. Human and AI posts are interleaved while gestures are in flight, with ~85 ms observation slots; there is no gesture-boundary handoff. The same independent follow-up mouse move/down/up runs on each participating side. S emulates the stock input shape; it is **not** the production Skydive binary. The proxy owns the receiving view and explicitly retains the local drag across its boundary; that is not WindowServer capture for an arbitrary AI target.

The targets are unmodified stock Chrome **154.0.8037.93** (disposable local page/profile) and TextEdit (disposable text file), on macOS **26.6.2 (25G83), arm64**. SIP reported enabled; no change to AMFI or boot configuration was made (`nvram boot-args` was empty). No injection, kernel extension, stock Skydive changes, or interaction with security prompts. Use an isolated, unlocked VM with no physical input during runs, and ensure TextEdit is closed before the inter-app cells. The harness quits only the disposable TextEdit it launches.

## Reading the traces

- Chrome: trusted DOM mouse events matched by type, send window and ≤1 pt client error; compare ordered coordinates, targets, buttons, capture, focus and extra tracking against H. The human follow-up is a click on the fixture's independent button. The receiver records DOM `buttons`, not Chrome's in-process AppKit or Quartz global getters.
- Proxy: compare ordered local coordinates, move/down/drag/up, logical hold and out-of-panel delivery to the route's AI-only control. The local mouse-up must increment the view's completion count, including on the separate follow-up. Quartz/AppKit shared button queries are sampled in the probe; the proxy's own held state is not a global button.
- Timing: Chrome timestamps are send-to-local-HTTP-receipt, not rendering latency. Proxy timings end at local callback completion; S includes emitter IPC, warp/HID receipt and relay, P does not. Compare only these instrumented paths. Cursor readings are samples, not video or a guarantee about intermediate frames.
- TextEdit: AX is used to position and verify the disposable destination and check its resulting value. Chrome supplies the source drag trace. There is no TextEdit destination callback or pressed/capture trace; a successfully inserted payload alone is not a continuous-equivalence result.

**Classification:** *Native-equivalent continuous* is scoped to the measured path and available receiver telemetry, not product equivalence. *Degraded* means the gesture or next operation completed but the path exposed interference. *Fails* means the required gesture/next operation failed. Missing telemetry is marked separately rather than inferred from a final value.

## Results: three rounds per listed cell

The counts below are medians per trial; ranges are shown where they varied. Extra mouse events and mouse-outs are separate DOM event types. In all three Chrome-only scenarios every arm delivered all **14/14** posted human waypoints (11 gesture, 3 follow-up). The ordered, matched Chrome event tuples were identical to the paired H trials. The difference was in the **additional** events.

| Human gesture | H extra mouse events / mouse-outs | P extra / outs | S extra / outs | S sampled displacement, max within trial | P / S verdict |
|---|---:|---:|---:|---:|---|
| Chrome text selection + AI drag | 0 / 1 | 0 / 1 | 5 (4–5) / 6 (5–6) | 1,377 pt | Continuous / degraded |
| Chrome broad text hover + AI drag | 0 / 1 | 0 / 1 | 14 / 15 | 1,377 pt | Continuous / degraded |
| Chrome explicit capture beyond window + AI drag beyond proxy | 1 / 2 | 1 / 2 | 5 (4–5) / 6 (5–6) | 1,749 pt | Continuous / degraded |
| Human Chrome → TextEdit + AI proxy drag | 0 / 2 | 0 / 2 | 3 (2–3) / 5 (4–5) | 1,207 pt | Drop succeeded, continuity unestablished / degraded |

- **Selection and buttons.** Chrome selected the same range (anchor **4** → focus **14**, not the phase-13 exact-string gate) at release in H/P/S. All **24/24** matched human drag motion events per arm had DOM `buttons=1`. The three shared getters agreed at every sampled step in the probe; they showed the human hold in both overlap arms, not a second AI hold. AI-only P and S were globally released at every sample even when the proxy was logically held. During human hover, the proxy stayed logically held with all shared getters released for **27/27** gesture-hold samples per overlap arm. The one held shared sample per trial in the later follow-up came from the human's new click while the proxy was down.
- **Hover and focus.** All **11/11** waypoints per run still hit the text. P had the same tracking sequence as H, including the normal exit on the way to the follow-up. S had **14 additional mouse-outs per run**, despite having every expected mouse move and the same trusted follow-up click. No DOM blur was recorded during these overlap scenarios.
- **Capture.** Each Chrome capture trial recorded capture acquisition, then **10/10** matched captured callbacks through mouse-up, then capture loss; release stayed on the captured element **35 pt outside the Chrome window**. The proxy received **2 drags and 1 up** outside its own bounds per trial in its solo and overlap capture runs. S preserved the planned capture points but emitted additional transitions and displaced the real pointer during the hold.
- **Solo and next actions.** AI-only P and S ran separately for drag and out-of-proxy capture. The proxy's ordered local delivery and hold state matched its corresponding solo in all six paired runs per arm; shared button readback naturally changed when the human held. The hover and inter-app cells reuse the non-capture proxy trajectory and its solo controls. Each overlap arm delivered **14/14** proxy callbacks and both follow-up clicks in **12/12** trials; H and the AI-only cells completed their respective follow-ups in **12/12**. In AI-only drag/capture the parked Chrome window still received **15 mouse-outs** per S trial and **0** per P trial. P's sampled displacement was **0 pt**; S also read **0 pt after restore** in every overlap trial, which did not prevent the earlier excursions above.
- **Inter-app drop.** Exact payload in TextEdit and source `dragend: copy` in **3/3 each** (H/P/S). Eight of the posted source-side mouse phases per trial had no normal DOM mouse match in **all three** routes, as the OS drag used drag events and the release targeted TextEdit. The median counts of Chrome source drag observations (including start/end) were **24 (24–24), 23 (22–24), 23 (23–25)** for H/P/S. The ordinary matched mouse tuples and tracking trace in P exactly matched the paired H in **1/3**; the event counts and drop/next results alone do not establish DnD continuity. S had additional tracking in **3/3**. TextEdit did not provide an in-process trajectory.

### Latency

Median of the three per-run medians, ms (min–max). These timings describe these routes only, not an end-to-end speedup or production latency budget.

| Gesture | Chrome H | Chrome P | Chrome S | Proxy P | Proxy S |
|---|---:|---:|---:|---:|---:|
| Selection | 2.53 (2.44–3.31) | 4.11 (2.31–8.58) | 2.69 (2.59–3.40) | 0.03 (0.02–0.03) | 2.56 (2.56–2.91) |
| Hover | 4.47 (2.89–4.94) | 3.09 (2.39–4.55) | 2.57 (2.34–2.71) | 0.04 (0.02–0.04) | 2.47 (2.44–2.48) |
| Capture | 2.91 (2.52–3.19) | 3.58 (2.55–4.36) | 4.24 (2.33–5.28) | 0.03 (0.02–0.03) | 2.53 (2.52–2.86) |
| Inter-app drop | 3.70 (3.38–4.05) | 6.62 (3.34–10.17) | 3.66 (3.36–5.98) | 0.02 (0.02–0.02) | 2.60 (2.51–2.78) |

## Reproduce

From `research/human-input`, use a fresh output path. This command runs Chrome and Chrome → TextEdit, not Finder. The JSONL includes raw observations and a `comparison` member in each trial's summary. Runner success checks execution and restoration, not whether an arm was continuous.

```sh
mkdir -p .work/phase14-repro
python3 -B run.py --runs 3 --modes \
  compare-drag-human compare-drag-only-ai-proxy compare-drag-only-ai-stream \
  compare-drag-proxy compare-drag-stream \
  compare-hover-human compare-hover-proxy compare-hover-stream \
  compare-capture-human compare-capture-only-ai-proxy compare-capture-only-ai-stream \
  compare-capture-proxy compare-capture-stream \
  compare-drop-human compare-drop-proxy compare-drop-stream \
  --output .work/phase14-repro/comparison.jsonl
```

## Not a simultaneous pass

- S cursor restoration is observed mitigation, not prevention. Judge it by pre-restore displacement and app events, not by the final cursor coordinates.
- Phase 12 boundary handover and turn-taking are separate fallbacks. They do not count as overlap.
- Phase 13 renderer CDP drops and final-value/AX alternatives are not OS drag-and-drop. P's owned proxy drag is not an AI-initiated drop into another stock app. See [RESULTS.md](RESULTS.md) for the distinct native, window-local and renderer routes.

## Phase 15 — tap-only restoration and native scrollbar

For S, the emitter stamps its event immediately before the explicit warp. The tap records event receipt, cursor position, and elapsed time through its restoration call. In the tap-only condition the poller still samples displacement but does not restore. This measures a lower-latency correction of **posted HID events**, not a tap on the warp itself. The separate bare-warp control distinguishes those cases.

Tap-only, three trials per condition:

| Human condition | Human solo `mouseout` | S tap-only `mouseout` | S result |
|---|---:|---:|---|
| Cursor parked over text, then next click | 1 | 14 | Degraded |
| Moving hover | 1 | 14 | Degraded |
| Text drag | 1 | 5 | Degraded |
| Explicit out-of-window capture | 2 | 5 | Degraded |
| Chromium scrollbar thumb drag | 1 | 4 | Degraded |

Emitter stamp → completion of tap restoration was **0.506 ms** median (0.334–16.617 ms, 210 events); even the trial containing the fastest correction generated extra tracking. This is not a display-frame measurement or a timing threshold for all configurations. Disassociating for each warp/relay and reassociating before the following human event succeeded on **210/210** cycles. It produced exactly the same `mouseout` counts as the table in all 15 S trials, with median **0.508 ms** to restoration (0.348–61.082 ms). No tested S condition crossing to V reached continuous equivalence.

The scrollbar is an actual Chromium scroll control (made visible by styling the scrollbar, not a JavaScript thumb). Its drag extends outside the right side of the Chrome window. H, P, and S delivered the same eight measured scroll offsets in each tap-only trial: **66 → 133 → 205 → 272 → 338 → 404 → 477 → 543 px**. Normal DOM mouse delivery matched **6/14** in each route because the thumb takes over tracking; use the scroll trajectory to distinguish this from eight lost input events. P also matched the solo tracking counts; S did not.

### Independent bare-warp geometry control

A separate process calls `CGWarpMouseCursorPosition` out and back with no HID post. Before each excursion a native move primes hover over the same Chrome text. The tap counts untagged moved events only in the observation window. The cursor is returned by the emitter itself, so this is independent of tap scheduling and is **not** an extra continuous S pass. The experiment varies the requested delay between warp calls (0, 250, 1,000 or 4,000 μs) and destination (same text, blank in the same window, outside that window on the primary display, or V).

Each timing cell is the median (min–max) in ms from the start of the outward warp call to the start of the restore call, three repeats. This is not cursor dwell as measured by a display.

| Warp target | 0 μs requested | 250 μs | 1,000 μs | 4,000 μs | Windows with Chrome `mouseout` across delays |
|---|---:|---:|---:|---:|---:|
| Same element | 2.788 (2.259–5.594) | 0.465 (0.446–0.599) | 1.373 (1.351–2.000) | 5.261 (5.138–5.738) | 0/12 |
| Same window, different point | 0.066 (0.062–0.080) | 0.442 (0.434–0.469) | 1.953 (1.633–2.011) | 5.843 (5.707–6.874) | 0/12 |
| Outside window, same display | 0.188 (0.177–0.228) | 0.529 (0.522–0.589) | 1.476 (1.460–1.481) | 5.219 (5.206–5.532) | 12/12 |
| Virtual display | 0.218 (0.178–0.374) | 0.581 (0.538–0.669) | 1.530 (1.305–1.763) | 5.295 (4.748–5.634) | 12/12 |

Crossing the window was sufficient; crossing a display was not necessary. The same-window control did not produce a mouseout even at longer measured intervals than the fastest outbound excursions, arguing against a delay-only explanation. **0/48** observation windows contained an untagged HID move. This gives no warp-induced move to use as a restoration trigger in this test. The posted-event tap ran on the normal run loop; neither a higher-priority callback nor next-frame visibility was independently measured.

### TextEdit mid-gesture AX and native scrollbar

The stock app ran with a disposable document and the process-only `-AppleShowScrollBars Always` setting. Read `AXSelectedTextRange` and, for the vertical scrollbar, its `AXValue` after each human step and again after the concurrent AI slot. H/P/S matched all paired samples in 3/3 trials for each gesture:

| Gesture | Observed in H/P/S | P / S sampled real cursor displacement | Verdict |
|---|---|---:|---|
| Text selection | Anchor 4, drag lengths **1 → 3 → 4 → 5 → 6 → 7 → 8 → 10 → 11**; follow-up caret at 19 | 0 / 968 pt | P matches sampled AX path; S degraded by cursor excursions |
| Vertical thumb, release outside the window | Normalized thumb values **0.039 → 0.079 → 0.118 → 0.158 → 0.194 → 0.234 → 0.273 → 0.313 → 0.352**; follow-up caret at 848 | 0 / 1,751 pt | P matches sampled AX path; S degraded by cursor excursions |

Both gestures kept the tested TextEdit window/foreground gate and showed nine held human-button samples per trial in all three routes; the proxy's follow-up completed in **3/3** for each overlap cell. Median AX query time (median of trial medians) was **0.140 / 0.143 / 0.142 ms** (H/P/S) for selection and **0.207 / 0.208 / 0.201 ms** for scrollbar. The AX caret readback, not the Chrome click field in the runner, verifies the human follow-up. AX samples describe the text/scroll response, not TextEdit's individual delivered events or capture callbacks.

### Finder and the AI-originated native fallback

Human-originated file drags use a uniquely named disposable Finder window with one synthetic file. Chrome records trusted destination drag events and verifies filename and byte content; stock TextEdit's plain-text destination reports path insertion via AX, not the file bytes. The Finder human follow-up is an independent click back in Chrome, not a second Finder drag. The AI-originated experiment puts the Finder source on V, tests native real-cursor ownership against the same human-only hover path and AI-only native drag, then contrasts a no-warp window-local SkyLight attempt. Native AI delivery that uses the system cursor is a separate fallback; it is not the HID-swallowed proxy gesture in S.

| Human drag | H / P / S drop success | Middle of the gesture (median per trial) | P / S verdict |
|---|---|---|---|
| Finder → Chrome | 3/3 each, exact trusted filename and content | Chrome `dragover`: **26 / 27 (26–28) / 27 (27–28)**; Chrome `mouseout`: **0 / 0 / 7**. S added four matched ordinary mouse moves while the OS drag was active and displaced the cursor by **1,500 pt**. | P drop with no sampled displacement, continuity unestablished / degraded |
| Finder → TextEdit | 3/3 each, AX contains synthetic file path, not file content | No destination callback trace. Chrome's background `mouseout`: **0 / 0 / 2**; S displaced the cursor by **1,485 pt**. | P drop with no sampled displacement, continuity unestablished / degraded |

Human gestures recorded nine held samples per trial in every arm; across both destinations the human follow-up succeeded **6/6** each in H/P/S and the proxy follow-up **6/6** each in P/S. Median proxy dispatch (median of trial medians) was **0.021 / 2.469 ms** (P/S) during Chrome drops and **0.020 / 2.531 ms** during TextEdit drops. These reuse the Phase 14 AI-only proxy-drag controls. Neither Finder's in-app drag stream nor TextEdit's destination stream is directly observed.

#### Real-cursor fallback and no-warp attempt (not simultaneous passes)

| AI Finder → Chrome route | AI exact drops | Human Chrome hover: matched of 11, median (range) | Chrome `mouseout`, median | Human next click |
|---|---:|---:|---:|---:|
| Human-only hover control | — | 11 (11–11) | 1 | 3/3 |
| AI-only native control | 3/3 | — | — | — |
| Native interleaved with human hover | 0/3 | 8 (8–8) | 9 | 0/3 |
| No-warp window-local interleaved with human hover | 0/3 | 4 (4–11) | 1 | 3/3 |

Native interleaving moved the cursor up to **1,178 pt** from the human waypoint and polluted the human hover's shared-button sample on **9/11** steps per trial. Chrome was not frontmost at any human sample. All three trials reached `dragenter` on the file target, but the next posted human hover moved the live drag back onto the text before the AI release. The human next-click focus gate did not pass. The no-warp attempt moved the real cursor by **0 pt** at its checkpoints and introduced no shared hold, but produced no `dragenter`; Chrome was also not frontmost for seven human steps in two of the three trials. This does not rule out all no-warp APIs. An independent second AI-originated operation was not tested; actual OS handover would be a separate mitigation, not a simultaneous pass.

### Phase 15 reproduction

Run sequentially: the cursor, foreground app and virtual display are shared. Close TextEdit first. Use a fresh output directory and keep physical input idle.

```sh
mkdir -p .work/phase15-repro
for policy in tap disassociate; do
  python3 -B run.py --runs 3 --stream-policy "$policy" --modes \
    compare-idle-human compare-idle-stream compare-hover-human compare-hover-stream \
    compare-drag-human compare-drag-stream compare-capture-human compare-capture-stream \
    compare-scrollbar-human compare-scrollbar-proxy compare-scrollbar-stream \
    --output ".work/phase15-repro/$policy.jsonl"
done
python3 -B run.py --runs 3 --stream-policy tap --modes \
  compare-textedit-drag-human compare-textedit-drag-proxy compare-textedit-drag-stream \
  compare-textedit-scrollbar-human compare-textedit-scrollbar-proxy compare-textedit-scrollbar-stream \
  compare-finder-chrome-human compare-finder-chrome-proxy compare-finder-chrome-stream \
  compare-finder-text-human compare-finder-text-proxy compare-finder-text-stream \
  compare-finder-ai-human compare-finder-ai-only-ai-native compare-finder-ai-native \
  compare-finder-ai-targeted compare-geometry-stream \
  --output .work/phase15-repro/desktop.jsonl
```

## Phase 16 — owned proxy file drag

Stock Chrome, TextEdit and Finder; same SIP-enabled VM. The owned non-activating panel on V vends a single disposable file URL. The native control starts the drag with a real cursor down on that view, then follows a cursor-routed trajectory. P queues a forged down in the owned app and keeps a separate worker running while AppKit enters its drag loop. The worker queues source-side drag/up with the initial mouse event number and, once the path reaches the destination window, also posts window-local drag/up stamped with the actual `NSDraggingSession` sequence. Human overlap is the same eleven native Chrome hover waypoints as the H control. The AI follow-up is an independent owned-proxy click after the drag session ends, not a second OS drop.

### Why the old route stalled

A fresh run of `sky-dnd-proxy` logged successful session creation and its first targeted dispatch, then hit `_queue.Empty`. A two-second `sample` of the owned source captured **1,444/1,444** main-thread samples in the nested AppKit/CoreDrag tracking path: `Pump → nextEventMatchingMask: → _tryCatchDragUntilMouseUp: → CoreDragStartDraggingAsync → SampleMouseAndKeyboard → NSCoreDragCGEventBlockingProc → nextEventMatchingMask:`. This pins the observed stall to the nested event loop, not the preceding AX query, pasteboard visibility check, or a blocked SkyLight post. The same-thread driver could not advance to send subsequent phases while waiting inside this loop. Moving the drive to a worker let the new runs continue; it did not make a window-local event bind to the OS drag.

### Three runs per cell

| Destination | Native AI-only result | Queued P AI-only | Queued P with concurrent hover | Human / AI next click in overlap |
|---|---:|---:|---:|---:|
| Chrome | 3/3 exact trusted filename and bytes | 0/3 | 0/3 (plus one setup-invalid attempt) | 3/3 / 3/3 |
| TextEdit | 3/3 exact synthetic path inserted | 0/3 | 0/3 | 3/3 / 3/3 |
| Finder | 3/3 exact file copy | 0/3 | 0/3 | 3/3 / 3/3 |

Chrome's native control recorded **1** trusted `dragenter` and median **9 (8–9)** `dragover` events on the file target. No Chrome queued attempt produced either event. TextEdit/Finder destination callbacks were not instrumented; readback was AX and file bytes, respectively. H matched **11/11** hover points, one `mouseout` and the next click in all three original trials and the make-up control. In **8/9** executed queued overlaps, all **11/11** matched Chrome tuples equaled H and sampled cursor error was **0 pt**. In the Chrome make-up, one point was missing (**10/11**) and one cursor sample was **6 pt** off the expected waypoint. All nine had one `mouseout`, Chrome frontmost, and both next clicks successful. This is not simultaneous OS DnD. The one setup-invalid Chrome attempt never logged source session creation or issued hover events, so it is not evidence about the live drag path.

### Private API inventory

On this build, the names `CGSDragAndDrop`, `SLSDragAndDrop`, `SLSStartDrag`, `SLSStartDragging`, and `CGSStartDrag` did not resolve. SkyLight's exported `SLSDragWindowRelativeToMouse` is a window-movement entry point, not evidence of a file drag channel. The stack reaches the exported HIServices `CoreDragStartDraggingAsync`; the same library exposes a per-drag mouse-location setter. The test resolves it only on the inspected arm64 build, operates on the active drag owned by this process, and does not attach to another process or send guessed DragServer messages.

The early-target CoreDrag variant explicitly set and read back the pinned point while the session was active: **22/22** writes in AI-only runs and **12/12** with concurrent hover matched the requested point, including **28** writes on the Chrome drop well across the two cells. The unpinned point stayed at the source. No Chrome trial saw a file-target `dragenter`, `dragover` or drop (**0/3** solo and **0/3** overlap). In the three overlap trials all **11/11** human event tuples matched H, both next operations succeeded, and the sampled cursor displacement remained **0 pt**. A mutable process-local point is not a DragServer hand-off. No direct DragServer message path was tested.

### Workarounds, not OS DnD passes

- A verified AX value write inserted the path in the disposable TextEdit document **3/3**; a direct file copy into the disposable Finder destination produced exact bytes **3/3**. Chrome matched **11, 11, and 10 of 11** hover waypoints with the AX write and **11/11** in every file-copy trial. Both follow-ups completed in every trial. These are document and filesystem operations, not drag delivery. No AppleScript UI scripting was used.
- `NSFilePromiseProvider` is delayed payload delivery, not an independent pointer. Finder requested and received exact bytes **3/3** with a native AI-only drag. In the no-warp cells it requested fulfillment **0/3** solo and **0/3** with concurrent hover. In the overlap trials, Chrome still matched **11/11** human moves with one `mouseout` per trial, and both follow-ups succeeded **3/3**.
- Phase 13 CDP writes an exact trusted drop into a cooperating disposable Chrome page (**3/3** for its text payload); that is a renderer-only route. It is not a route into an arbitrary desktop app.

### Phase 16 reproduction

Run the groups sequentially without physical input or stock Skydive running. Close TextEdit first. Use a fresh output directory and clear Finder surfaces of unrelated files.

```sh
mkdir -p .work/phase16-repro
python3 -B run.py --runs 3 --modes compare-proxy-file-chrome-human \
  compare-proxy-file-chrome-native compare-proxy-file-chrome-solo compare-proxy-file-chrome-overlap \
  compare-proxy-file-text-native compare-proxy-file-text-solo compare-proxy-file-text-overlap \
  compare-proxy-file-finder-native compare-proxy-file-finder-solo compare-proxy-file-finder-overlap \
  --output .work/phase16-repro/matrix.jsonl
python3 -B run.py --runs 3 --modes compare-proxy-file-chrome-core-solo compare-proxy-file-chrome-core-overlap \
  compare-proxy-file-text-semantic-overlap compare-proxy-file-finder-semantic-overlap \
  --output .work/phase16-repro/core-semantic.jsonl
python3 -B run.py --runs 3 --modes compare-proxy-file-finder-promise-native \
  compare-proxy-file-finder-promise-solo compare-proxy-file-finder-promise-overlap \
  --output .work/phase16-repro/promise.jsonl
```

For the legacy hang only, run `python3 -B run.py --runs 1 --modes sky-dnd-proxy --output .work/phase16-repro/legacy.jsonl`. From another terminal run `sample <owned-probe-pid> 2 1 -file .work/phase16-repro/legacy.sample` after `proxy-drag-dispatch` appears, before the 16-second watchdog. Verify the PID belongs to this disposable run; do not sample a stock app for this check.

## Phase 17 — source-side CoreDrag input

### Who tracks the drag

A one-second native Chrome control spindump captured 201 samples on macOS 26.6.2 (25G83, arm64). The owned AppKit source spent 122 samples in HIServices' `SampleMouseAndKeyboard`. Further down the same `DragInApplication` path, `GetDragTarget` called SkyLight's `SLSCopyWindowRoutingRecordsForScreenLocation` and `SLSFindWindowAndOwner`; both waited on WindowServer (PID 193). The source then ran `SendTrackingMessage → GetRemoteDragPort / SendDragIPCMessage`. In stock Chrome the same capture showed `CoreDragMessageHandler → NSCoreDragTrackingProc → _draggingEntered`. Thus, on the observed native path, the source samples and chooses where to query, WindowServer supplies window routing, and the recipient handles tracking messages. A stack in the source does not by itself imply that every pointer or button read can be overridden there.

`ps` showed WindowServer and WindowManager, not a standalone DragServer process. `launchctl print` showed per-PID `com.apple.coredrag` endpoints, an active `com.apple.windowmanager.dragserver` Mach name, an inactive `com.apple.ensemble.dragserver` name, and `com.apple.hiservices-xpcservice`. Neither the service inventory nor this stack establishes that the WindowManager drag service mediates these file drops. No direct message was sent to those services.

The inspected HIServices code uses the **unpinned** point for `GetDragTarget` (`DragInApplication + 0x104` loads it); `CoreDragSetMouseLocation` writes only the **pinned** point, which the sampling code also reads for motion bookkeeping. That explains why Phase 16 pinned writes alone did not redirect the target. `CoreDragSetDragWindow` stores a window ID and point; the same window-ID field is passed to WindowServer's hit-test as the drag window, not assigned as the destination. No alternate tested start call took a succession of explicit destination points. The sampled path reads `SLEventGetLocation` when consuming a mouse event and otherwise calls `SLSCurrentInputPointerPosition`. It also separately queries `SLEventSourceButtonState` with combined-session state.

### What the owned proxy tried

The proxy queued mouse drag/up in its own AppKit loop with an explicit global point on the backing CGEvent, rather than posting to the destination PID. Its private per-drag `CoreDragSetCGEventInputProc` callback logged the event that reached the sampler and supplied the logical left-button mask. It also tried interposing the source process's two actual SkyLight getters. No hooks were installed in Chrome, TextEdit, Finder or WindowServer. Public `CGEventSourceButtonState` interposition and a later dynamic interpose of the private getters yielded no intercepted reads in the initial controls; the full comparison used launch-time interposition of the private getters.

| Destination | AI-only native result | Source-loop input solo | Source-loop input with human hover | Human hover matches (of 11) |
|---|---:|---:|---:|---|
| Chrome | **3/3** exact trusted file drops | **0/3** | **0/3** | 11, 10, 9 |
| TextEdit | **3/3** exact file paths inserted | **0/3** | **0/3** | 10, 11, 11 |
| Finder | **3/3** exact file copies | **0/3** | **0/3** | 10, 11, 11 |

In **18/18** source-loop trials, the callback received exactly one queued `leftMouseDragged` event at the first logical point on the virtual display and wrote the left-button mask. Every session ended with no drag operation; none sampled the destination waypoint or the intended release. The pointer and button replacements recorded **zero** calls across those trials. This verifies that a forged point reached the source sampling callback, but **not** that the getters were overridden or that a sustained source-side override cannot work. No direct DragServer hand-off or manual patch of the system libraries was attempted.

The Chrome native file target received one trusted `dragenter` and **5, 8, and 9** `dragover` events (median **8**). The no-warp Chrome cells had no `dragenter`, `dragover` or drop. TextEdit and Finder destination callbacks were not instrumented; the checks were AX path readback and exact file bytes.

Human-only hover matched **11/11** waypoints in each of three trials. **5/9** overlaps matched the full ordered hover tuples; each had one `mouseout`, as did human-only. The shared button remained released in all **99** human samples. The sampled cursor matched the intended human point throughout **8/9** overlaps; the maximum error in the remaining trial was **12 pt**, not a sample on the virtual display. Human and owned-proxy follow-up clicks each succeeded in **9/9** overlaps. All **30/30** trials restored normally. These are outcomes of failed OS drag attempts, not simultaneous drag passes.

### Reproduction

Use a fresh output directory, close TextEdit, and leave physical input and stock Skydive idle during the synthetic controls. The interposition build is opt-in for the `-input-` modes and the private CoreDrag callback is gated to build 25G83 on arm64.

```sh
mkdir -p .work/phase17-repro
python3 -B run.py --runs 3 --modes \
  compare-proxy-file-chrome-input-solo compare-proxy-file-chrome-input-overlap \
  compare-proxy-file-text-input-solo compare-proxy-file-text-input-overlap \
  compare-proxy-file-finder-input-solo compare-proxy-file-finder-input-overlap \
  compare-proxy-file-chrome-human compare-proxy-file-chrome-native \
  compare-proxy-file-text-native compare-proxy-file-finder-native \
  --output .work/phase17-repro/matrix.jsonl
```

For the native stack, run just `compare-proxy-file-chrome-native` once to a fresh JSONL. After `proxy-file-session` appears, run `sudo spindump <owned-probe-pid> 1 5 -file .work/phase17-repro/native.spindump`. The elevated command is read-only sampling; the runner and destinations stay unprivileged and unmodified.

## Phase 18 — source-only no-warp OS drag

LLDB attached to the ad-hoc-signed owned proxy only (get-task-allow, SIP enabled). The native control hit `CoreDragStartDraggingAsync → DragInApplication → SampleMouseAndKeyboard`. From that sampler, LLDB hit `SLSCurrentInputPointerPosition` and `SLEventSourceButtonState` (including left button, combined-session state). The sampler and AppKit event callback also read event type, location and flags through `SLEventGet*`. The old launch-time replacement counters remained zero, so a zero counter did not mean the getters were absent.

On arm64 build 25G83, the debugger changes two return values inside the owned source's HIServices sampler: pointer in `d0/d1` at `SampleMouseAndKeyboard + 0x30`, left button in `x0` at `+0x6f4`. The source queues ten AppKit drag events and a release on the logical path; the callback follows their drag/up state. Neither the stock destinations nor system processes are attached or modified. This is a debugger proof of mechanism, not a distributable interposer, and does not establish that a symbol import can be rebound.

One Chrome solo trial per diagnostic arm isolated the early exit: observation only and location-only each consumed a single forged drag (type 6), ended with operation 0 and delivered no drop. Button-only consumed all ten forged drags and the intended release, and delivered an exact trusted drop. All three used the same forged source state 0 and zero NSEvent modifiers. In the overridden trials the live getter still returned released before the debugger supplied the logical hold. This identifies the live button result as the controlling difference in these trials; the forged event location was sufficient once the button result was overridden. No real up/move was recorded by the instrumented sampler before the failed sessions ended; the trace does not account for every AppKit event record.

| Destination | AI-only native | No-warp AI only | No-warp with human hover |
|---|---:|---:|---:|
| Chrome — exact trusted file | **3/3** | **3/3** | **3/3** |
| TextEdit — exact path insertion | **3/3** | **3/3** | **3/3** |
| Finder — exact file copy | **0/1** valid; 2 setup failures | **1/2** valid; 1 setup failure | **0/2** valid; 1 setup failure |

Each cell was attempted three times. All four rejected Finder trials failed before the drag at `proxy-file-destination-gate` (`window=false`); a prior matrix also stopped when Launch Services returned `-1712` opening the Finder fixture. Relaunch made Finder open again but did not make the control reliable. In the five completed Finder sessions, the source reported copy operation every time, but only one output matched the expected bytes. The readback, not the source operation, determines success. Why the other Finder copies were absent at the intended path is unverified; the native control failed too.

In each Chrome arm, the ordered distinct trusted `dragover` client points were (156,250) → (300,310) → (443,371) → (587,431). On the file target itself all trials had one trusted `dragenter` at (587,431), followed by **9/9/4** native, **9/9/9** no-warp solo, and **10/10/10** no-warp overlap `dragover` callbacks. Identical waypoints do not mean identical event timing or counts. TextEdit and Finder still have only destination readback, not internal callback trajectories.

| Concurrent AI destination | Human hover matches (of 11) | Maximum sampled human pointer error (pt) | Human next click | Proxy next click |
|---|---|---|---:|---:|
| Human-only control | 11, 11, 11 | 6, 0, 6 | 3/3 | — |
| Chrome | 9, 10, 10 | 12, 6, 12 | 3/3 | 3/3 |
| TextEdit | 11, 11, 11 | 0, 0, 0 | 3/3 | 3/3 |
| Finder (two completed) | 11, 11 | 0, 0 | 1/2 | 2/2 |

Each completed overlap had one `mouseout` except Finder trial 1 (none); each human-only control had one. No shared press appeared in **88/88** overlap hover samples or **176/176** no-warp driver-step samples (AppKit, combined session, HID). All **16/16** attached inputs sampled ten forged drags and one forged release; all **30/30** matrix rows restored normally, including the four setup failures. The proxy follow-up is a local click, not a second OS drag. This demonstrates Chrome/TextEdit no-warp OS drops during concurrent hover, not two independent native drags or native-equivalent Chrome hover.

### Reproduction

Use the unlocked disposable VM, close TextEdit, leave physical input and stock Skydive idle, and use a fresh output directory. The runner is unprivileged; only LLDB attachment to the verified owned probe uses `sudo -n`.

```sh
mkdir -p .work/phase18-repro
python3 -B drag_lldb.py --method observe --modes compare-proxy-file-chrome-native \
  --output .work/phase18-repro/native.jsonl
python3 -B drag_lldb.py --method both --runs 3 --modes \
  compare-proxy-file-finder-native compare-proxy-file-finder-input-solo compare-proxy-file-finder-input-overlap \
  compare-proxy-file-chrome-native compare-proxy-file-chrome-input-solo compare-proxy-file-chrome-input-overlap \
  compare-proxy-file-text-native compare-proxy-file-text-input-solo compare-proxy-file-text-input-overlap \
  compare-proxy-file-chrome-human --output .work/phase18-repro/matrix.jsonl
```

## Phase 19 — linked source interposer and concurrent presses

The owned research probe links `drag-button.dylib` at build time. Its dyld interposer handles only left-button calls on the main thread from HIServices while the proxy's own drag is active. It delegates all other reads to SkyLight. The forged AppKit drag/up events still carry the AI path; there is no pointer getter override. The debugger-free build used the ordinary ad-hoc linker signature, without get-task-allow. No stock app was injected or modified. The private source callback and this result remain specific to VM build 25G83.

| Destination | AI-only native | No-warp AI only | No-warp with human hover |
|---|---:|---:|---:|
| Chrome — exact trusted file | **3/3** | **3/3** | **3/3** |
| TextEdit — exact path insertion | **3/3** | **3/3** | **3/3** |
| Finder — exact file copy | **1/3** | **0/3** | **0/3** |

The Chrome/TextEdit no-warp trials hit the interposer **132** times (11 per trial) and consumed ten forged drags and one release each. Chrome got to the file target in every run: native **5/8/11**, no-warp solo **1/1/1**, and no-warp overlap **5/10/6** trusted file-target `dragover` events, at client (587,431). The preceding approach points normally included (156,250), (300,310), and (443,371); one native run and one overlap also saw (12,190), and one native run saw only the last approach point. Equal drops do not imply identical tracking. TextEdit readback does not reveal internal dragenter/dragover.

Human-only hover matched **11/11** each time; concurrent Chrome matched **10/11/9**, and concurrent TextEdit **11/11/11**. Each had one `mouseout`. All six overlap runs recorded both follow-up clicks and no shared AI hold. In one TextEdit run, the first pointer sample was still at the initial park point, **792 pt** from the newly posted human waypoint; the next sampled AI driver step saw the human waypoint exactly, and the sample was not at the AI location. This is a delayed observation, not proof of zero instantaneous cursor error.

Finder's path-derived AX lookup (document URL or a unique folder plus its revealed fixture marker) and single layer-zero CG window match succeeded **9/9**, versus four Phase 18 setup failures. The native control made one exact copy. In two otherwise completed no-warp trials Finder returned copy to the source but the intended output never appeared during readback; the other four no-warp trials did not report an ended session within the observation window. Each hit the interposer 11 times. One other native trial also reported copy without the intended file, and one lacked session-end. The Finder result is not a window-identity failure in this matrix, but the available destination evidence does not establish why the other copies did not complete. No internal Finder drop trajectory was measured.

The old Phase 18 failure behind the **7/8** follow-up count was Finder overlap trial 1. Its final human hover sample still had Chrome front at **3621991171916 ns**. B consumed the forged release at **3621991311958 ns**; both the logical and sampled global button masks were released. At **3622448973541 ns**, the proxy's next click succeeded, and the trial ended **0.265 ms** later without the human follow-up sequence. Because that sequence would wait 85 ms after each post and the trial had finished, the existing front-app gate skipped it; the trace does not identify the new frontmost app. Phase 19 logs the gate explicitly before attempting the human follow-up.

### Human native drag versus the proxy OS drag

| Human gesture | Human alone | B starts first | A starts first |
|---|---|---|---|
| Chrome native text-payload OS drag to the fixture drop target | **3/3** Chrome, with one trusted dragstart and 9–17 target dragovers per trial | **0/3** Chrome, no dragstart or target dragover; **3/3** TextEdit | **2/3** Chrome and **2/3** TextEdit, but **1/3 both exact in the same trial** |
| Chrome native text selection | **3/3** exact; **11/11** mouse phases in each | **0/3** selection; **0/11** phases in each; **3/3** TextEdit | **3/3** exact, **11/11** phases each; **3/3** TextEdit |

With A first, Chrome's text payload drag starts before B's session in each trial and produces trusted dragovers while both are active. Against the solo sequence at y=364 (x=267 → 304 → 341 → 378 → 414 → 451 → 488 → 524 → 561), one overlap omitted 524, another omitted 304 and 341, and the dual-drop trial retained all nine. In that dual-drop trial Chrome received dragstart about 174 ms after A's press, B started its session at about 320 ms and consumed at least three logical drag points before A's release (1,445 ms); both destinations then accepted exact payloads. The releases were separate, not a handoff before tracking began. B's destination internal trajectory was not observable.

For A-first selection, Chrome retained the solo focus-offset sequence **4 → 5 → 6 → 8 → 9 → 10 → 11 → 13 → 14 → 15** from anchor 4. In B-first drag/selection arms the real button was pressed in shared samples, but Chrome received none of the matching mouse down/drag/up phases. The trajectories support withholding before acquisition, not a proof of which system component does it. Human and proxy follow-up clicks both succeeded **11/12** across the four overlap drag/selection cells; both were absent in the A-first native-drag trial where B never reported session-end, and the human front-app gate explicitly skipped dispatch. No row recorded an in-gesture `mouseout`.

### Press order and release timing on one Chrome thumb

A uses the same native Chrome range control and waypoint schedule throughout. In the OS-drag arm B presses in the owned proxy and targets TextEdit, not the Chrome thumb. A presses at tick 2 and releases at tick 12. B presses at tick 0 or 4, follows the same destination path from ticks 5–9, and releases at tick 10 or 14; only B's release changes within each press order.

| B press relative to A | B release (scheduled) | A matched mouse phases (of 11) | A input updates / final values | B exact path |
|---|---|---|---|---:|
| None | — | 11/10/10 | 9/8/8 → 881/799/799 | — |
| Before | Earlier | 0/0/0 | 0/0/0 → 150/150/150 | 3/3 |
| Before | Later | 0/0/0 | 0/0/0 → 150/150/150 | 3/3 |
| After | Earlier | 11/11/11 | 9/9/9 → 881/881/881 | 3/3 |
| After | Later | 11/10/11 | 9/8/9 → 881/799/881 | 3/3 |

Once acquired, observed updates followed 232 → 313 → 395 → 476 → 555 → 636 → 718 → 799 → 881, except for the missing last update also seen in solo. No sampled extra value step occurred at B's release when A had capture. B's early release was consumed **113–236 ms before A's posted release** in all three A-first trials, with B logical false and the combined-session button still down. B's late release was consumed **334–342 ms after** A's release, with both states released. One of the B-first early trials consumed B's release **37 ms after** A's posted release despite the earlier scheduled tick, so it is not an observed early-release replicate. In the B-first trials the native slider never registered pointerdown; that divergence precedes either release. This shows a press-acquisition order effect, not a measured release-triggered jump. No thumb run recorded `mouseout` while A's gesture was being sent; all **15/15** recorded one afterward during the follow-up sequence. Human next clicks succeeded **15/15**, owned-proxy next clicks **12/12**, independently of thumb continuity and B's exact TextEdit drop.

### Both press the same Chrome thumb (no OS drop in this control)

In a separate arm the proxy targets B's window-local down/drag/up at that very same Chrome range control, instead of starting a TextEdit file drag. The late and early variants retain the same press ticks and paths. B's initial point is A's initial point when B goes first, or A's last commanded thumb point when B joins an existing gesture.

| B starts | B releases | A matched phases (of 11) | Final slider value |
|---|---|---|---|
| Before A | Before A | 9/11/11 | 799/799/799 |
| Before A | After A | 10/10/11 | 395/395/395 |
| After A | Before A | 10/11/11 | 799/799/799 |
| After A | After A | 11/10/11 | 395/395/395 |

Both pointers' coordinates appeared in the same Chrome value trajectory: A's rising waypoints were interleaved with B's lower values, for example `395 → 201 → 476 → 248`. Holding B longer shifted the final value by **404 units** in every trial, regardless of press order. Chrome already reported the lower value at A's pointerup in each late trial; B's pointerup did not itself add a new value step. So the trace distinguishes a shared value/capture outcome affected by release timing from a jump caused by the release event itself. At B's early release, B was locally up while AppKit, combined-session and HID all still showed A pressed (**6/6**). At B's late release, all those queries were released (**6/6**). Every trial had **0** in-gesture `mouseout`, one at the recovery move, and a successful human next click (**12/12**). This arm measures contention in one stock Chrome control, not independent windows or an OS-drop pass.

### Reproduction

```sh
mkdir -p .work/phase19-repro
python3 -B run.py --runs 3 --modes \
  compare-proxy-file-chrome-native compare-proxy-file-chrome-input-solo compare-proxy-file-chrome-input-overlap \
  compare-proxy-file-text-native compare-proxy-file-text-input-solo compare-proxy-file-text-input-overlap \
  compare-proxy-file-chrome-human --output .work/phase19-repro/chrome-text.jsonl
python3 -B run.py --runs 3 --modes \
  compare-proxy-file-finder-native compare-proxy-file-finder-input-solo compare-proxy-file-finder-input-overlap \
  --output .work/phase19-repro/finder.jsonl
python3 -B run.py --runs 3 --modes \
  compare-proxy-file-text-drag-human compare-proxy-file-text-input-drag-overlap \
  compare-proxy-file-text-selection-human compare-proxy-file-text-input-selection-overlap \
  compare-proxy-file-text-thumb-human \
  compare-proxy-file-text-input-thumb-before-early-overlap compare-proxy-file-text-input-thumb-before-late-overlap \
  compare-proxy-file-text-input-thumb-after-early-overlap compare-proxy-file-text-input-thumb-after-late-overlap \
  --output .work/phase19-repro/concurrent.jsonl
python3 -B run.py --runs 3 --modes \
  compare-proxy-file-text-input-drag-after-overlap compare-proxy-file-text-input-selection-after-overlap \
  --output .work/phase19-repro/human-first.jsonl
python3 -B run.py --runs 3 --modes \
  compare-proxy-file-text-same-thumb-before-early-overlap compare-proxy-file-text-same-thumb-before-late-overlap \
  compare-proxy-file-text-same-thumb-after-early-overlap compare-proxy-file-text-same-thumb-after-late-overlap \
  --output .work/phase19-repro/same-thumb.jsonl
```

## Phase 20 — where simultaneous drags diverge

The probe records tagged native mouse events at listen-only session, annotated-session, and Chrome-PID taps, off the proxy's AppKit thread. It also records the owned source's session lifecycle, queued versus consumed drag points and release, and independent destination readback. The logical-hold control creates no `NSDraggingSession`. The primed AI-first arm sends a forged drag before the human press to distinguish an established drag from session creation alone. Stock Chrome, TextEdit and Finder are unmodified.

In the Phase 19 human-first dual-drag traces, comparing the intended native waypoints with trusted Chrome dragovers showed omissions at x=524 in trial 1, x=304/341 in trial 2, and none in trial 3. The AI source consumed all ten scheduled samples in each trial, but it consumed the release **337/877/1,403 ms** after the native mouse-up; individual AI events queued earlier waited up to **1,621 ms** and **1,820 ms** in trials 2 and 3. Trial 1's AI samples were not backlogged and reached the intended target, but no end/copy callback or TextEdit insertion occurred within the measurement window. A queue stall therefore cannot explain every failed destination outcome.

The dylib remains a link dependency of the owned probe and its owned peer, not a system-wide hook. The replacement is gated by the main thread, HIServices caller image and left button, and a reader registered at session start and cleared at the end callback (with timeout cleanup). The logical-only control keeps its local down flag without registering a reader. The PID tap observes a tagged event in the stream addressed to Chrome, not proof that Chrome's AppKit or renderer handled it.

The two-owned-source control disproves a strict one-active-session-per-login rule on this build. Both PIDs consumed logical drag events during the same interval in **3/3** trials. Their Chrome and TextEdit destinations both accepted exact outcomes in **2/3**; in the third trial Chrome accepted the peer's file but the primary source had no completed drop by readback. The two successful intervals between the later start and first end were **979 ms** and **2,874 ms**. The Chrome-bound peer alone delivered **3/3** exact drops.

With the AI session primed, the human lost the **initial native down**, before a selection or a native `dragstart` could acquire capture. B had already consumed its first forged drag **171–177 ms** before A's down. In all six trials each of the session, annotated, and Chrome-PID taps recorded the down, nine drags and release aimed at Chrome. The proxy's CoreDrag samples carried forged points, not that tagged stream. Thus the trace places the loss after the PID tap and before Chrome DOM handling; it does not identify whether AppKit delivery, system drag routing downstream of the tap, or Chrome filtered the event. A local AI hold without a session did not block the human.

| Condition | Exact native selection | Exact native Chrome payload drop | AI TextEdit insertion with A selecting / dragging |
|---|---:|---:|---:|
| Human alone | 3/3 | 3/3 | — |
| Local AI hold, no session | 3/3 | 3/3 | — |
| Active, primed AI session starts first | 0/3 | 0/3 | 3/3 / 1/3 |
| Human starts first, overlapping sessions | 3/3 | 1/3 | 0/3 / 3/3 |
| AI alone | — | — | 3/3 |

For human-first selection Chrome matched **11/11** mouse phases per attempt, but none of those three AI sessions reported completion by readback. This did not repeat Phase 19's **3/3** joint results. For the native OS drag overlap, the Chrome PID tap saw both x=304 and x=341 in the two failures, but trusted DOM dragover skipped both; the successful overlap had all nine solo waypoints. One solo trial also skipped x=524, so individual omissions are not unique to overlap. B consumed all **10/10** scheduled events each time and reached TextEdit **3/3**. Its longest queue waits were **1,598/566/0 ms**; the trial with no observed stall was the only exact dual drop. The traces establish downstream delivery differences and source-loop backlog, not a causal rule that backlog prevents either drop.

### Deferred start (workaround, not continuous overlap)

Waiting until after A's native release before starting B preserved all three exact selections and all three exact Chrome payload drops. B inserted into TextEdit in **2/3** selection trials and **3/3** payload trials. The native drag group recovered all nine Chrome dragover waypoints in each trial. This avoids competing for initial capture, but serializes the gestures; it is not evidence of independent continuous OS drags.

### Finder: control still fails exact readback

The first revision used a unique payload name and waited for a late source callback and copy. The second also verified the topmost layer-zero destination window and system-wide AX hit, started with a small source-local drag, and held the final point for 900 ms. The native control made **1/3** exact copies in each revision. In the second revision all three targets were the expected Finder `AXList`, Finder's PID tap saw all three mouse-ups, and the source reported copy **3/3**, about **1.2–1.3 s** after the release checkpoint. In two trials the verified folder still lacked the expected bytes more than three seconds after the copy callback. This places the remaining discrepancy after target selection and release; the trace cannot tell whether Finder copied elsewhere or never wrote the item. A Finder-side destination/file-operation trace would discriminate those outcomes. The baseline gate for interpreting no-warp Finder reliability remains unmet.

Treat the no-warp results as exploratory, not a replacement for the baseline. The first revision saw **1/3** exact copies both solo and with human hover. The second revision's no-warp sweep stopped after one solo result with no copy and one overlap that hit the runner deadline (`_queue.Empty`); the recovery subprocess exited 0. There is no complete three-run no-warp matrix against a validated native control.

### Reproduction

```sh
mkdir -p .work/phase20-repro
python3 -B run.py --runs 3 --modes \
  compare-proxy-file-text-phase20-solo-selection-human compare-proxy-file-text-phase20-input-logical-selection-overlap \
  compare-proxy-file-text-phase20-input-primed-selection-overlap compare-proxy-file-text-phase20-input-selection-after-overlap \
  compare-proxy-file-text-phase20-solo-drag-human compare-proxy-file-text-phase20-input-logical-drag-overlap \
  compare-proxy-file-text-phase20-input-primed-drag-overlap compare-proxy-file-text-phase20-input-drag-after-overlap \
  compare-proxy-file-text-input-solo \
  --output .work/phase20-repro/gesture.jsonl
python3 -B run.py --runs 3 --modes compare-proxy-file-text-phase20-input-peer-solo \
  compare-proxy-file-text-phase20-input-peer-overlap --output .work/phase20-repro/owned.jsonl
python3 -B run.py --runs 3 --modes compare-proxy-file-text-phase20-input-deferred-selection-after-overlap \
  compare-proxy-file-text-phase20-input-deferred-drag-after-overlap --output .work/phase20-repro/deferred.jsonl
python3 -B run.py --runs 3 --modes compare-proxy-file-finder-native \
  compare-proxy-file-finder-input-solo compare-proxy-file-finder-input-overlap --output .work/phase20-repro/finder.jsonl
```

## Phase 21 — Chrome mouse-down and Finder writes

The native human stream was tagged as in Phase 20. A separate, owned AppKit process had a normal frontmost window with a registered file-drop view; it recorded dequeue by `nextEventMatchingMask:`, AppKit dispatch by `sendEvent:`, and delivery to `mouseDown:` / `mouseDragged:` / `mouseUp:`. We independently recorded PID taps and AppKit diagnostics from unmodified Chrome. The owned receiver was tested both as a non-destination (B dragged to TextEdit) and as the OS drop destination itself. The peer measures native event delivery, not Chrome selection semantics.

### The press reaches stock Chrome's AppKit window path

When B had already fed a forged drag and was aimed at TextEdit, Chrome's PID tap recorded the native down, all nine drags and up **3/3**. In those same trials Chrome's own `com.apple.AppKit:Menu_Tracking` logged `Menubar mouse down`, and `com.apple.AppKit:Window` logged `Resize tracking: mouse location (211.000000, 333.000000) inside inner: YES, inside outer: YES`. The latter is the window-local equivalent of the posted global point (421,687) and occurred **1.9–5.8 ms** after the down. No initial mouse-down or matching drag/up reached the DOM (**0/11** in each run, versus **11/11** and exact selection **3/3** solo). The WindowServer predicate yielded no additional event-level routing evidence.

| Owned AppKit receiver; three trials per row | Initial down at dequeue → dispatch → view | Human drag events delivered to view (of 9) | Exact AI OS drop |
|---|---:|---:|---:|
| Human alone | 3/3 | 7/8/8 | — |
| AI local hold; no session | 3/3 | 8/8/9 | — |
| Established AI OS drag to TextEdit | 3/3 | 8/8/9 | 1/3 |
| Established AI OS drag targeting this receiver | 3/3 | 8/8/9 | 3/3 |

The owned receiver also got the mouse-up in all twelve trials. Thus neither misrouting before the Chrome PID tap nor a universal AppKit rule that suppresses the native down explains the result. The first demonstrated divergence is **after AppKit's window mouse-down processing inside stock Chrome and before DOM `mousedown`**. The experiment does not identify the exact Chrome view, browser-to-renderer forwarding branch, or a Chrome-specific AppKit filter inside that interval.

### Continuous display separation and deferred promotion

With both AI source and stock TextEdit destination on the virtual display, AI path insertion was **3/3** solo and **2/3** with A pressing on the physical display after B's session had started. Chrome still delivered **0/11** native phases and **0/3** exact selections. Moving the destination off the human display did not solve the initial-press loss.

On the same-display stock Chrome overlaps, AI path insertion was **2/3**. Human follow-up clicks succeeded **3/3** solo, **2/3** in each of the primed Chrome arms, and **0/3** in the deferred arm. The AI follow-up click in the owned proxy was dispatched and handled in **2/3** same-display primed runs, **3/3** separate-display primed runs, and **0/3** deferred runs. This does not measure a second native drop.

**Workaround, not continuous OS overlap:** The deferred arm delivered **13/13** logical drag waypoints to the owned proxy in each trial before promoting to an OS drag after A's release. Chrome retained **11/11** phases and exact selection **3/3**. Subsequent OS insertion was **0/3**; those three sessions did not report completion by readback. The local motion is not an OS destination trajectory, and the promotion restarts the OS path. No supported CoreDrag pause/resume route was tested.

### Finder native baseline did not pass

The first run completed one plain file-URL native trial and one file-promise native trial, both with an AXList hit in the intended Finder window and a source copy callback, but neither wrote the expected file. Finder never called the promise write handler in the completed promise trial. The second plain trial stalled, the runner raised `_queue.Empty`, and recovery exited 0; the remaining trials did not run.

To test whether a background Finder window was the problem, the next arm made Finder frontmost before starting the drag. All three trials verified the front PID and intended AXList, completed with a source copy callback, and restored normally. Exact copies were still **0/3**. In all five completed native trials the source remained readable and the intended destination contained only the pre-existing marker. The home-directory FSEvents stream started but found **zero** matching paths, including renamed duplicates, and emitted no gap markers. This does not prove there was no write: the trace had no positive write control, and locations outside the watched home directory are unobserved. The data do show that foregrounding Finder alone does not fix the baseline. The no-warp Finder cells were not run.

### Reproduction

```sh
mkdir -p .work/phase21-repro
python3 -B run.py --runs 3 --modes \
  compare-proxy-file-text-phase21-appkit-selection-human compare-proxy-file-text-phase21-appkit-input-logical-selection-overlap \
  compare-proxy-file-text-phase21-appkit-input-primed-selection-overlap compare-proxy-file-text-phase21-appkit-input-primed-sameapp-selection-overlap \
  compare-proxy-file-text-phase20-solo-selection-human compare-proxy-file-text-phase21-input-primed-selection-overlap \
  compare-proxy-file-text-phase21-input-deferred-logical-motion-selection-after-overlap \
  compare-proxy-file-text-phase21-input-virtual-dest-solo compare-proxy-file-text-phase21-input-virtual-dest-primed-selection-overlap \
  --output .work/phase21-repro/gesture.jsonl
python3 -B run.py --runs 3 --modes compare-proxy-file-finder-phase21-native \
  compare-proxy-file-finder-phase21-promise-native --output .work/phase21-repro/finder-native.jsonl
python3 -B run.py --runs 3 --modes compare-proxy-file-finder-phase21-foreground-native \
  --output .work/phase21-repro/foreground-native.jsonl
```

In another terminal, the passive diagnostic stream was `/usr/bin/log stream --style compact --level debug --predicate '(process == "WindowServer" OR process == "Google Chrome" OR process == "probe") AND (subsystem CONTAINS[c] "AppKit" OR eventMessage CONTAINS[c] "drag" OR eventMessage CONTAINS[c] "mouseDown")'`. Correlate by input PID, the wall-clock anchor on `comparison-begin`, and the first native press coordinate. Finder FSEvents watch the user home for the unique synthetic filename stem (including duplicate-name variants); only matching paths and stream-gap flags are logged. `fs_usage` required root on this VM and was not used.

## Phase 22 — Chromium window dispatch and Finder system-call trace

### Chromium: the down stops in the AppKit dispatch interval

Disposable Chromium Mac_Arm snapshot **1774315** (162.0.8221.0, linker-signed/ad hoc, no hardened-runtime flag) initially selected the exact text **2/3** solo and **0/3** with the AI drag established first. One solo failure and some unmatched coordinates came from launching before the snapshot finished resizing its viewport: `innerHeight` changed from 488 to 432 after the page's ready event. Stock Chrome's Phase 21 samples did not show that resize. The Phase 22 runner waits for five equal viewport samples, at least 1.2 seconds after ready, before submitting the geometry to the probe.

After that correction, the uninstrumented snapshot reproduced the loss with **11/11** DOM phases and exact selection **3/3** solo, versus **0/11** phases and exact selection **0/3** AI-first. Both arms pressed at (421,743).

With stable geometry and passive tracing in the disposable snapshot, Chromium's PID tap recorded the down **3/3** in each arm, at the same global coordinate (421,743). The AI source had already consumed a forged drag **168–175 ms** before the human down. Both arms entered `BrowserCrApplication → NSApplication → NativeWidgetMacNSWindow → NSWindow sendEvent:`. `CommandDispatcher preSendEvent:` returned false for every down. The solo path entered `RenderWidgetHostViewCocoa mouseDown:` and `mouseEvent:`; `shouldIgnoreMouseEvent:` returned false. The AI-first path returned from **`-[NSWindow sendEvent:]` without entering the renderer view's `mouseDown:`** in **3/3** trials. Accordingly, the instrumented snapshot had **11/11** DOM phases and exact selection **3/3** solo versus **0/11**, exact selection **0/3** AI-first. This is upstream of Chromium's renderer forwarding, not a renderer-side rejection of a forwarded down. The later follow-up click reached the DOM **3/3** on the overlap arm after the AI session was no longer interfering. Exact AI insertion was **1/3** in these overlaps.

The trace identifies the function boundary, not the internal AppKit predicate. Neither the pasteboard nor WindowServer state has been identified as a read by the failing branch. The two LLDB diagnostic attempts did not yield an AppKit disassembly. Phase 21's normal peer received the down during the same kind of external drag, so the result is not a universal AppKit down filter. A follow-up should compare AppKit hit testing and drag-related branches in the Chromium window against the owned peer before trying to change an assumed global state.

### Stock Chrome: a separate source process does not restore the press

| Stock Chrome / TextEdit condition | Human DOM phases per trial | Exact human selection | Exact AI path insertion | Human next click |
|---|---:|---:|---:|---:|
| Human alone | 11/11 | 3/3 | — | 3/3 |
| Original AI source process, AI first | 0/11 | 0/3 | 2/3 | 1/3 |
| Separate owned AppKit source process, AI alone | — | — | 3/3 | — |
| Separate owned AppKit source process, AI first | 0/11 | 0/3 | 3/3 | 3/3 |
| Pause AI input feed during the human gesture | 0/11 | 0/3 | 0/3 | 0/3 |

The separate process created its own AppKit panel and source session, consumed a forged drag **162–579 ms before** the human down, and consumed **11/11** intended AI events in every trial. It was still active at the human down in all three overlaps. Its better insertion count did not preserve the human press; a second operation in the peer was not measured.

**Pause-feed diagnostic, not OS suspension:** The source consumed one forged drag before the human down and supplied no AI waypoints until the human up. In all three trials the first post-gap CoreDrag sample was the tagged human up, with the human event's original point (770,687), **0.9–86.7 ms** after posting. This cleared the proxy's logical hold, and the session ended with operation 0. No human down was observed by the source sampler. The gap did not make the Chrome press usable. The SDK export search found a cancel operation, not a verified action that suspends and resumes an existing CoreDrag session. True suspension/resumption was not tested; cancelling and creating another session would not demonstrate continuous delivery of the same drag.

### Finder native control remains blocked

Passwordless `sudo -n` worked on this VM. The positive control created and renamed a unique synthetic file; the pathname filter captured `open` with create/write flags, `rename` and `WrData`. The Finder capture filtered the system-wide filesystem stream to the disposable source stem and receive-folder names. For the foreground native arm, all **3/3** trials returned a source copy callback and **0/3** wrote the exact file. The trace shows **123** Finder metadata calls on the source paths (`getattrlist` / `fsgetpath`), no Finder destination payload calls, and no file creation, clone or rename attributable to Finder for those names. Python's fixture creation and cleanup were visible. This supports “no copy under the observed names,” not proof against an unrelated name or an unobserved filesystem path.

Moving the release to the horizontal center of the verified Finder `AXList` also produced **3/3** source copy callbacks and **0/3** exact files. All six native trials restored normally. The destination-write decision remains unexplained; no alternate copy was located. The no-warp Finder matrix was not run because the native control did not pass.

### Reproduction

```sh
mkdir -p .work/phase22-repro
python3 -B run.py --runs 3 --chromium-snapshot 1774315 --trace-chromium-drag --modes \
  compare-proxy-file-text-phase22-solo-selection-human \
  compare-proxy-file-text-phase22-input-primed-selection-overlap --output .work/phase22-repro/chromium.jsonl
python3 -B run.py --runs 3 --modes \
  compare-proxy-file-text-phase22-solo-selection-human \
  compare-proxy-file-text-phase22-input-primed-selection-overlap \
  compare-proxy-file-text-phase22-input-separate-peer-solo \
  compare-proxy-file-text-phase22-input-separate-peer-primed-selection-overlap \
  compare-proxy-file-text-phase22-input-pause-feed-primed-selection-overlap --output .work/phase22-repro/stock.jsonl
python3 -B run.py --runs 3 --modes compare-proxy-file-finder-phase21-foreground-native \
  --output .work/phase22-repro/finder.jsonl
python3 -B run.py --runs 3 --modes compare-proxy-file-finder-phase22-centered-native \
  --output .work/phase22-repro/finder-centered.jsonl
```

For the uninstrumented snapshot control, omit `--trace-chromium-drag` and use a fresh output path. For the Finder trace, run `sudo -n fs_usage -w -f filesys -t 52 | awk '/ParachuteFile|Parachute Receive/' >.work/phase22-repro/finder-fs.log` in a separate terminal during the native trials. For the positive control, create and rename a unique synthetic file whose name starts with `ParachuteFile` during the capture.

## Phase 23 — Chromium dispatch predicate and native Finder quick checks

The snapshot trace resolved the original selector implementations by image: BrowserCrApplication and NativeWidgetMacNSWindow own Chromium overrides; the next NSWindow sendEvent: call is AppKit's base implementation on the NativeWidgetMacNSWindow instance. No separate ChromeEventProcessingWindow override was observed. CommandDispatcher preSendEvent: and AppKit's _tryWindowDragWithEvent: returned false before AppKit entered _reallySendEvent:isDelayedEvent: and _handleMouseDownEvent:isDelayedEvent:. In the AI-first arm, hit testing still returned RenderWidgetHostViewCocoa, but AppKit's view:acceptsFirstMouseEvent:initialKeyWindow: returned false and the view's mouseDown: was never called (3/3).

The loaded AppKit's arm64 disassembly shows that the first-mouse helper compares toolbar-associated window relationships and otherwise tail-calls the hit view's acceptsFirstMouse:. In one deeper solo/overlap pair, the private _isKeyWindow was true solo; on the failed down, both _isKeyWindow and _hostWindowIsKey returned false, then the hit view's acceptsFirstMouse: returned false. The target, initial key window and publicly reported current key window had the same window number in the rejecting trials; currentEvent was leftMouseDown and pressedMouseButtons was 1. The private key-window result therefore differs from the public key-window identity in this trace. Which state the active drag changes upstream of that private result remains unknown; no direct CGEventSource, draggingSession, pasteboard or WindowServer read was established in the first-mouse helper. As a counterfactual, changing only the helper's false return to true for the tagged down in the disposable snapshot restored exact selection 3/3 (ordinary solo 3/3, ordinary AI-first 0/3), with exact AI insertion and both next clicks 3/3. The snapshot override is a diagnostic, not a proxy workaround.

Native quick checks, three trials each, used Finder-to-Finder and a TextEdit file-proxy source to Finder. Exact copies were 2/3 and 1/3 respectively. These are not reliable native baselines, so no no-warp Finder matrix was run. Finder is not strict 0/3 from these quick checks, but remains VM-unreliable and requires the real-Mac checklist.

The owned AppKit peer registered the file URL type and used NSApplication and NSWindow sendEvent: overrides plus a local event monitor and a view-local capture latch. Its initial down reached the monitor, window and view 3/3 solo and 3/3 AI-first. It delivered 8/9/8 of nine drag events solo and 8/8/8 AI-first, with the up and following click delivered 3/3 in both arms. AI insertion into TextEdit succeeded 3/3. This setup does not reproduce the Chromium down loss and does not claim to duplicate Chromium's exact Widget capture implementation.

| Stock Chrome / TextEdit | Exact human selection | AI insertion | Human next click | AI next proxy click |
|---|---:|---:|---:|---:|
| Human alone | 3/3 | — | 3/3 | — |
| Established AI OS drag | 0/3 | 3/3 | 3/3 | 3/3 |
| Same overlap, request Chrome activation immediately before the press | 0/3 | 3/3 | 3/3 | 3/3 |

The activation request returned success 3/3, with Chrome already frontmost. It neither stopped the AI OS session nor restored the human selection. The follow-up click occurred after the drag; the AI follow-up was an owned-proxy click, not a second OS drop. No continuous avoidance was verified.

### Phase 23 reproduction

    mkdir -p .work/phase23-repro
    PARACHUTE_WINDOW_CODE=1 python3 -B run.py --runs 3 --chromium-snapshot 1774315 --trace-chromium-drag --modes compare-proxy-file-text-phase22-solo-selection-human compare-proxy-file-text-phase22-input-primed-selection-overlap --output .work/phase23-repro/dispatch.jsonl
    PARACHUTE_ACCEPT_FIRST_MOUSE=1 python3 -B run.py --runs 3 --chromium-snapshot 1774315 --trace-chromium-drag --modes compare-proxy-file-text-phase22-input-primed-selection-overlap --output .work/phase23-repro/firstmouse.jsonl
    python3 -B run.py --runs 3 --modes compare-proxy-file-text-phase23-appkit-selection-human compare-proxy-file-text-phase23-appkit-input-primed-selection-overlap compare-proxy-file-text-phase22-solo-selection-human compare-proxy-file-text-phase22-input-primed-selection-overlap compare-proxy-file-text-phase23-input-primed-reactivate-selection-overlap --output .work/phase23-repro/peer-stock.jsonl
    python3 -B run.py --runs 3 --modes compare-finder-phase23-finder-source compare-finder-phase23-textedit-source --output .work/phase23-repro/finder.jsonl

## Phase 24: key-window loss precedes the first forged point

On VM build 25G83, disposable Chromium snapshot 1774315 selected exactly 3/3 solo and 0/3 with the AI drag established first. In all three overlaps, Chromium's target window entered AppKit's `resignKeyWindow` reporting key=true and posted `NSWindowDidResignKeyNotification` with key=false. The application remained active and `NSApp.keyWindow` still named the target. At the human down, both private getters returned false; `_changeKeyAndMainLimitedOK:` ran after those reads, so it was not the initial transition. No corresponding pre-down resignation was observed in the solo controls.

Times in ms relative to the proxy logging the return from `beginDraggingSessionWithItems:event:source:`. Human down is the proxy's post timestamp; first forged point is the source sampler's first receipt.

| AI-first run | AppKit resign entry | First forged point consumed | Human down posted |
|---|---:|---:|---:|
| 1 | +16.5 | +141.2 | +320.1 |
| 2 | +48.1 | +145.6 | +320.3 |
| 3 | +36.1 | +142.1 | +320.2 |

AppKit's current event at all three resign entries had raw type **21**. The resignation precedes the first forged point, and does not require Chrome to stop being active. That localizes the change to the session-start interval, but does not identify the WindowServer record or who caused it. Four SkyLight connection notification IDs (729, 730, 808, 1202) registered successfully in each of six snapshot trials and delivered no callbacks. The notification sender, `NSApp _handleKeyFocusNotification` dispatch, and private setter path upstream of `resignKeyWindow` were not verified. Drag-image creation and session ownership remain alternatives.

| Stock Chrome / TextEdit arm | Exact human selection | AI exact path insertion | Human next click | AI next proxy click |
|---|---:|---:|---:|---:|
| Human alone | 3/3 | — | 3/3 | — |
| Existing non-activating panel | 0/3 | 3/3 | 3/3 | 3/3 |
| Source panel at status-window level | 0/3 | 3/3 | 3/3 | 3/3 |
| Cancel/fail return animation disabled | 0/3 | 3/3 | 3/3 | 3/3 |
| Dragging formation set to stack | 0/3 | 3/3 | 3/3 | 3/3 |
| Reactivate target window via `_SLPSSetFrontProcessWithOptions` after session creation | 0/3 | 3/3 | 3/3 | 3/3 |
| Source with prohibited activation policy | 0/3 | 3/3 | 3/3 | 3/3 |
| Source panel refusing key/main status | 0/3 | 3/3 | 3/3 | 3/3 |

All 24 final stock trials restored normally. Each overlap consumed a forged point before human down (123–185 ms lead); all had 0/11 matched human gesture phases versus 11/11 solo. The external SLPS request returned 0 in 3/3; that is not proof that it changed private key state or that it persisted through the later resignation. The AI follow-up was a proxy click, not another OS drop. Source level is not the system drag-image window's level; prohibited activation is a runtime policy, not an Info.plist launch-mode test. No verified no-key window tag, connection-property key, or `SLSSetKeyFocusWindow` entry point was used. The legacy SLPS call was not run.

The final matrix used established-session scheduling. Earlier exploratory runs used unprimed scheduling and shared the GUI with another runner; they are not evidence for an avoidance. Run the two commands serially with the disposable TextEdit destination closed beforehand:

    mkdir -p .work/phase24-repro
    python3 -B run.py --runs 3 --chromium-snapshot 1774315 --trace-chromium-drag --modes compare-proxy-file-text-phase22-solo-selection-human compare-proxy-file-text-phase22-input-primed-selection-overlap --output .work/phase24-repro/key.jsonl
    python3 -B run.py --runs 3 --modes compare-proxy-file-text-phase24-input-solo-selection-human compare-proxy-file-text-phase24-input-nonactivating-selection-overlap compare-proxy-file-text-phase24-input-level-selection-overlap compare-proxy-file-text-phase24-input-no-animation-selection-overlap compare-proxy-file-text-phase24-input-formation-selection-overlap compare-proxy-file-text-phase24-input-reassert-selection-overlap compare-proxy-file-text-phase24-background-input-selection-overlap compare-proxy-file-text-phase24-nonkey-input-selection-overlap --output .work/phase24-repro/stock.jsonl

## Phase 25: ordinary proxy gestures versus OS drag startup

The same owned source view and stock Chrome fixture were used throughout. The local arm delivered press, ten moves, and release directly to the view's mouse handlers; it did not start an OS drag, write a drag pasteboard, or warp the cursor. The OS arm used the same view to start an AppKit drag with an exact path read back from TextEdit. A's offsets are measured from local press or return from OS session creation, not from an inferred WindowServer event.

| B operation / A down offset | A exact selection on release | A matched DOM phases (of 11) | B exact insertion | A / B next click |
|---|---:|---|---:|---:|
| A alone | 3/3 | 11 / 11 / 11 | — | 3/3 / — |
| Local, −99 to −98 ms | 3/3 | 11 / 11 / 11 | — | 3/3 / 3/3 |
| Local, +36 to +37 ms | 3/3 | 10 / 11 / 11 | — | 3/3 / 3/3 |
| Local, +71 to +72 ms | 3/3 | 11 / 11 / 11 | — | 3/3 / 3/3 |
| Local, +204 to +207 ms | 3/3 | 11 / 11 / 11 | — | 3/3 / 3/3 |
| OS, −101 to −98 ms | 3/3 | 9 / 11 / 11 | 3/3 | 3/3 / 3/3 |
| OS, +35 ms | 1/3 | 11 / 0 / 0 | 3/3 | 3/3 / 3/3 |
| OS, +70 ms | 0/3 | 0 / 0 / 0 | 3/3 | 3/3 / 3/3 |
| OS, +205 ms | 0/3 | 0 / 0 / 0 | 3/3 | 3/3 / 3/3 |

All 27 timing trials restored normally. Both initial down and release matched in 12/12 local overlaps. The solo focus offsets at the eleven matched events were `0,4,5,6,8,9,10,11,13,14,15`; 11/12 local trials matched the whole sequence. The remaining run missed phase 6 and phase 7 read offset 10 instead of 11; release still reached offset 15. The local handler delivered all ten moves and cleared its local hold at release, 12/12. At B's release the four global queries (AppKit, SkyLight combined, CG combined, HID) agreed: in 9/12 trials they still showed A down, in the three A-first trials A was already up. No in-gesture DOM `mouseout` was observed. Cursor samples were taken while the human gesture intentionally moved the pointer: max sampled error against A's last posted point was 0 pt solo, 77 pt local, 78 pt OS; these are delivery/readback differences, not measured warps to B.

The Chromium snapshot agreed on exact selection in all 12 local trials and all three OS early trials. OS inside was 2/3; after and late were 0/3 each, including one replacement for a TextEdit setup failure. The snapshot local arm did miss some intermediate events and one next click, so exact endpoints are not evidence of identical trajectories.

### Japanese IME continuity

The first timing run did not establish Japanese composition. In a separate follow-up, selecting Kotoeri succeeded and the first post-gesture JP commit was exactly あ in 3/3 each for solo, local-late and OS-late. This tests recovery, not continuity.

The marked-text arm starts B after the first Japanese keystroke and posts the second keystroke and Return without re-clicking A. Solo and local B retained the same composition and ended with exactly あい in 3/3 each. With local B the update to あい arrived **245–502 ms** after B's down and the composition ended **443–504 ms** after it, before all three B releases (**1,444–1,450 ms**). Marked start/update and input events were trusted; this fixture reported the final compositionend as untrusted in all arms. OS B also retained the marked string and eventually committed あい (3/3, exact AI insertion 3/3), but the second update arrived **1,501–1,515 ms** after session creation, after the posted B release in all three trials (**1,435–1,438 ms**). This is not a pass for live IME responsiveness during an OS drag. Trial timing is from recorded fixture receipt, not a direct OS delivery trace.

In the two-stroke control, A kept あ marked while B completed two local strokes or two OS drag sessions. About 0.6 s after the second release, A sent I and then an explicit Return; A then sent U and another Return. The same keyboard schedule ran in the solo control. All nine trials reported the same marked updates (あ → あい, then う), no premature composition end, and exact committed values あい then あいう. First compositionend was **7.0–14.3 ms** after Return solo, **7.8–8.4 ms** with local B, and **11.5–16.3 ms** with OS B. In this control the acts of confirmation were A's, not B's; it does not retroactively attribute the later commits in team ②'s b30bab1 adaptive continuous-typing workload. Its report likewise found no commit before the second release, but the workloads and input schedules differ.

In the single-stroke OS IME test, the second update arrived **20–32 ms after the source's drag-ended callback** (not just after the release post).

### Rekeying is a diagnostic, not prevention

| Stock Chrome / TextEdit | A exact selection | A matched phases (of 11) | Exact AI insertion | A / B next click |
|---|---:|---|---:|---:|
| Human alone | 3/3 | 11 / 11 / 11 | — | 3/3 / — |
| OS drag, no re-key | 0/3 | 0 / 0 / 0 | 3/3 | 3/3 / 3/3 |
| Window-only SLPS records, types 1 then 2 | 3/3 | 11 / 11 / 11 | 3/3 | 3/3 / 3/3 |
| Legacy `SetFrontProcess` wrapper | 0/3 | 0 / 0 / 0 | 3/3 | 3/3 / 3/3 |
| Delayed `_SLPSSetFrontProcessWithOptions` | 0/3 | 0 / 0 / 0 | 3/3 | 3/3 / 3/3 |

The 0xf8-byte window-only pair used the layout already exercised in [Drive.m](../ai-workspace/Drive.m). The nominal request delay was 60 ms after session creation; stock records completed and were logged at 84 ms in all three trials. Sampled frontmost PID, layer-zero window order, and cursor coordinates did not change across the record request and the later sample. The record arm had 0 pt sampled human-request cursor error and no in-gesture mouseout. These are readbacks, not a visual check or proof of uninterrupted focus. Neither a verified direct `SLSSetKeyWindow`-style setter nor a call to the private legacy SLPS symbol was used; the legacy arm calls the Carbon wrapper.

In the snapshot, the first human down read `_isKeyWindow=true` and reached the renderer in all three valid record trials; exact selection, AI insertion and both next clicks were also 3/3. One setup failure each for records, legacy and options was replaced serially and is excluded. The traced window really resigned and only became key again **91–97 ms later** in the records arm. No suppression of the original loss was demonstrated.

### What raw event type 21 does

In the snapshot, resign delivered through `-[NSApplication(NSEventRouting) sendEvent:]` → `-[NSApplication _handleKeyFocusNotification:withEvent:]` → `-[NSWindow _resignKeyFocus]` → Chromium's window override and AppKit's `resignKeyWindow`. The NSEvent and CGEvent types were both 21, subtype 16384 (0x4000), flags 0, data1 0, data2 variable, source PID field 0 and target PID field the Chromium browser. In the timing trials the recorded event timestamps were 14–90 ms after session creation and before the first forged point; dispatch could occur later. The fields and stack identify the AppKit key-focus path, not the process or call that asked the server to change focus. The local gesture did not produce this resignation.

Separate owned-source LLDB traces (3/3) observed `CoreDragStartDraggingAsync`, drag-image creation through `SLSNewWindow`, its level/tags, `SLSSetConnectionProperty` in the tracking path, and `SLSOrderWindow`. The legacy drag-image window was created later through its timer path. No focus setter was hit in the traced drag stacks. These breakpoints perturb timing and the traces were not simultaneous with the Chromium trace; none of the observed calls was independently suppressed or identified as the sender.

To reproduce, use the `PHASE25_DRAG_MODES` groups from `run.py` with `--runs 3` and run matrices serially. Use `--chromium-snapshot 1774315 --trace-chromium-drag` for key-state traces, and `drag_lldb.py --method session-start` with the baseline overlap mode for the owned source trace. Raw logs and separately recorded setup retries are in `.work/phase25/`.

### Stock TextEdit as A

Here A is TextEdit and B's OS destination is the disposable Chrome file-drop fixture. TextEdit was not instrumented: the first-down column is a caret change to the expected offset at the scheduled AX read, not a hook in AppKit. The release column is the exact Japanese selection. B's success is an exact trusted Chrome drop, not just a source callback.

| B operation / scheduled A down | A initial caret | A exact selection | A next click | A exact post-gesture あ | B exact drop |
|---|---:|---:|---:|---:|---:|
| A alone | 3/3 | 3/3 | 3/3 | 2/3 | — |
| Local, −100 ms | 3/3 | 3/3 | 3/3 | 2/3 | — |
| Local, +30 ms | 3/3 | 3/3 | 3/3 | 2/3 | — |
| Local, +65 ms | 3/3 | 3/3 | 3/3 | 2/3 | — |
| Local, +200 ms | 2/3 | 3/3 | 3/3 | 2/3 | — |
| OS, −100 ms | 3/3 | 3/3 | 0/3 dispatched | not attempted | 3/3 |
| OS, +30 ms | 2/3 | 2/3 | 0/3 dispatched | not attempted | 3/3 |
| OS, +65 ms | 0/3 | 0/3 | 0/3 dispatched | not attempted | 2/3 |
| OS, +200 ms | 0/3 | 0/3 | 0/3 dispatched | not attempted | 3/3 |

All 27 restored normally. One local late initial sample still had the original caret, despite eventual exact selection. The A down reached TextEdit's PID tap even in all seven OS trials with unchanged selection; the tap does not say which code subsequently handled it. Observed A-down offsets for OS were −106 to −104, +34 to +35, +67 to +71 and +205 ms. The OS trials that achieved the exact selection could still deviate from the solo intermediate AX ranges. B's next owned-view click succeeded in 24/24 overlaps. In the failed post-gesture composition trials, even the solo control could insert literal `a` and a newline despite reporting Japanese selected. Do not attribute that failure to B. The OS arm's next click and IME were skipped by the harness's foreground guard; failure to dispatch is not dropped input. No reactivation was attempted during those trials.

In the TextEdit two-stroke IME comparison, the exact final AX suffix あいう appeared in **1/3 solo** and **2/3 local** trials. The other trials typed literal characters despite the input source selection. AX text can contain marked text; it does not identify a commit boundary. In **3/3 OS** trials both Chrome drops were exact and the harness did not send I, Return or U because A was no longer frontmost; TextEdit retained the AX suffix あ once and literal `a` twice. These are not three valid TextEdit composition/commit trials or proof of premature commit.

### Integration boundary and repeatable procedure

- **Ordinary press/move/release:** Keep A's native focus and hardware-cursor path; deliver B's down, each move and its up to the owned view only. Maintain B's hold locally, never as a global button, and do not ask AppKit to start a drag session. B need not wait for A to release or finish composing. Chrome's initial press and local marked-text test met the target in these sampled cells. The missing intermediate Chrome event, ambiguous first AX sample in TextEdit, and unreliable TextEdit IME setup prevent a claim of unconditional equivalence.
- **OS inter-app DnD:** The no-warp source driver preserves a B logical button, but creating the OS session can still cause A's private key loss before B motion. In both stock apps the late initial action failed despite many exact B drops. Do not put ordinary B actions onto this path. Keep OS DnD an explicit separate operation; deferral serializes the OS work, and delayed re-key restores state after loss. Neither is a solution for a human who may press at any instant. The exact sender and continuous OS DnD avoidance remain open.
- **Reproduce the extensions:** Run `python3 -B run.py --runs 3 --modes <modes> --output <fresh.jsonl>` serially from this directory. Use `PHASE25_FOLLOWUP_MODES` in `run.py`: `compose-two` with A in Chrome (`two-chrome.jsonl`) or TextEdit (`two-text.jsonl`), and the nine `text-human` non-compose cells (`timing-text.jsonl`). Raw outputs are in `.work/phase25/`; compare `phase25-ime-key` against fixture `ime` receipt and B release, and `phase25-text-human` against the TextEdit solo caret/range and text.

## Phase 26: stock TextEdit follow-up and ordinary-B variance

| Metric | Solo (Phase 26) | Ordinary B (Phase 25 timing cells) |
|---|---:|---:|
| Chrome full matched trajectory | 6/6 | 11/12 |
| Chrome exact selection on release | 6/6 | 12/12 |
| TextEdit first sampled caret at offset 4 | 6/6 | 11/12 |
| TextEdit exact selection on release | 6/6 | 12/12 |

The missing Chrome point was step 6 (screen x=654) in local-inside trial 1. It reached the Chrome PID tap, but steps 6 and 7 appeared there only 0.17 ms apart after a delay; only step 7 matched the page stream. That is consistent with coalescing downstream of the tap, not proof of which layer coalesced it. In TextEdit local-late trial 3, the first AX caret read was at +62 ms and the down reached the PID tap at +166 ms, versus +0.1–22 ms in the six solo trials. The read therefore preceded event delivery; the next AX sample and the release showed the expected selection progression. Neither outlier caused an endpoint failure. Neither was reproduced in six solo trials, but 0/6 versus 1/12 is too little evidence to attribute the delay or coalescing to B.

To reproduce the six-run comparison, run `python3 -B run.py --runs 6 --modes compare-proxy-file-text-phase26-input-timing-solo-selection-human compare-proxy-file-chrome-phase25-input-timing-text-human-solo-selection-human --output .work/phase26/variance-fresh.jsonl`. The original runs are in `.work/phase26/variance.jsonl`, with overlap traces in `.work/phase25/timing-stock.jsonl` and `.work/phase25/timing-text.jsonl`.

### Chrome drop and the next TextEdit action

| OS drop condition | Trusted exact Chrome drop | Chrome activation at release | Next TextEdit click reaches PID tap | Next AX caret collapses to offset 4 | TextEdit receives literal `a\n` |
|---|---:|---:|---:|---:|---:|
| Copy | 3/3 | 3/3 | 3/3 | 0/3 | 3/3 |
| Copy, cancel/fail return animation disabled | 3/3 | 3/3 | 3/3 | 0/3 | 3/3 |
| Same route, source advertises no operation | 0/3 | 0/3 | 3/3 | 3/3 | 3/3 |

TextEdit was frontmost before and at `willBegin` and at every sampled motion/release feed. With copy enabled, Chrome activation was reported 4–69 ms after B's release feed and 14–64 ms **before** the source ended log; Chrome was still foreground just before A's next click. Chrome was ordered above TextEdit by the pre-next sample; one normal-copy trial was still ordered the other way at the ended sample despite Chrome already being frontmost. The next native down reached TextEdit's PID tap at the intended point (the HID route does not force a destination window). TextEdit reactivated 181–219 ms after the pre-next log in the copy arms, but the AX selection remained `[4,11]`, not the intended caret `[4,0]`. The subsequent click near the document end and keyboard posts produced literal `a\n` in all nine trials, not a Japanese IME pass.

Advertising no operation kept TextEdit foreground through the same route, but lost the drop. This and the release timing tie the switch to the accepted-copy path in this fixture, not to drag start, motion, or the cancel/fail animation. They do not identify whether CoreDrag or Chrome requests activation. An earlier negative control aimed at non-fixture Chrome content: despite no exact fixture drop, the source reported copy and Chrome activated 3/3, so it was not a rejected drop. No successful non-activating copy or continuous-focus workaround was demonstrated. This phase did not measure private key state.

Reproduce with the three non-compose `-os-early-` TextEdit A modes in `PHASE26_MODES`, `--runs 3`; logs: `.work/phase26/final-front.jsonl` and exploratory `front.jsonl`. Compare `proxy-file-input`, `phase26-front`, `phase26-activation`, `proxy-drag-ended`, tap 2 and `phase25-text-human`.

### Stock TextEdit IME baseline remains blocked

All 60 solo AX queries per attribute returned `-25205` (unsupported): `AXMarkedTextRange`, `AXMarkedTextMarkerRange`, and `AXSelectedTextMarkerRange`. The complete `あいう` **AX suffix** occurred in 1/3 private-source and 1/3 default-source solo trials; the other trials produced literal Latin text and newlines. The additional Control–Shift–J shortcut produced no appended text in 3/3. Escape/retype was not a valid marked-text witness: it failed to remove the first glyph even in the trial that received Japanese. None of these AX values establishes a commit boundary. The owned `NSTextView` logs its `setMarkedText`, `insertText`, and `unmarkText` callbacks, but both reference attempts stopped at the on-screen-window setup gate (missing window, status 3 in all six attempts); no callbacks were captured. Without a 3/3 verified solo baseline, the stock TextEdit two-stroke B1/B2 IME comparison was not run.

The TextEdit solo modes are the `compose-two*-solo` and `compose-cancel-solo` arms in `PHASE26_MODES`; raw logs: `.work/phase26/ime-solo.jsonl`, `ime-solo-native-source.jsonl`, and `final-kana.jsonl`. The default-source version is the current harness. The reference mode is `compare-proxy-file-chrome-phase26-input-timing-compose-two-owned-selection-human` with `--target text --text-widget ime --runs 3`; failed attempts are `owned-ime.jsonl` and `final-owned.jsonl`.

## Phase 27: explicit Kana selection and accepted-drop activation

### Japanese Kana setup

After focusing the editor, the probe explicitly selected `com.apple.inputmethod.Kotoeri.KanaTyping.Japanese` and posted the Kana keys `3`, `E`, Return, `4`, Return (intended: あい, then う). `TISSelectInputSource` returned zero and `TISCopyCurrentKeyboardInputSource` reported that exact source at all five key posts in every stock TextEdit solo trial. The first three trials produced an exact `あいう` AX suffix **2/3**; allowing 1.4 s instead of 0.55 s to settle produced it **1/3**. The other trials inserted the literal string `3e\n4\n`. There was no usable AX marked range. The proxy's TIS readback alone therefore does not establish that the foreground editor handles a key via the IME.

The owned `NSTextView` now reports its window number; the probe waits for the matching on-screen Quartz window from the same PID instead of using the browser-window heuristic. Setup passed **3/3** on each attempt. In the final reference, the receiving view's `NSTextInputContext.selectedKeyboardInputSource` also reported the exact Kana source on **15/15** key-downs, yet the view recorded **15/15** literal insertions with no marked text and **0** marked updates. This rules out a source-ID mismatch in the reference, but not in stock TextEdit, whose input context was not inspected. No verified 3/3 stock solo baseline was obtained; the two-stroke B1/B2 matrix was not run.

Reproduce using `PHASE27_MODES[0]` with `--runs 3`, and `PHASE27_REFERENCE` with `--target text --text-widget ime --runs 3`. Raw logs: `.work/phase27/{solo,owned,final-solo,final-owned}.jsonl`.

### Accepted drop and post-hoc foreground restoration

| Stock Chrome destination | Exact copy | Chrome activates after release | TextEdit frontmost before next click | TextEdit next AX caret is `[4,0]` |
|---|---:|---:|---:|---:|
| Allow copy | 3/3 | 3/3 | 0/3 | 0/3 |
| Advertise no allowed operation | 0/3 | 0/3 | 3/3 | 3/3 |
| Allow copy, then re-front TextEdit without raising its window | 3/3 | 3/3 | 3/3 | 0/3 |

The re-front arm called `_SLPSSetFrontProcessWithOptions` with the TextEdit window and `0x200` **258–295 ms after** the source ended log. The call returned zero **3/3**; TextEdit was foreground before the down, but Chrome's window still ordered above TextEdit in all three pre-click samples. The native down reached the TextEdit PID tap **3/3**, yet the original `[4,11]` selection remained, as in accepted-copy controls. The subsequent separate Romaji probe showed an AX suffix of `あ` **3/3** with re-front versus literal `a\n` **3/3** each in the accepted and rejected controls; no marked boundary or next character was verified. This is a post-hoc foreground restoration, not prevention or a viable first-click workaround. Private TextEdit key state was not measured.

The owned-source LLDB runs reproduced all three exact stock copies. `CoreDragEndDragging` was reached from `CoreDragMessageHandler`; the resolved `_SLPSSetFrontProcessWithOptions`, `SLPSSetFrontProcess`, `SetFrontProcess`, `TransformProcessType`, and `SLPSPostEventRecordTo` breakpoints did not hit during the drop. `CoreDragSendDropMessage` did not resolve. This does not inspect WindowServer or rule out other IPC paths.

In Chromium 1774315, **2/2 reached copy callbacks** entered `-[WebContentsViewCocoa performDragOperation:]` inactive, called Chromium's `-[BrowserCrApplication activateIgnoringOtherApps:]` and AppKit's implementation **0.55–0.82 ms** later, and returned accepted while AppKit still reported inactive. Chromium framework frames were on the activation stack. The workspace event arrived **12–13 ms after the activation call began**; the receiving window reported key **52–66 ms after callback entry**, and its AppKit did-become-active notification followed at **68–72 ms**. The three rejected controls had no release-time callback or activation. One nominal copy run failed the TextEdit setup gate, and only **1/3** nominal copy runs verified exact DOM payload (the other reached callback returned copy without DOM proof). This identifies an explicit Chromium activation request in the reachable copy path, not a proof that it is necessary or that WindowServer does not make a concurrent request. In the separate snapshot LLDB run, breakpoints resolved in five of six scheduled trials but no target front-process signature was logged. The exact AppKit-to-WindowServer IPC and a successful non-activating Chrome copy remain unverified.

### Same-process versus cross-process destination

[Agent Screen ADR 0001](https://github.com/Fanzzzd/agent-screen/blob/54f8879/docs/adr/0001-background-input-through-skylight.md) distinguishes WindowServer foreground from AppKit activation. Its [`shared_app::posts_to`](https://github.com/Fanzzzd/agent-screen/blob/54f8879/apps/macos/src/mac/shared_app/mod.rs) also checks the focused window independently of the foreground PID. We used that distinction and bounded `AXFocusedWindow` reads; we did not copy its focus mutations, hand-back, or HID holds. [Munim's `SkyLight.activateWithoutRaise` and `borrowFocus`](https://github.com/munimtechnologies/munim-computer-use/blob/a41b6d2/macos/Sources/main.swift) post focus records rather than calling the front-process setter, but its keyboard focus loan deliberately waits for idle and restores focus afterward. Neither is evidence that a native accepted drop can be made non-activating. We did not use a focus loan.

The AX arm samples the two apps' reported focused-window IDs at start, motion, release posting, source end, and before/after the next click. These are per-app reports, not WindowServer key-window IDs. The SkyLight export scan found a key-focus **process** getter but no verified window getter on 25G83; no guessed ABI was called. The Chromium trace independently records AppKit key-window/active notifications. Stock TextEdit has no in-process instrumentation.

| A: TextEdit, B destination | AX focus reads | Exact drop | A frontmost before next down | Next down reaches A PID tap | A caret moves on next click |
|---|---|---:|---:|---:|---:|
| Second TextEdit document, same PID | Off | 3/3 | 3/3 | 3/3 | 3/3 |
| Second TextEdit document, same PID | On | 3/3 | 3/3 | 3/3 | 3/3 |
| Chrome, different PID | Off (reused above) | 3/3 | 0/3 | 3/3 | 0/3 |
| Chrome, different PID | On | 3/3 | 0/3 | 3/3 | 0/3 |

With two TextEdit documents, the AX focus read continued to name A's window even after the exact file path was inserted into B's other document. With Chrome, foreground changed **17–30 ms after** release feed with AX reads enabled, before source-end; TextEdit still named A's document and Chrome still named its own window. The next down reached TextEdit and restored foreground, without moving its caret. Drop and click outcomes were unchanged by AX observations. The later one-character Romaji probe showed the `あ` AX suffix in **3/3** same-PID control runs versus **1/3** with AX reads, and **0/3** cross-PID (both arms); the other runs gave literal `a\n`. That sample does not distinguish observer impact from the unstable baseline. The same-PID result uses no wait for A and no hand-back for **this** destination and early A press; it does not isolate PID from destination behavior or demonstrate preservation of IME, arbitrary press timing, or a non-activating Chrome copy.

Reproduce with the `PHASE27_SHARED_MODES` pair (two disposable TextEdit documents; the human document is raised only during setup in both arms) and the `PHASE27_DROP_MODES` `-ax-` arm, all with `--runs 3`. Raw data: `.work/phase27/{final-stock,final-proxy,focus-stock,drop-stack}.jsonl` and `drop-stack.browser.log`.

```sh
m=compare-proxy-file-chrome-phase27-input-timing-text-human-os-early
PARACHUTE_DROP_TRACE=1 python3 -B run.py --chromium-snapshot 1774315 --trace-chromium-drag \
  --runs 3 --modes "$m-selection-overlap" "$m-reject-selection-overlap" \
  --output .work/phase27/reproduce-stack.jsonl
python3 -B drag_lldb.py --method session-start --runs 3 --modes "$m-selection-overlap" \
  --output .work/phase27/reproduce-proxy.jsonl
```

## Phase 28: input history and release timing

### Ordinary B: keep the logical button separate from shared state

Reuse the Phase 25 synthetic timing cells: A starts about −100, +35, +70 or +205 ms from B's onset, three repetitions each, with A solo as control. B processes its own down/move/up directly in the owned view and does not start CoreDrag. A's initial press and final selection succeeded in Chrome and the final selection succeeded in TextEdit **12/12** per app; Chrome matched the full trajectory **11/12**, TextEdit's first sampled caret **11/12**, and the subsequent human click succeeded **12/12** per app. The Phase 26 six-run solo controls did not reproduce either intermediate discrepancy, but the TextEdit discrepancy preceded arrival of a delayed down, and the Chrome intermediate events were almost simultaneous.

| Metric, re-read from Phase 25 | Chrome | TextEdit |
|---|---:|---:|
| A global button samples agree with the last A event posted, B1 | 132/132 | 130/132 |
| Same, A solo | 33/33 | 33/33 |
| B logically held, but all four shared reads report released | 3/120 | 4/120 |
| Chrome DOM button mask between first in-page down and up | 131/131 (solo 33/33) | Not exposed |

Shared reads are `NSEvent.pressedMouseButtons`, combined-session and HID-system `CGEventSourceButtonState`, and `SLEventSourceButtonState` combined. The seven false releases for B are all in late-A trials; six precede A's down post and the seventh precedes its late arrival. Conversely, they can report A's hold while B is using its private button state. TextEdit's two A-side disagreements were in the same late run: the probes sampled just before the corresponding down and up reached the PID tap. These are reads from the proxy, not hooks in unmodified TextEdit. Matching trajectory does not make a shared button read valid for B.

**Implementation boundary:** Maintain per-actor logical down/up, button ownership and capture owner through release; derive B's next move and release from B's stored location and capture target, not the shared cursor or button query. Maintain per-actor click sequence/count and hover/last-hit tracking through the last consumer of each; the fixture fixes click count and does not establish concurrent native double-click, arbitrary capture, or system tooltip behavior. Preserve A's native last position, tracking and focus rather than overwriting them for B. The B1 measurements protect arrival, accepted selection, release and the tested next click for the tested timing range. They do not prove arbitrary start time across all applications or physical inputs, and do not cover IME.

### Owned IME gate

All four cells used a HID-system-state event source, explicit keyboard type field, and Japanese Kana selected before posting. ANSI used type `40` and keys `3 E Return 4 Return`; JIS used type `42` and first sent `kVK_JIS_Kana` (the shared letter/digit positions have the same virtual keycodes). All **60/60** reported composing-key downs reached the owning view with the expected type, Kana source, key window and first responder. The JIS mode key is not included in that recipient key-down count; on failed JIS runs the view separately recorded a leading space insertion.

| Posting tap | ANSI full marked → commit → next character | JIS full marked → commit → next character |
|---|---:|---:|
| HID | 0/3 | 1/3 |
| Session | 1/3 | 2/3 |

The four successful runs recorded three marked updates and committed `あい`, then `あいう`. This disproves a blanket claim that synthesized keys cannot reach the IME; no route met the **3/3** gate. JIS also sends an extra Kana mode key, so this comparison does not isolate the keyboard type's effect from that key. Stock solo and the B1/B2 IME matrix were not rerun. IME remains undetermined; see the [physical baseline procedure](REAL-MAC-CHECKLIST.md#japanese-ime-physical-baseline-gate). Raw: `.work/phase28/ime.jsonl`; modes `PHASE28_IME`, `--target text --text-widget ime --runs 3`.

### Native DnD: accepted-copy release race

A begins the same early TextEdit selection and B takes the same route to the Chrome file well. The only scheduled change is the time of A's next press (and corresponding release 85 ms later). Time zero is the proxy's logged B release feed, not the completion callback. No A input is held and there is no focus repair. Match the second down by tagged TextEdit PID tap and click location, then compare workspace foreground notifications and AX selection-change notifications/readback. Stock TextEdit's private `mouseDown:` is not instrumented: the caret is positive evidence of an in-app action, but an unchanged selection cannot tell us which private handler ran.

| Scheduled A down (ms) | Observed at TextEdit PID tap (ms from B feed) | Exact Chrome copy | Tap before Chrome foreground notification | TextEdit reactivates after next down | A caret `[4,0]` |
|---:|---:|---:|---:|---:|---:|
| −100 | −100.5 to −93.7 | 3/3 | 3/3 | 0/3 | 0/3 |
| −30 | −31.2 to −20.1 | 3/3 | 3/3 | 0/3 | 0/3 |
| 0 | +1.9 to +6.7 | 3/3 | 3/3 | 0/3 | 1/3 |
| +10 | +8.7 to +25.1 | 3/3 | 2/3 | 1/3 | 2/3 |
| +30 | +32.5 to +44.3 | 3/3 | 0/3 | 3/3 | 0/3 |
| +60 | +59.9 to +71.4 | 3/3 | 0/3 | 3/3 | 0/3 |
| +150 | +153.3 to +164.7 | 3/3 | 0/3 | 3/3 | 0/3 |

Chrome copied and became foreground **21/21**, with foreground notification **3.8–22.7 ms** after the release feed. A's next down reached the TextEdit PID tap **21/21**. All three caret successes had the order **release feed → TextEdit PID tap → Chrome foreground notification → AX reports caret**, with caret notifications **98–110 ms** after the feed while Chrome was still frontmost. Eight other downs that reached the tap before Chrome's foreground notification did not move the caret, including all six pre-release downs. All **10/10** downs that arrived after Chrome's foreground notification yielded TextEdit reactivation but **0/10** caret moves. Consequently neither PID arrival, foreground at the first sample, nor reactivation guarantees acceptance or action. Do not use the measured race as a timing workaround.

**Different-PID passive destination:** The owned AppKit receiver registered for file URLs and returned copy on an exact URL match without becoming key or calling activation at setup or acceptance. It accepted the exact path **3/3** while internally inactive and non-key; TextEdit stayed foreground at every sample and its next down reached the PID tap and moved the caret **3/3**. This rules out a requirement to activate on every cross-PID native copy. It is a destination control at the normal follow-up time, not proof that stock Chrome can accept without activation or that every timing works against the passive receiver. No stock non-Chromium destination was added. Reused Phase 27 controls: a second TextEdit document accepted **3/3** with caret preserved **3/3**; cross-PID Chrome plus post-hoc re-front had exact drops **3/3** and caret **0/3**.

Raw timeline and controls: `.work/phase28/release.jsonl`.

Reproduce:

```sh
p=compare-proxy-file-chrome-phase28-input-timing-text-human-os-early
python3 -B run.py --runs 3 --modes \
  "$p-release-m100-selection-overlap" "$p-release-m30-selection-overlap" \
  "$p-release-p0-selection-overlap" "$p-release-p10-selection-overlap" \
  "$p-release-p30-selection-overlap" "$p-release-p60-selection-overlap" \
  "$p-release-p150-selection-overlap" "$p-passive-ax-selection-overlap" \
  --output .work/phase28/reproduce-release.jsonl
```

## Phase 29: small-motion clicks and the next action

Stock Chrome and TextEdit on the 25G83 VM. A uses the native HID-posting route with synthetic Quartz events; B calls the owned, non-activating proxy view's down, drag and up handlers only. B posts no OS mouse event and creates no OS drag session. Each cell ran three times. Single-click motion was 0/1/2/3/5 Quartz points horizontally; double-click motion was 0/1/2 points during the first press, with the second click at the new point. The nominal down-to-down interval was 180 ms (system setting 500 ms); supplied native click counts were 1, 2 and then 1 for a separate, stationary follow-up click on another word. This tests preservation of the supplied history and app effects, not how physical mouse input generates click counts or a universal drag threshold. Motion and text geometry are specific to these fixtures.

- **Held:** B down before A's first down, B up while A is still down.
- **Inside:** B down and up after A's first down and before A's first up.
- **Between:** B down before A's first down and B up after A's first up, before the second down (double-clicks only).

All B releases fell in the intended posting interval. The log separates A's posts and B's local state, tagged native events at three taps, Chrome DOM counts/buttons/selection/drag/scroll, and TextEdit AX selection range, selected text and first-glyph position (a scroll proxy). Each case includes a reset click, and TextEdit samples before the gesture, during the first press, before and after its release, during and after the second click, and during and after the follow-up.

| A / B condition | A cases | A button edges at PID tap | First click at Chrome DOM | Word selected at second release | Correct caret on next click |
|---|---:|---:|---:|---:|---:|
| Chrome / solo | 24 | 114/114 | 23/24 | 9/9 | 24/24 |
| Chrome / held | 24 | 114/114 | 24/24 | 9/9 | 24/24 |
| Chrome / inside | 24 | 114/114 | 24/24 | 9/9 | 24/24 |
| Chrome / between | 9 | 54/54 | 9/9 | 9/9 | 9/9 |
| TextEdit / solo | 24 | 114/114 | — | 9/9 | 23/24 |
| TextEdit / held | 24 | 114/114 | — | 9/9 | 24/24 |
| TextEdit / inside | 24 | 114/114 | — | 8/9 | 23/24 |
| TextEdit / between | 9 | 54/54 | — | 8/9 | 7/9 |

**Reception.** Each app's PID tap logged all 396 tagged tested down/up edges and 60/60 programmed in-press motion events; there was no extra tagged drag at the follow-up. Click count matched the supplied count at the PID taps. Chrome had 197/198 expected DOM downs and 197/198 ups, with correct buttons and count on the received edges. The one missing pair and `click` occurred in the first solo 0-point case, which also logged a blur before the down and focus afterward. This does not identify which code discarded the click. The timing printouts include cases where multiple received events bunched long after posting; DOM order and coordinates, not HTTP receipt deadlines, were used to match clicks.

**Effect.** A matched Chrome single click left a caret, all double-clicks selected `alpha`, and all follow-up clicks collapsed to the intended caret. There was no Chrome `dragstart` or sampled scroll change. TextEdit selected one character with as little as 1 point of movement even in solo; that is selection-drag behavior of the tested text geometry, not evidence of B turning a click into a drag. Zero-motion singles did not select text. No follow-up was observed to drag or extend selection, but some sampled TextEdit follow-ups left the previous caret or selection in place. No first-glyph movement was sampled.

Comparing the TextEdit AX range at **every** sample against the same-round solo cell, all samples matched in 16/24 held, 13/24 inside, and 3/9 between cases. In 7, 9 and 4 cases respectively the final sampled range matched but at least one earlier sample did not. These are sampled differences, not a count of B-caused behavior. The next-caret misses include one solo and three overlap cases. The overlap misses were all read before the respective next down reached the PID tap (down arrival 209–429 ms after posting); the logs do not prove the eventual caret after dispatch in those cases. One missed word read was likewise 245 ms before its second down reached the PID tap; the other followed a scheduling stall (470 ms between downs and a 0.3 ms second press, versus about 50 ms nominal). TextEdit's private handlers and exact application-observed click count were not instrumented. This does not reproduce the Tiled next-click-as-drag result, and it does not establish full intermediate equivalence or resolve the cause of the VM stalls.

**Shared state.** On the arms with B already locally held, all four shared reads reported released during 33/42 Chrome and 34/42 TextEdit A edges. These are primarily pre-post A down samples, when A itself should be up: the reads describe the shared stream, not B's ownership. The two edges sampled with B held in the between arm were A's first down and first up; the inside arm intentionally has B held only between A edges. Keep B's logical button and click/drag state separate, and qualify A's action using app effects, not PID arrival or a single final screen. IME is still physical-Mac pending; no inter-app DnD or physical tests were rerun.

Raw rows and readback: `.work/phase29/matrix.jsonl` and `.work/phase29/readback.log`. From this directory:

```sh
p=compare-proxy-file-chrome-phase29-timing-
mkdir -p .work/phase29
python3 -B run.py --runs 3 --modes \
  "${p}solo" "${p}held" "${p}inside" "${p}between" \
  "${p}text-human-solo" "${p}text-human-held" "${p}text-human-inside" "${p}text-human-between" \
  --output .work/phase29/reproduce.jsonl
```

## Phase 30: align the TextEdit samples to A's arrivals

Reused all 57 Phase 29 TextEdit overlap cases and added six repetitions of the **unchanged** TextEdit solo arm: nine solo observations per gesture, 72 solo cases total. A callback log from the tagged TextEdit PID tap and the AX probe use the same uptime clock. Match posts to tap events in order by type, click count and location; compare selection ranges at the same prefix of A's down/drag/up arrivals. Reset events and bare moves are not part of that prefix. The PID callback is a receipt observation, not proof that TextEdit has handled the event.

The old AX log timestamps the end of the sample, after the range query and other queries. The previous main-thread probe record is a conservative lower bound on the query time. If the window crosses a tap, its exact arrival prefix is unknown; compare the scheduled sample against the nine solo repeats as a fallback, without treating that comparison as exact alignment.

| Of the 20 original differences with matching final sampled ranges | Cases | Interpretation |
|---|---:|---|
| Timing compatible after alignment | 4 | The mismatched ranges match solo observations at the respective arrival prefixes. The nominal sample compared different prefixes; no different selection sequence is required to explain it. |
| Compatible with nominal solo variability | 12 | The differing ranges were also observed solo at the same scheduled sample, but at least one comparison in each case had an uncertain prefix. This establishes compatibility, not exact event-aligned equivalence. |
| Undetermined | 4 | The AX query window crosses a relevant tap and the differing range was not seen at that scheduled sample in nine solo repeats. |
| Persistent B-only difference established | 0 | The available samples do not establish one; this is not proof of equivalence. |

The unresolved cases are held, trial 2, double 0 pt (first caret); inside, trial 2, double 2 pt (first range and second word; the 470 ms down-to-down and 0.3 ms second hold also departed from the nominal schedule); between, trial 2, double 2 pt (range before first up); and between, trial 3, double 0 pt (first caret). In that last case the baseline caret was also sampled before the first down reached the tap, explaining that particular early reading; the other queries do not pin down the full sequence. As a solo-variance example, the first pressed range for the 2 pt double-click was the intended caret in 7/9 and the reset caret in 2/9, despite 9/9 selecting the word at second release.

**Real-time latency, separate from selection:** Post-to-PID callback time covers down, programmed drag and up, including the next click, but excludes the reset. PID-to-AX times are upper bounds to the first qualifying AX read of the desired state, not timestamps of the AppKit selection change. Across these cohorts the medians of the lower bounds were 0 ms. Missing or straddling reads do not enter the latency summary.

| Condition | Post → PID, median (range), ms | Edges ≥50 ms | Second word: qualifying reads / median upper bound | Next caret: qualifying reads / median upper bound |
|---|---:|---:|---:|---:|
| Solo | 0.6 (0.4–243.0) | 13/396 | 27/27 · 74.8 ms | 69/72 · 92.8 ms |
| Held | 0.6 (0.4–21.4) | 0/132 | 9/9 · 74.6 ms | 24/24 · 91.9 ms |
| Inside | 0.6 (0.1–463.9) | 5/132 | 8/9 · 74.0 ms | 23/24 · 91.9 ms |
| Between | 5.0 (0.5–428.7) | 9/60 | 8/9 · 71.8 ms | 7/9 · 89.3 ms |

The delay tail exists in solo as well as overlap. The larger between-arm tail is descriptive, not attribution: the extra solo runs were later, only three overlap runs per cell exist, and the AX upper bounds mostly reflect the sample schedule. The three overlap next-caret misses logged the old range at 94–98 ms, with the next down's callback only at 209–429 ms. The CGEvent timestamps in those callbacks also follow the AX readings, so a late tap log alone does not account for the ordering. The overlap samples cannot tell what happened after arrival. The lone solo endpoint mismatch logged the wrong range at 92.7 ms with its down callback at 85.6 ms, showing that receipt can also precede a bad sample without B. No new drag was seen in the original follow-up stream. A read after confirmed arrival and before the next reset, with better AX timestamping or an app-side application marker, would discriminate late application from a persistently wrong action.

Reproduction (stock TextEdit, VM; no physical input or integration):

```sh
mkdir -p .work/phase30
python3 -B run.py --runs 6 --modes compare-proxy-file-chrome-phase29-timing-text-human-solo \
  --output .work/phase30/solo.jsonl
python3 -B phase30.py .work/phase29/matrix.jsonl .work/phase30/solo.jsonl
```

## Phase 31: B's second press during A's drag

**Live VM: no release leak observed in either stock app with B routed directly to its owned view or through its AppKit event queue.** Synthetic A uses the usual native HID mouse route; B never warps or posts to HID. Before input, the runner checks the launched Chrome PID, its dedicated profile and fixture arguments, and the fixture callback; the probe checks the matching AX title and owner/window. TextEdit uses the PID returned by a new-instance Launch Services open and checks the disposable document path in that PID's AX window. The virtual display must be active, non-main, unmirrored, and carry the display helper's serial; the B panel must be on it. The A window must be focused and the top layer-zero hit at each posted point. No CDP, settings changes or unrelated Chrome input/termination.

| Per stock app | A solo | B second press: direct view | B second press: AppKit queue |
|---|---:|---:|---:|
| Complete trials (moves present / omitted) | 3 / 3 | 9 / 9 | 9 / 9 |
| A release received at A PID | 6/6 | 18/18 | 18/18 |
| Selection unchanged at idle and after diagnostic button-up move | 6/6 | 18/18 | 18/18 |
| Next down/up received and next caret matched solo | 6/6 | 18/18 | 18/18 |

All 84 scheduled trials completed, three per cell. A's 336 input events per app were received at the intended PID tap; Chrome additionally reported all 336 matching trusted DOM mouse events. No tagged A event was seen at B's PID tap or view. With B active, all 180 B edges per app reached its view; B's next down preceded the post of A's up by 142–376 ms in Chrome and 141–203 ms in TextEdit. All 360 B edge checks sampled an unchanged cursor. Median is not reported here: A release post-to-PID receipt spanned 0.200–0.510 ms in Chrome and 0.199–0.572 ms in TextEdit.

Both apps selected offsets 4–9 before B's next press. With interleaved A drags the released selection was 4–15; with those drags omitted it remained 4–9. The sampled selection remained stable immediately after release, at idle, and after the diagnostic move in every trial; the subsequent caret was 17 in Chrome and 23 in TextEdit. Chrome's trusted DOM release had buttons=0. For TextEdit this establishes PID receipt and sampled AX effect, **not** which private view handler handled release. No delayed change appeared at the sampled checkpoints; sub-sample delays are not ruled out.

Both B routes target an owned proxy window on the virtual display. Three B proxy points are labeled against A's actual selected range (inside it, outside it but inside the window, and outside the window), and the A-space reference and proxy-local delivered point are recorded separately. **The queue arm is normal AppKit dispatch to B's window, not native WindowServer hit-testing at those A-space points.** It cannot rule out the Qt counterexample when returning B to system-wide mouse routing with shared capture. No app instrumentation or post-release recovery counted as a successful trial.

IME: three guarded stock Chrome solo attempts found that a Japanese input source was not already active (0/3 readiness). The no-settings-change rule meant no selection or enablement of a source, no composing key posts, and no overlap arm. IME remains pending; this is not a 0/3 failure of Japanese composition.

Reproduce and score with [OBSERVATION-SCHEMA.md](OBSERVATION-SCHEMA.md). Full local VM traces are `.work/phase31/{live,scored,ime}.jsonl`. [`phase31-evidence.jsonl`](phase31-evidence.jsonl) preserves four scored trials (one overlapping queued trial with and one without moves per app), without connection or target identity values.

### Historical controls and offline counterexamples

| Existing VM evidence | Chrome | TextEdit | What it does not test |
|---|---:|---:|---|
| Phase 25 local overlap: exact A selection on release | 12/12 | 12/12 | B's first local stroke, not a return to ordinary delivery for B's next press. |
| Phase 25: B's handled follow-up logged **after** A's release post | 12/12, +397.2–426.9 ms | 12/12, +399.8–431.7 ms | No B next press during A's held selection; completion timestamp is not B's down timestamp. In the implementation the B follow-up's down/up are called consecutively after both gestures finish. |
| Phase 29: A release after small-motion click at PID tap | Covered | Covered | Not an established A selection drag with interleaved B follow-up; TextEdit PID arrival alone does not establish in-view release. |

Phase 25's Chrome DOM matched the full A drag in 11/12 local overlap cases; the remaining missing move reached the PID tap. Neither that case nor Phase 30's delayed next-click samples establish misdelivery to B or a stale A capture. Historical sampling did not deliberately probe idle and a new button-up move before resetting A's caret.

**Offline counterexamples for ② (not platform observations):** The deterministic matrix has 2 solo references, 6 local overlap controls, and 6 injected shared-capture faults, crossing three B next-press regions with A move versus release-only. In 6/6 local controls A kept its delivery and the post-release move did not extend selection. In all 6 injected faults the A up went to B, A's capture remained latched at idle, the post-release move extended selection, and the final click still matched solo. The three injected move cases also routed A's interleaved move to B; the three release-only cases demonstrate why checking only motion or the final click misses the leak. No claim about geometry dependence or macOS capture is derived from the model.

The remaining discriminator is B's second press through actual system-wide delivery at the intended positions without borrowing A's cursor. Preserve the same release/idle/movement checks before the next click can clear stale capture.

## Still open

- Finder's in-app drag events, TextEdit's incoming-drop callbacks, TextEdit hover, selection auto-scroll beyond the edge, desktop/window switches, IME, and native tooltip visibility. Native thumb tests and Chrome's explicit DOM pointer capture are distinct tests, not proof of arbitrary OS capture.
- The debugger is no longer required, but compatibility beyond build 25G83, distribution signing, reliable Finder copies, and destination callbacks in stock TextEdit/Finder remain unverified.
- On a real Mac: actual stock Skydive, stop/intervention, physical mouse/trackpad state and acceleration, momentum, display seams/scale, frame-level cursor visibility and real-time event collisions. Use [REAL-MAC-CHECKLIST.md](REAL-MAC-CHECKLIST.md). No visual or physical verification in this phase.
