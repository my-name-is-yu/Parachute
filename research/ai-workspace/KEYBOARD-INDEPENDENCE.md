# Keyboard arbitration and minimized-window re-show

## Keyboard test conditions

The VM runs disposable Chrome A and separate-process Chrome B in the same GUI session. B is on the extended virtual display. The retry gate requires fresh marked `か` in A and sampled AX focus before sending anything. The human sender adds twelve alternating K/A downs (with paired ups), still in Japanese input. The AI sender interleaves five paired operations: ⌘L, physical X, a Japanese Unicode-string event (`日本語`), physical Y, and Return. These are synthetic fixture events, not stock Skydive traffic.

The taps record the known test source PID and sequence tags at HID, session and annotated. In the filter arm, the earliest observed tap writes a validated key payload to a private pipe and returns NULL on both down and up; only down enqueues work. The non-key proxy panel consumes the queue in order. Its allowlist maps ⌘L to selecting the workspace's owned editor (no browser omnibox focus), text to one B editor, and Return to AXPress on the fixture submit button. The text comparison arms use whole-value replacement, AXSelectedText insertion, or a separate-PID raw repost. It is not a general key translator or a virtual Japanese input method.

The experiment distinguishes OS focus, DOM key order, marked text ending before the intentional last Return, exact B value, submit action, and per-operation ingress-to-AX/readback latency. A return status, tap observation or submitted raw post is not proof of a DOM mutation.

## Keyboard findings

**Measured baseline:** With no filter, all five additional AI downs appeared in A's page for both HID and session posts (17 total instead of 12 in both original human-only controls). B's page saw none. AI Return ended A's marked text before the intentional Return. Unfiltered PID posts addressed separate Chrome B: the five downs were seen first at annotated, not HID or session. Chrome B became frontmost, A blurred and ended composition, and A received only two and one human downs before the shift; B's page did not receive the scripted downs. The experiment did not instrument Chrome's omnibox controller; it does not show exactly which internal handler took each PID event.

**Measured filter:** HID + pipe + AXValue delivered the five proxy actions in order in both trials. B's DOM readback progressed from `x` to `x日本語` to `x日本語y`, then submitted once through AXPress. Neither B page nor A received the AI downs as raw keys. A received 12/12 alternating composing downs and committed `かかかかかかか` at the intentional Return, not before. The new human-only control matched that on one trial; the other had 15 downs and a different commit, with only five human downs observed by the finite HID tap window. That noisy repeat does not identify which layer duplicated or delayed those downs.

Session + pipe + AXSelectedText also preserved all 12 A downs and the final commit in both trials. Chrome returned success to the AX setter, but both AX and DOM readback stayed empty; the semantic submit ran on the empty field. Treat AXSelectedText as unproven here, not as a fallback after a successful API status.

**Measured PID ingress:** An annotated active tap intercepted all five original PID downs in each trial. The pipe + AXValue then matched the HID/AXValue result: exact text, one semantic submit, and A's 12/12 composing downs and intentional commit in both trials. Across the four AXValue trials (20 operations), tap ingress through AX readback was **0.658 ms median / 0.984 ms max**. This excludes sender-to-tap and page confirmation. Some immediate AX reads still reported the previous value; the subsequent page samples verified the ordered changes.

**Measured PID egress:** After HID filtering, plain X/Y and the Unicode payload were reposted to separate-process B without raw shortcuts. The tagged reposts appeared at annotated in both trials, but B received no page downs and had no value change. A preserved all twelve composing downs. Semantic AXPress remained an independent operation and submitted the empty fixture field. A production submit contingent on text mutation must fail closed on missing or stale readback; this fixture deliberately tested submit independently.

See [per-trial keyboard evidence](evidence/keyboard-independence.jsonl) for DOM key order, tag counts, stage order and readbacks. Callback timestamps across separate listen-only taps are not a total processing order; the HID active tap and the proxy's serialized sequence establish the tested ordering.

