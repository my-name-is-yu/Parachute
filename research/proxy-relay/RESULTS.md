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

**Unmodified external client:** the separate regular owner's picker behavior and a stock round trip through this relay remain open. Dock and Cmd-Tab listing were not measured in the VM.

**Parachute internal API:** the AX-enabled control discovered proxy and direct B by app/window title, located the fixture button, and captured the counter marker flipping red/blue after AXPress (3/3 each). The AX frame was contained in the CG window and the button crop had the expected nonblank drawing; the hit element matched 3/3 on proxy, 1/3 direct B. AXPress → DOM receipt p50 was 7.4 ms proxy (6.9–8.4) vs 2.3 ms direct (2.2–2.3). This control uses the old accessible proxy and does not establish a pixel-only or stock-client operation.

## Reproduction

`make` builds and ad-hoc signs the helper. [REAL-MAC.md](REAL-MAC.md) is the handoff for stock-client tests. VM artifacts are in ignored `.work/`; `summarize.py` reads per-trial JSON. For automated Chrome trials build the existing takeover executable (`bash ../concurrent-window-control/takeover.sh --help`) and, for the mouse matrix, the AX diagnostic client (`bash ../proxy-window/build.sh`) first. Keep experimental runs sequential in one GUI session:

```sh
python3 run.py .work/pixels pixels --draft-only --variants bridge regular-bridge --routes pid session
python3 run.py .work/listing listing --draft-only --reuse-chrome --variants baseline regular-baseline prohibited-baseline
python3 run.py .work/discovery discovery --draft-only --reuse-chrome
python3 run.py .work/activation activation --draft-only --reuse-chrome
python3 run.py .work/mouse mouse --draft-only --reuse-chrome --variants fixture baseline bridge
```

**Biggest open problem:** make the **unmodified external client's** actual discovery and posting route work without owner activation or a cursor move. A regular helper can complete the VM sequence without activating, but cannot force an activating client to leave A alone. Regular-owner testing on stock Skydive/Codex is the next step.
