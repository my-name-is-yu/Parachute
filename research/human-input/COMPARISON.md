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

## Still open

- Finder → Chrome and Finder → TextEdit with synthetic files; AI-initiated cross-app DnD in either arm; continuous event readback in TextEdit/Finder and TextEdit as the human text-selection/hover/capture target. None of those cells is scored.
- Native scrollbar and selection auto-scroll beyond the edge, desktop/window switches, IME, and native tooltip visibility. The Chrome capture fixture is explicit DOM pointer capture outside the window, not a scrollbar or OS capture substitute.
- On a real Mac: actual stock Skydive, stop/intervention, physical mouse/trackpad state and acceleration, momentum, display seams/scale, frame-level cursor visibility and real-time event collisions. Use [REAL-MAC-CHECKLIST.md](REAL-MAC-CHECKLIST.md). No visual or physical verification in this phase.