**Inference:** Targeted delivery permission and recipient focus are different: a PID argument does not provide a private native keyboard focus or IME. HID/session posts can contaminate A *before the proxy participates*; a stock client mechanism that bypasses the chosen tap cannot be protected by the keyboard pipe, and a HID-only filter cannot intercept the observed PID posts. ⌘L/Return worked as fixture-specific semantic actions, not as raw shortcuts routed to arbitrary B UI.

**Unverified:** Secure Event Input, hardware-origin overlap, arbitrary modifier-only flows, production Chrome's own editor/IME, injected or otherwise unobserved paths, stock clients, and native per-workspace marked text. A tap that never sees an event cannot drop or recover it; the observed bypass is proven only for the earlier taps on session and PID routes, not for unobserved private routes.

## Re-showing key-history B without AX unminimize

**Conditions:** Same-process Chrome A/B; B had previously been key. After the retry gate verified fresh marked `か` in A, minimize B and change its AX position. Dispatch the tested operation only if AX still reports B minimized, B belongs to V's Space, and A has not lost focus or composition during setup. Compare the operation's WindowServer log interval and read back both window systems independently.

**Facts:**

| Operation | Result after parking | A and key/main appearance |
| --- | --- | --- |
| `SLSOrderWindow(…, 1, 0)` | **2/2** returned `1000`; B stayed minimized and absent from the on-screen list on V. | No active key/main requests or early end observed in either. A retained sampled focus; the final Return commit was confirmed in **1/2**. |
| `SLSSetWindowLevel(…, floating)` | **2/2** returned `0`, but B stayed minimized and absent from the on-screen list on V. No WindowServer layer was available for B at readback. | No active key/main requests or early end observed; A retained sampled focus and committed `か` on Return in **2/2**. |
| Dock minimized-window AX item | **2** IME-gated lookups found no matching minimized item. No AXPress dispatched; B stayed minimized on V. | No active key/main requests or early end observed; A retained sampled focus. These runs did not verify the final Return commit. |
| Dock Chrome window menu → AXPress on B | **2/2** opened and pressed the matching item successfully. B left the minimized state, was listed on-screen, and retained V's Space membership. | **2/2** logged active key and main appearance requests for B; A blurred, ended composition, and lost sampled focus although Chrome's front PID was unchanged. One trial then logged appearance resignation. |

The Dock menu arm re-showed B without an AXMinimized write by the probe. B's WindowServer frame at immediate readback was a transition-sized physical-side rectangle in one trial and unavailable in the other; AX still reported the parked position. This is not a measurement of the final rendered frame. See [per-trial re-show evidence](evidence/placement-reshow.jsonl).

**Inference:** An order or level call is not equivalent to restoring this minimized window. The absence of a focus disruption in a trial that did not restore B is not evidence for a focus-safe restore. The Dock window menu is an alternate user-facing restore path, but on this fixture it did not avoid the appearance requests or the IME break. Its internal restore mechanism was not traced.

**Unverified:** Whether the level change took effect on the hidden window; other private AppKit/SkyLight order-in entry points; long-running visual capture of a restored B.

## Reproduction

Run on the research VM only (measured on macOS 26.6.2, build 25G83), with Input Monitoring and Accessibility granted. The local runners and raw logs are in `~/.devin-files/parachute-virtual-windows/`. From the repo root, use the prebuilt virtual-display and IME fixtures and run the two loops sequentially:

```sh
out="$HOME/.devin-files/parachute-virtual-windows"
swiftc -O -parse-as-library research/ai-workspace/evidence/KeyboardArbiter.swift -o "$out/keyboard-arbiter-final"
python3 -B "$out/keyboard-loop.py" human:none hid:none session:none pid:none hid:value session:selected pid:value hid:pid
swiftc -O research/ai-workspace/evidence/PlacementSteps.swift -o "$out/placement-reshow"
python3 -B "$out/placement-reshow.py" order-in float dock-restore dock-menu
research/ai-workspace/.work/input-source restore com.apple.keylayout.ABC 0 0
```
