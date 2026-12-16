# Compatibility: first isolated VM batch

macOS 26.6.2 (25G83), Apple Swift 6.3.3. One checked trial per row below unless noted. Logs: local ignored `.work/checked.jsonl`, `.work/checked/*-ax.json` and `.work/checked/*.jsonl`; this matrix is the portable record. Earlier development runs are distinct controls, not counted as repetitions of the final harness.

**H**: synthetic AppKit A retained front/key/first-responder state and marked `か` in fixture samples, with no loss or unmark callback. This uses NSTextView's marked-text API, not an actual Japanese input source or timed hardware input. When the broker dispatched an operation, its Quartz cursor samples did not differ. “No dispatch” means broker cursor monitoring was not exercised. The renderer and owned-view probes did not independently sample the cursor. No system settings changed during trials. Broker AX needs Accessibility permission; Screen Recording was available for harness window discovery and pixel capture. The owned-view lane and consenting synthetic page lane need neither permission for the operation itself.

| Target / requested effect | Route / actual result | Human side | Success condition, boundary and portability |
|---|---|---|---|
| AppKit fixture B, count via name | AXPress 0; Counter AX 0→1, exactly one target callback, screenshot byte change with stable idle baseline; UUID replay refused | H; no sampled focus/cursor delta | Same PID as A; transferable semantic capability. |
| AppKit B, count via coordinate | Scoped semantic AXPress 0; callback to 2; no caller AX postcondition so broker returned unknown; replay refused | H; no sampled delta | Not a raw coordinate injection; matches an exposed button. |
| AppKit B, replace text | AX setter invoked, status 0; logged storage value still `seed`; expected value not read back, no model callback | H; no sampled delta | A writable attribute and success code did not predict editing behavior for this fixture. |
| AppKit B, select text | AXSelectedTextRange 0; requested UTF-16 offset 1, length 2 read back against existing `seed` | H; no sampled delta | AX range only; no independent selection model or visible highlight asserted. |
| AppKit B, drag two views | Direct in-process NSEvent/view dispatch, genuine window number. At global held=false, local latch painted, global-held policy did not | H; cursor not sampled on this route | Receiver-owned experiment only. Identical view delivery did not guarantee identical effect. |
| SwiftUI fixture B, count via name and coordinate | Two separate AXPress trials; model reported 1 and 2, only name trial had AX postcondition and pixel verification; each replay refused | H for both; no sampled delta | Same-PID cross-framework button transfer without a SwiftUI branch. |
| SwiftUI B, replace/select text | AXValue reached exact string but no SwiftUI onChange callback observed; selection refused pre-dispatch | H; no sampled delta on replacement | Transport wrote the exposed value; model binding remained unverified. Unsupported selection was not sent. |
| Chrome, fixture Count/input/Canvas | All three refused before dispatch. Initial AX inventory showed toolbar, no WebArea. | H; no dispatch | Normal disposable launch, no enhanced AX write, forced renderer flag or integration requirement. Can't generalize to Chrome windows with WebArea. |
| Chrome Canvas, renderer stroke, move buttons=0 | Both policies received an untrusted move; latch painted, held-bit policy did not | H; page reported unfocused; cursor unmeasured | Explicit synthetic origin endpoint, no AX/Chrome settings. Proves the held state matters for this consumer. |
| Chrome Canvas, renderer stroke, move buttons=1 | Both policies painted on an untrusted move | H; page reported unfocused; cursor unmeasured | Correct renderer-local buttons are sufficient here. Not a trusted gesture, OS pointer path or arbitrary-site capability. |
| Safari, Count via coordinate | AXPress 0 from a point into verified window; DOM counter callback reported 1; broker unknown without caller postcondition | H; no sampled delta | Shares the button route with AppKit and SwiftUI, different renderer. Earlier name-based development trial also produced 1. |
| Safari, edit / Canvas click | AXValue status 0 but no exact AX readback or DOM input observed; Canvas refused before dispatch | H; no sampled delta on edit | Browser DOM gesture path only measured in cooperating Chrome fixture; no arbitrary-Custom-UI claim. |
| Finder, click synthetic file item | Refused before dispatch, no matching approved press route | H; no dispatch | AX inventory available. This is not a result for Finder row selection or an app automation API. |
| TextEdit, replace synthetic document | Exact AX text readback, but observer got human focus notification; broker conservatively scored interference. No sampled focus delta or fixture key/mark loss (10/10 samples). | H, notification discrepancy; no sampled cursor delta | Not a clean success or verified focus steal. Need per-notification reason and independent transient-state control. No file save requested. |

Additional comparisons: stock clients, Chrome same-PID real-IME, and prior private-event ablations are discussed in [SYNTHESIS](SYNTHESIS.md); those conditions were not rerun in this prototype. Electron, slider/scroll broker actions, true physical concurrency, and the held-out evaluation remain pending. Firefox is reserved; it was not installed or tested in this phase.

## Phase 2: operation state and app-provided routes

Same VM; `H n/n` means all sampled human observations met the phase-1 definition. Direct probes do not have the broker's AX focus-notification watcher. Except where stated, cursor was sampled only for broker dispatches and not for Apple Events or Chrome startup trials. No global system, SIP or browser Developer settings changed. Apple Event permission was already granted in this environment (`0`); no permission prompt was requested.

| Target / route | Measured result and failure boundary | Human observations / setup |
|---|---|---|
| Owned AppKit B / direct NSTextView client insertion | `seed` → `雪😀`; B stayed non-key. Cooperative control only, not a custom input method or an unmodified app. | H 8/8, no cursor delta. |
| Owned AppKit B / public PID mouse posting, combined-session source | Source allocated; posting allowed; down/drag/up with tagged window-under-pointer fields, click state and pressure produced no AppKit mouse receipt. No target mutation; session button state after posting was false. Exact rejection location upstream of AppKit is unobserved. | H 12/12; B non-key; no cursor delta. |
| Owned AppKit B / same public sequence, private event source | Source allocated; same lack of mouse receipts and no target mutation. Does not test receiver-held state with delivery proven. | H 12/12; B non-key; no cursor delta. |
| Owned AppKit B / public PID keyboard posting, private event source | Tagged key-down and key-up both arrived at **A's window number**. A's editor logged key-down with marked text present. B stayed non-key and its text stayed `seed`. | A stayed active/key with the same responder, but 0/13 post-dispatch samples retained marked text. No sampled cursor delta. |
| Chrome / Apple Events JavaScript | Error **12**: “Executing JavaScript through AppleScript is turned off. To turn it on, from the menu bar, go to View > Developer > Allow JavaScript from Apple Events.” No page effect. | H 14/14. Setting left off. |
| Safari / Apple Events JavaScript | Error **8**: “You must enable 'Allow JavaScript from Apple Events' in the Developer section of Safari Settings to use 'do JavaScript'.” No page effect. | H 12/12. Setting left off. |
| TextEdit / Apple Events set document text | Set then read exact `Synthetic Apple Event edit` from the document property. Not an independent view/model notification or disk-save check. | H 12/12; no restart; existing Automation permission. |
| Finder / Apple Events rename | Script read back `Renamed.txt`; independent filesystem check found the new name, no old name, and unchanged canary bytes. | H 14/14; no restart; existing Automation permission. |
| Chrome / startup extension canary | Fixture page was ready, but no extension callback and no startup diagnostic about the flag. Loading versus execution failure not localized. Native messaging not tested. | Fresh disposable process/profile; not a continuity trial. |
| Chrome / warm debug flags versus cold startup | Warm same-profile invocation printed `Opening in existing browser session.`, exited 0, left the original process alive and published no endpoint. Cold start with debug flags and a different disposable profile published `DevToolsActivePort`; no CDP operation tested. | H 24/24 warm; cold startup was not a continuity trial. |
| Chrome / forced renderer AX | Name and coordinate clicks incremented DOM model to 1 and 2; stable idle pixels changed after both. Broker click receipts were `unknown` because the requests omitted a broker postcondition. AX text/range readbacks observed; text also produced a trusted DOM input callback. Canvas refused: no matching actionable AX node. | H 16/16, 15/15, 9/9, 11/11 for dispatches; no sampled focus/cursor delta or focus notification. New process and disposable launch profile, no CDP. |
| Electron 45.7.0 / default then app-level AX opt-in | Default tree only unnamed AXButton/AXGroup, so no fixture capabilities. With the fixture's accessibility API enabled: counted 1 and 2 with stable idle pixel control; text/range readback and trusted input callback matched Chrome. Canvas still refused. | H 16/16, 14/14, 10/10, 10/10 for opt-in dispatches; no sampled focus/cursor delta or focus notification. Opt-in was fixture code, not an existing Electron-app capability claim. |
| Firefox 162.0.1 / frozen generic broker | Page reached ready; AX inventory had only unnamed AXButton/AXGroup. Name/text/selection/Canvas refused: `missing capability or ambiguous element`. Coordinate not sent: no semantic anchor. No model callback; observed pixel changes had unstable idle control and show no operation effect. | H 7/7 for name; 1/1 each for text, selection and Canvas refusals. No dispatch/cursor check. Fresh disposable profile, no Firefox-specific broker code. Prior exploratory exposure means not a pristine holdout. |

Unmeasured: private SkyLight/CGS posting, key-window record tricks, explicit per-event held-button synthesis, custom IMK routing, Services or scripting-addition loading, native messaging, `chrome://inspect`, and physical concurrent Japanese IME. The private CGEvent source results are not SkyLight results. See [EXPLORATION](EXPLORATION.md) for the three reference implementations and how their limits compare.

Local evidence: `.work/phase2-tools/{state-readback,automation-checked,automation-mutation,chrome-startup,chrome-ax,electron,electron-ax,firefox-final,native-regression}.jsonl`, plus `.work/phase2-firefox-final/ax.json`. Screenshots were compared by digest, not visually inspected. The broker source was unchanged from phase 1 (SHA-256 `e93d611b4177b535403b300d09808bd5487fd3d10bed9175704116137d589340`).

## Phase 3: final compatibility

One scored trial per phase-3 dispatch row. The selected-text trials replaced UTF-16 range `{1, 2}` of `seed` with `雪😀` and verified the complete splice `s雪😀d` (plus the trailing newline for TextEdit). `H` still means synthetic marked-text continuity, not real simultaneous Japanese IME. Phase-3 raw AX evidence: `.work/phase3-ax.jsonl`. SIP reported enabled.

| Target / route | Outcome | Human side and limits |
|---|---|---|
| AppKit, same-PID text area B / select then `AXSelectedText` | Both steps status 0 and exact AX readback; duplicate mutation refused. | H 15/15 on selection and 10/10 on replacement; no sampled focus/cursor delta or focus notification. Text readback, not a model-hook test. |
| TextEdit / select then `AXSelectedText` | Both status 0 and exact AX readback; no file save requested. | H 11/11 and 10/10; no sampled focus/cursor delta or focus notification. A synthetic document in the background of the human fixture, not two TextEdit documents sharing human key focus. |
| TextEdit / `AXReplaceRangeWithText` | Status 0, expected text not observed; broker classified interference because it received a focus notification. | H 10/10; no sampled focus/cursor delta. A notification is not proof of focus theft. |
| Chrome (force renderer AX) / select then `AXSelectedText` | Selection read back. A deliberately wrong selection precondition was refused without dispatch. Correct replacement returned 0 but neither the expected AX value nor an input callback was observed. | H 11/11 on replacement; no sampled focus/cursor delta or notification; unknown, no retry. |
| Chrome (separate fresh profile) / `AXReplaceRangeWithText` | Advertised; returned 0 but neither expected AX value nor input callback was observed. | H 10/10; no sampled focus/cursor delta or notification; unknown. |
| Safari / select then `AXSelectedText` | Selection read back; replacement returned 0 but neither expected AX value nor an input callback was observed. | H 10/10 on replacement; no sampled focus/cursor delta or notification; unknown. Its parameterized route was enumerated, not dispatched. |
| SwiftUI / AX; Electron / app-level AX; Firefox / generic AX | Prior scored trials still apply: SwiftUI button model changed but AXValue alone didn't prove model editing; Electron opt-in enabled button/edit/range readback; Firefox refused for lack of usable fixture capabilities. | Phase 3 did not rerun Electron or Firefox or measure their selected-text routes. |
| Finder / Apple Events | Prior independent filesystem-verified rename remains the successful scoped mutation. | H 14/14 in phase 2; not a universal GUI or keyboard route. |
| Private SkyLight / phase-3 availability check | Four requested SkyLight-related exports found; exact `CGSPostEventRecord` export not found. | Runtime results from the subsequent owned-fixture run are below. |
| IMK / user-level canary | Register returned 0, filtered list nil, unfiltered list 318 entries and no canary. Could not enable or select an enumerated canary. | Original selected source unchanged. No commit or non-key client test; provisioning failure, deeper cause not verified. |

**Signing observations only:** TextEdit was Apple platform-signed with flags `0x0`; Finder and Safari were platform-signed with `0x2000(library-validation)`; Chrome had `0x12a00(kill,restrict,library-validation,runtime)`; Firefox had `0x10000(runtime)` with `com.apple.security.cs.disable-library-validation=true`; the owned fixture had `0x20002(adhoc,linker-signed)`. None had the inspected DYLD environment allowance. These are static metadata, not runtime conclusions. The absence of the runtime bit in TextEdit does not bypass Apple platform protections, and Firefox's entitlement does not establish an authorized loading mechanism into a running app. No injection was attempted.

## SkyLight dispatch follow-up

| Target / route | Delivery and effect | Human continuity |
|---|---|---|
| A — AppKit B / private PID keyboard | Tagged down/up named B (1016), but A (1015) handled `x`. B stayed non-key with text `seed`. | A stayed active/key with the same responder; mark present on handler entry, then 0/13 samples. No sampled cursor delta. |
| B — AppKit B / single focus record, then private PID keyboard | Focus record returned `0`, but B (1026) stayed non-key. Down/up named B; A (1025) handled `x`. B's text stayed `seed`. | Fixture started and remained active; A stayed key with the same responder. Mark 5/5 before the handler, 0/14 after. No sampled cursor delta. Inactive app scenario unmeasured. |
| C — AppKit B / private PID down/drag/up | B (1047) window number and intended locations at application receipt; `pressedMouseButtons=0` there. No B canvas drag handler or paint, so in-view held state was unmeasured. | A (1046) resigned key on down and B became key. Mark 14/14; no sampled cursor delta. |
| D — TextEdit second document and Chrome second window | Not run: A/B failed to reach B's editor and C failed to reach the drag consumer. | Not measured. |

## Inactive fixture and receiver routing follow-up

| Target / route | Delivery and effect | Continuity |
|---|---|---|
| Inactive AppKit / private key | Tagged B receipt, fixture's formerly key A editor handled `x`; fixture had no key window and B remained `seed`. | Foreground editor H 13/13; fixture inactive. |
| Inactive AppKit / full focus sequence then private key | Four statuses 0; B remained non-key and unchanged; fixture A handled `x`. | Foreground H 25/25; foreground PID unchanged, but target fixture reported local activation. |
| Inactive AppKit / full focus sequence only | Same local activation, no B key transition, no keyboard dispatch. | Foreground H 26/26; foreground PID unchanged. |
| Inactive AppKit / baseline private mouse | B's window hit the canvas, which rejected first mouse; no canvas events or paint. | Foreground H 14/14; fixture inactive. |
| Active AppKit / baseline versus touch subtype 3 | Both hit the canvas, got first-mouse rejection and failed to paint. | A lost key in both; B became key. |
| Active AppKit / accepts first mouse | Canvas handled down/drag/up; local-latch paint with in-handler `pressedMouseButtons=0`. | A lost key; B became key. |
| Active AppKit / accepts first mouse, B cannot become key | Same canvas delivery and paint, B stayed non-key. | A remained key; H 14/14. Receiver-owned window policy only. |
| Active AppKit / tracking loop | Inside accepted mouse-down, the loop dequeued drag and up, so separate drag/up callbacks did not run. | A lost key; B became key. |
| Inactive AppKit / accepts first mouse | Local-latch paint with in-handler `pressedMouseButtons=0`; B stayed non-key. | Foreground H 13/13, fixture stayed inactive. |
| Same-PID Chrome / private key stamped for B | Both private calls made, but only A's DOM saw trusted `x` down/up and input; A changed to `zxseed`, B logged no keys/input. | A's synthetic foreground typing was disturbed. No real IME trial. |

No AppKit arm in this follow-up showed a sampled cursor delta. H denotes observed synthetic marked-text, responder, and key/active continuity in the human editor, not a physical IME trial.

## Final compatibility

| App or framework | Verified route/effect | Boundary |
|---|---|---|
| AppKit / SwiftUI | Scoped AX buttons and text; exact selections; AppKit selected-text splice | AX can succeed without general key delivery; Canvas drag requires receiver support. |
| AppKit routing fixture | Same-app element AX focus established B's responder while A retained key and mark. Private drag painted with first-mouse acceptance and a local latch. | Inactive AXMain moved AX window reports, not actual key or text delivery. For production callers there is no reliable external first-mouse/key-eligibility preflight. |
| TextEdit | AX selected-range splice; pre-authorized document Apple Event; inactive AXMain followed by PID keys changed B to `zxseed\n` in the probe. | No general key guarantee; parameterized range write did not work. |
| Chrome 154 | With renderer AX already enabled: scoped semantic controls and same-profile B whole-field write, with trusted DOM input even without document focus. | No B range splice or omnibox callback; inactive AXMain sent key events to B's document, not text to its editor. No same-window concurrent tab isolation or real IME claim. |
| Safari | AX button effect, selection readback. | Tested AX splice did not change text; Apple Events JavaScript blocked by existing Developer setting. |
| Electron fixture | AX semantic button, whole-text and selection through fixture opt-in. | No generic Canvas route; no claim about unmodified Electron apps. |
| Finder | Pre-authorized window-folder-scoped file-name Apple Event, verified by filesystem identity and byte readback. | Generic AX file click refused. |
| Firefox | Inspected limited AX tree. | No generic mutations submitted; exploratory use preceded evaluation. |
| CotEditor 7.2.1 | Frozen generic broker: 2/8 observed, 6/8 refused. | One fresh third-party native app; not evidence about all cross-platform frameworks. |

### CotEditor fixed operation list

| Request | Result | Evidence |
|---|---|---|
| Click named Find button | Refused | No exact pressable button matching the fixture's selector; other buttons were present. |
| Type committed text | Observed | Whole-field `AXValue` exact readback; duplicate suppressed; H 11/11. |
| Select first four UTF-16 units | Observed | Exact `AXSelectedTextRange` readback; duplicate suppressed; H 11/11. |
| Scroll editor into view | Refused | Editor did not expose `AXScrollToVisible`. Its parent scroll area advertised page-scroll actions not supported by this request. |
| Drag | Refused | No external first-mouse, key eligibility or held-state evidence. |
| Find menu item | Refused | No exact menu item under the target window. No application-menu fallback. |
| Shortcut | Refused | No verified window-scoped route; no foreground sample in this fast refusal, no dispatch. |
| New window | Refused | No verified window-scoped route. |

Except where noted, the refused requests had only 1–4 foreground samples, all with the synthetic mark. No visual effect criterion was required for the two AX text operations.

### Operation-state engine: CotEditor rerun and fresh TextMate

The broker and fixed eight-operation list were unchanged between the two trials. Both inspected the same broker SHA-256, `bd575aeaa4f941555fc4b378496deffeff831f7603383caa1e24ec6465ab17fc`. TextMate 2.0.23 was newly installed via Homebrew cask, with no prior exploration or app-specific code. Its first launch stopped before the window gate on the ordinary macOS first-open confirmation; accepting **Open** was setup, not an evaluated operation.

| Request | CotEditor 7.2.1 rerun | TextMate 2.0.23 fresh |
|---|---|---|
| Click named Find button | Refused; no matching pressable button | Refused; no matching pressable button |
| Type committed text | Observed via `AXValue`; H 13/13; duplicate suppressed | Observed via `AXValue`; H 12/12; duplicate suppressed |
| Select first four UTF-16 units | Observed via `AXSelectedTextRange`; H 10/10; duplicate suppressed | Observed via `AXSelectedTextRange`; H 9/9; duplicate suppressed |
| Scroll editor into view | Refused; editor lacks `AXScrollToVisible` | Refused; editor exposes no AX actions |
| Drag | Refused; no eligible virtualized-state receiver | Same |
| Find menu item | Refused; no matching window-scoped AX menu item | Same |
| Shortcut | Refused; no eligible virtualized-state receiver | Same |
| New window | Refused; no verified window-scoped equivalent | Same |

These are two native editors, not coverage of arbitrary frameworks. Exact readback verifies only the requested semantic result, not native keyboard, gesture or clipboard behavior. Evidence: `.work/state-coteditor{,.jsonl}`, `.work/state-textmate-approved{,.jsonl}`, and first-open screenshot `.work/state-textmate-startup.png`.

### Generic AX routes

The same frozen broker (`99cd6932787d0f1f00c30cf83a27be92d2d02df1b3d1de7d93f84bbeb6798504`) ran 15 requests per app on synthetic documents or a local page. VS Code 1.151.0 was newly installed via Homebrew; its normal first-open gate and `code --new-window` were setup only. The broker has no branches for any of these apps. The fixed selectors are probes, not an exhaustive inventory of everything each provider can do.

**O** = observed effect with no broker interference; **I** = interference, even if the effect happened; **U** = unknown effect after dispatch; **R** = refused before dispatch. All dispatched actions returned AX status `0` except where stated; every dispatched ID replay returned `duplicate`.

| Request | CotEditor | TextMate | VS Code (Electron) | Chrome | Safari |
|---|---|---|---|---|---|
| Click (Find for editors, Count for browsers) | R | R | R | R | I: Count DOM callback incremented to 1; focus notification |
| Context item / separate ShowMenu probe | R / U | R / I (`-25204`) | R / R | I (`-25204`) / R | I / U |
| Scrollbar value | I: read back 0.65 | I: read back 0.65 | R | R | R |
| Scrollbar step / editor into view | R / R | R / R | R / R | R / R | R / I: no viewport effect verified |
| Literal drag | R | R | R | R | R |
| Move / resize | I / I | I / O | I / I | I / I | I / I |
| Find… menu / Cmd-F | R / R | R / R | R / R | R / R | R / R |
| Cmd-N menu mapping | R | R | I: activated; no independent effect oracle for the shortcut | I: activated; no independent effect oracle for the shortcut | U: no independent effect oracle; stayed inactive |
| New Window by exact title | R | R | I: new window, target activated | I: new window, target activated | O: new window; stayed inactive, H 15/15 |
| Replace / select | O / I | I / I | R / R | R / R | I / I |

- Geometry and editor text/selection marked I all had successful effect readback. Both scrollbar writes changed provider-reported position but emitted a foreground AX focus notification. Neither needed a wheel or drag event. No cursor change was sampled.
- Target activation and actual human focus changes were observed in the VS Code and Chrome Cmd-N and New Window arms: the human fixture logged both `resign-key` and `resign-active`. Safari's named New Window command produced a new WindowServer window with neither signal. All geometry and scrollbar dispatches stayed inactive and retained the human mark and responder in the fixture. TextMate resize was clean (H 11/11).
- No context menu item was pressed. The broker did not get a qualifying anchored shown menu and uninterrupted AX signals. None of the five `AXShowMenu` dispatches activated the target. **All five nevertheless logged a foreground `resign-key`**: CotEditor and Safari ShowMenu-only arms (`0`, H 11/11 and 12/12); TextMate ShowMenu-only (`-25204`, H 48/48); Chrome and Safari context-item attempts (`-25204` and `0`, H 49/49 and 11/11). H counts marked samples, not continuous focus; here the event log disproves continuity even where the broker returned `unknown` with no AX focus notification.
- Refusal reasons: click did not resolve a matching actionable element; context requests lacked a scoped `AXShowMenu` or verified pointer receiver; scrollbar requests lacked a unique area/bar or the requested writable range or step action; Into View lacked the action on the requested editor; literal drag lacked verified first-mouse, key-policy, and receiver-state evidence. Menu requests lacked a unique enabled `AXPress` item matching the title or shortcut metadata. Chrome and VS Code did not resolve the requested editable element/capability. No positive slider/splitter or scrollbar-step target was available in this matrix.

Raw per-operation requests, return status, target activation, foreground samples, and DOM callbacks: `.work/semantic-{CotEditor,TextMate,Code,Google-Chrome,Safari}.jsonl`, with fixture event logs in matching directories. The measurements use synthetic marked text, not physical Japanese IME or visual confirmation.

### Foreground continuity trials

Each row pairs two fresh trials of the same operation: 70 numbered HID-tap Unicode key presses with exact text-storage and destination readback, and a separate run with a synthetic AppKit mark and no typing. Keeping them separate prevents the diagnostic keys from committing the diagnostic composition. The typing arm stops posting on a change of foreground PID: blocked slots are not proof of keys arriving at the other app. AX notifications are collected by an independent observer; the human fixture logs actual key/active notifications, original responder identity and marked state on an 8 ms timer. Times share the system uptime clock, with actual sample gaps in the raw logs.

| Intervention | Foreground AX notifications (typing / mark) | Human role change | Numbered typing outcome | Synthetic mark lost |
|---|---:|---|---|---|
| No action | 0 / 0 | None | 70/70 at original editor | No |
| Post an AX focus notification only | 1 / 1 | None | 70/70 at original editor | No |
| Call `resignKey()` on the human window without choosing another receiver | 0 / 0 | Key flag cleared; responder and foreground unchanged | 70/70 at original editor | No |
| Install a different responder in the same key window | 1 / 1 | Responder changed; key and foreground unchanged | 10 original, 60 at alternate responder | No |
| Make B key in the same app | 2 / 2 | B became key; original window's responder and foreground unchanged | 10 original, 60 at B | No |
| CotEditor scrollbar value | 0 / 0 | None; scrollbar value read back | 70/70 at original editor | No |
| Safari New Window | 0 / 0 | None; WindowServer reported new window | 70/70 at original editor | No |
| Safari editor AXShowMenu | 0 / 0 | Human lost key; foreground and original responder unchanged | 12 original; 58 posted but not committed at original editor by deadline | No |
| Chrome New Window | 0 / 0 | Chrome became foreground; human resigned key and active | 22 original; 48 blocked by foreground gate | No |

These interventions separate signals from causes. A notification alone did not move input. An explicit local key resignation alone did not redirect input. Under a held foreground PID, switching only the original window's responder moved the first subsequent commit to that other responder, and making B key moved the first subsequent commit to B. In the Safari menu run, the human resigned key 69 ms into the request, with no foreground AX notification or sampled desktop app change. Input stopped reaching the original editor although its responder identity remained unchanged. The local resignation control disproves “key resignation by itself explains the lost commits”; the internal consumer of the missing input is unverified. Chrome's frontmost PID changed at 278 ms, followed by human key loss at 287 ms and the first suppressed key at 291 ms. These numbers are relative to request start and are not bounds on app latency. Preserving the synthetic mark was compatible with all these failures.

The broker thresholds and routes were unchanged. CotEditor's earlier focus notification did not recur in these two runs; the manufactured control shows a notification by itself is insufficient to break input. The user account's enabled sources listed ABC but not Kotoeri, so no input source was enabled or switched. Real IME continuity and the destination of the Safari missing presses remain unverified. Raw traces: `.work/continuity-final.jsonl` and `.work/continuity-final/*.{fixture,stream}`.

The same frozen broker moved a synthetic image window in previously untouched Preview twice with exact WindowServer readback and no observed activation, focus change, or AX focus notification. In the typing arm 70/70 presses committed to the original editor; in the mark arm the synthetic composition stayed marked. Literal drag refused before dispatch in both arms with the first-mouse, key-policy and receiver-state reason. This is a result-only geometry route, not verification of native drag. Raw traces: `.work/preview-holdout.jsonl` and `.work/preview-holdout/*.{fixture,stream}`.

## Cross-app capture and predictive holdouts

The background owned receiver exposed an `AXShowMenu` context action and an ordinary `NSPopUpButton`. A separate AppKit editor stayed frontmost. Listen-only CG taps at HID, session, and annotated session saw **70/70 tagged keyDowns at each stage in all three arms**. Stages 1/2 carried the original human PID for the missing serials; stage 3 carried the background receiver PID. The receiver then dequeued those exact serials in `NSEventTrackingRunLoopMode` (not ordinary `NSApplication.sendEvent`), and the menu's highlight callback read matching tagged current events. Original commits resumed after menu close.

| Arm | Original commits | Missing serials dequeued in target tracking | Matching menu callback serials | Foreground changed / human key resignations |
|---|---:|---:|---:|---|
| Idle | 70/70 | 0 | 0 | No / 0 |
| Context menu | 35/70 | 35/35 | 25 | No / 1 |
| Popup button | 36/70 | 34/34 | 25 | No / 1 |

This establishes cross-app menu capture in the owned reproducer. A fresh Safari run with the same AXShowMenu action committed **13/70** characters. All **57/57** noncommitting serials were addressed to the foreground fixture at HID/session and to Safari's PID at annotated session; the original editor stayed frontmost. This measures the redirected process on the replay, not Safari's internal handler or a retroactive trace of the original 58. The underlying WindowServer/Carbon implementation was not instrumented. The no-menu control delivered all keys, and the panel comparison below disproves the blanket claim that all modal interactions grab the foreground keyboard. Safari traces: `.work/capture-safari*`.

Predicted before dispatch and scored only when the effect was independently observed:

| Previously untested app | Route and prediction | Observed |
|---|---|---|
| Calculator | Window geometry, no routing mutation required; continuous typing | Exact AXPosition readback; 70/70 |
| Script Editor | Window geometry, no routing mutation required; continuous typing | Exact AXPosition readback; 70/70 |
| Script Editor | Direct File → Open…; target-local dialog, no cross-app capture predicted | New on-screen Open panel; 70/70, no foreground change or human key resignation |

Accuracy: **3/3 scorable trials across 2 apps**. All three predicted continuity; these trials do not estimate sensitivity to interference on unknown apps. An initial Print… request was refused before dispatch and excluded. The positive capture cases were owned fixtures. No real Japanese composition or visual operation effects were checked. Evidence: `.work/capture-owned*` and `.work/capture-holdout-open*`.

## Inactive presentation follow-up

| Receiver and trigger | New on-screen normal window | Foreground editor commits | Result |
|---|---:|---:|---|
| Chrome, Apple Events `make new window` (permission preflight 0) | 1 | 17/70 | Chrome took foreground; 53 sends gated |
| Chrome, NSWorkspace open URL, `activates=false` | 0 | 12/70 | Chrome took foreground; 58 sends gated |
| Chrome, `open -g` local URL | 0 | 12/70 | Chrome took foreground; 58 sends gated |
| VS Code, NSWorkspace open file, `activates=false` | 0 | 70/70 | No foreground change |
| VS Code, `open -g` local file | 0 | 70/70 | No foreground change |

Both Chrome launcher arms showed the unique page title in an existing window; neither VS Code arm showed a matching document title. IDs were measured after the typing interval, not a census of off-screen windows. No Dock or Services trigger was run. Evidence: `.work/capture-presentation-final*`.

## Two-direction prediction and capture avoidance

| Previously untouched app | Prediction | Independent effect | Foreground typing | Score |
|---|---|---|---:|---|
| Grapher | Geometry preserves routing | Exact AXPosition readback | 70/70 | TN |
| Font Book | Geometry preserves routing | Exact AXPosition readback | 70/70 | TN |
| Grapher | Opening its Dock menu captures typing | 9 AX menu children; no selected command | 51/70 | TP |
| Font Book | Opening its Dock menu captures typing | 9 AX menu children; no selected command | 52/70 | TP |

Interference precision **2/2**, recall **2/2** (TP 2, TN 2, FP 0, FN 0), with two unscorable in-app `AXShowMenu` arms: both returned 0 but neither produced an independently verified menu. Both committed 70/70; the Grapher attempt did record a human key resignation. The scorable positive arms share the same Dock implementation, so this is not a generalization to unrelated popup implementations. In both Dock-only arms the missing serials were addressed to DockHelper at annotated session, with no foreground PID change. Raw traces: `.work/prediction2-final*`; the bounded repeat reproduced the scores (`.work/prediction2-bounded*`).

Closed-popup probes tested Safari's HTML select and Grapher's menu button. Neither exposed writable `AXValue`/`AXSelectedChildren` or a reachable, pressable closed option. All six capability-gated requests sent no mutation and preserved 70/70 commits; Safari stayed at Alpha and emitted no change event. Grapher's separate closed application-menu New Equation command did add a row (1 → 2), with 70/70 commits, no human key loss and no target activation. The Safari direct New Window repeat refused on ambiguous window geometry; the prior successful direct-menu run is separate. No closed-popup type-ahead was sent because it would borrow key routing. Raw traces: `.work/popup2*`.

### Dock and Services window creation

| Receiver | Dock menu → New Window | Original | Missing while posted | Gated after foreground change |
|---|---|---:|---:|---:|
| Chrome | One new normal window; took foreground | 16 | 11 | 43 |
| VS Code | One new normal window; took foreground | 14 | 2 | 54 |
| Safari | One new normal window; took foreground | 17 | 2 | 51 |

All 15 missing posted serials were addressed to DockHelper at annotated session. AX access to a Dock command is not menu-free and does not force an inactive receiver presentation path. Services was an eligibility test, not a dispatch: Chrome and VS Code declared no `NSServices` in their bundles; Safari declared search and Reading List, neither a New Window service. No matching creation command appeared in the inspected Services lists (Chrome's AX Services subtree was not resolved), so no unrelated service was invoked. Raw traces: `.work/dock2*`.

## Coordinate-only holdouts: Chess and Krita

Unmodified Chess (AppKit/Metal, ad-hoc, no hardened-runtime flag) and Krita 5.3.5 (Qt Cocoa 5.15.7, hardened runtime) used identical window-local paths in the corresponding inactive targeted and foreground native arms. No AX or CDP dispatch was used. Chess used a disposable game; Krita used disposable blank canvases. Setup activation was outside observation.

| Target / gesture | Foreground HID control | Inactive window-local SkyLight | Targeted foreground comparison |
|---|---|---|---|
| Chess hover | No independently visible hover effect | Unscorable, not a failure | Not run |
| Chess drag | Lifted a pawn and changed side to move on release | Executed probe, failed effect: board unchanged | Not run |
| Krita hover | Brush outline at final waypoint | Executed probe, failed effect: no outline there | Outline at final waypoint |
| Krita multi-turn brush drag | Drew a curved black stroke | Executed probe, failed effect: canvas unchanged | Curved stroke on a fresh canvas |

“Executed” means the probe called the posting API for the full sequence, not that the app acknowledged delivery. A missing-window control refused without posting. Each of the four initial inactive typing arms committed **70/70** characters to the original editor, without observed foreground/key/responder loss, AX focus notifications, cursor displacement or shared left-button holds. Separate inactive drag runs kept synthetic marked text in all recorded human samples (Chess **208/208**, Krita **235/235**, including baseline). No actual human-side input loss or notification-only case was observed. Native foreground controls moved the cursor and native drags set shared left held; targeted foreground Krita did neither. Simultaneous physical mouse input and physical Japanese IME were not tested.

**0/3** inactive gestures reproduced the effect among those with positive native controls. This is a route result, not classifier accuracy: framework information suggested gates but did not justify a binary prediction for either inactive app. Krita's foreground comparison rules out a universal requirement for shared held state or moving the physical pointer to the gesture waypoint, but does not isolate physical inside-state, key status or first-mouse. Evidence: `.work/{chess,krita}-coordinate/*-{before,during,after}.png` and the corresponding `*.fixture` and `*.stream` traces. The final harness was also smoke-tested against an unavailable window and inactive Krita hover.

## Owned AppKit admission matrix and stock follow-up

An external sender posted one window-local move and a down/drag/up at identical coordinates for each owned arm. Pre-dispatch receiver state matched the requested activation, key and inside/outside conditions in all 13 arms. No layer-zero window above the target covered the parked point in the inside arms, according to WindowServer window bounds; this is not an internal hit-test trace. The core matched comparisons were:

| Comparison | View effect |
|---|---|
| Inactive, non-key, always-active area, physical pointer outside; first mouse accepted vs rejected | Accept: down/drag/up, drag showed local held and shared released. Reject: AppKit asked and got false; no view down, drag or up. Neither got a view move. |
| Same outside-pointer settings; inactive → active/non-key → active/key | No view move in any arm. All accepted drags. The active/non-key window became key after down; the hover was measured before that transition. |
| Outside baseline vs receiver-local synthetic enter before the move and exit after release | The inside latch changed, but `sendEvent` saw a move that still did not reach the view. Drag callbacks were unchanged. |
| Inactive, non-key, uncovered physical pointer inside; always-active vs active-in-app | Always-active: native enter and targeted view move. Active-in-app: neither. Both accepted the drag. |
| Active/non-key and pointer inside; always-active vs active-in-app vs active-in-key-window | First two routed the move. Key-only did not route the move before down; it delivered an enter after down made the window key. |
| Active/key and pointer inside; always-active vs active-in-key-window | Both delivered enter, move and drag. |

The six inactive owned arms retained the human fixture's key/responder state and synthetic mark in **143/143** samples between first receiver receipt and final observation. These arms did not stream typing. The physical pointer was moved before the measured sequence, not as a proposed user-safe route.

In unmodified Krita, parking the physical cursor geometrically inside before dispatch still yielded no brush outline at the requested waypoint or painted stroke. In Chess, parking inside the window bounds likewise did not yield a visible lift or move; the matched HID control lifted a different pawn from the previous round and advanced the turn. The parked points test inside geometry, not ownership by the stock tracking views. Qt's source makes an activation-scoped tracking gate plausible for Krita hover; it does not establish which stock callback rejected drag. No Chess callback was instrumented.

For the fresh unmodified Maps holdout (AppKit/MapKit/VectorKit), we predicted no background pan before running the trial, with a positive foreground HID control. Identical drag waypoints left the observed map framing unchanged in the inactive arm and visibly panned it in the control. This is **1/1** scorable prediction for one gesture, not proof that Apple's private receiver uses the same gate. The four stock targeted sequences all completed posting but failed the visual effect; each committed **70/70** foreground characters, with no observed AX notification, key resignation or foreground loss. No notification-only or actual input-loss case occurred. No refusal occurred in the stock follow-up; a refusal would be classified as not executed, not as an effect failure. Physical mouse concurrency and physical Japanese IME were not exercised.

Raw evidence: `.work/tracking-uncovered/*.target`, `.work/tracking-uncovered.jsonl`, and `.work/{krita,chess,maps}-gate/*-{before,during,after}.png` with their corresponding `*-gate-*.jsonl` summaries.

## Receiver-local focus records

With the real pointer already inside the owned drawing view, the full four-record sequence made the receiver active and its target key without changing the frontmost PID. The unprimed controls received no view move/down/drag/up; both primed tracking scopes received all four callbacks despite `acceptsFirstMouse=false`. The receiver emitted active/key notifications but the human fixture kept key/responder state, had no AX focus notification, and received **70/70** ordered characters in each typing arm. All 70 annotated key-down destinations in the full app-scoped arm were the human PID. The separate synthetic composition arm preserved **242/242** recorded marked/responder samples, including baseline.

Across **14** proper subsequences in the original order, `focus` (kind `0x0D`, subtype `1`) alone flipped `isActive` but left the target non-key before coordinate dispatch. Adding `key1` made the target key before the gesture. Neither `defocus`, `key1`, nor `key2` alone opened either gate. With `focus` alone, the later coordinate down could still make the target key. All 14 typing arms preserved **70/70**. The guarded HID click to the human fixture refused before posting; persistence after a human click remains untested.

The stock trials issued the four record kinds to the same target window (the owned arm uses an alternate window for `defocus`).

| Unmodified receiver | Coordinate effect after priming |
|---|---|
| Krita | Brush outline at the hover waypoint; a second multi-turn path added a visible stroke on clear canvas |
| Chess | No pawn lift, board or turn change; capture frames byte-identical |
| Maps | Geographic landmarks moved between primed and after frames |
| Freeform | Rectangle moved after priming; priming alone left it in place |

Every completed stock gesture preserved **70/70** foreground characters with no observed foreground switch, human key/responder loss, or AX focus notification. The stock images and posting logs do not directly read the apps' private active/key flags. Chess was executed without effect; a Maps attempt with a stale window title was refused before dispatch, distinct from the completed Maps pan. For fresh Freeform we predicted before dispatch that the unprimed route would leave the rectangle in place, and that priming would allow it to move if activation/key was its only missing gate. The unprimed route completed without moving it; the primed route moved it, and the foreground HID comparison moved it back. This is one scoped comparison, not a predictive success rate for arbitrary apps. No simultaneous physical mouse or physical Japanese IME was tested.

## Frozen coordinate broker holdouts

Predictions registered before gesture dispatch:

| Fresh application | Gesture and prediction |
|---|---|
| Inkscape (GTK canvas) | A selected rectangle should translate under the normal Select-tool drag. Predict a visible translation under the minimal priming route if the GTK canvas consumes the addressed press and maintains its own drag latch. |
| Blender (custom-drawn viewport) | A drag on the selected cube's move gizmo should translate the cube. Predict a completed post without equivalent translation if the transform path needs its own pointer/capture state beyond event coordinates and local key admission. |

Both predictions require an unobstructed pointer already over the target window, a stable primed baseline, matched foreground HID controls on disposable assets, and foreground typing as a separate continuity oracle. A refusal is unscorable as a prediction about the receiver's gesture behavior.

| Application | Frozen broker | Independent foreground HID comparison |
|---|---|---|
| Inkscape 1.4.4 | Two focus records, zero gesture events: primed-only frames were not stable (or unavailable), so no drag was sent. The rectangle remained at X=115. Not scorable. | The same coordinate path changed X from 115 to 153.045. |
| Blender 5.3.1 | Two focus records and seven gesture events. Pixel change passed the broker guard; visual readback showed the cube's Z changed from 0 to −0.57191 m. | Reset to Z=0, then replayed the identical coordinates using the HID route. Z increased to +1.6879 m. |

Blender reproduced admission and a committed transform, **not** the native gesture's direction or displacement. This matches the predicted lack of equivalence (1/1 scorable for equivalence, no general accuracy estimate) without identifying the exact state that diverged. Both broker arms kept **70/70** characters in the original editor without observed AX notification or foreground/key/responder loss; both claimed IDs replayed as `duplicate`. See `.work/broker-{inkscape,blender}{,-native}*`, especially the before/after window captures and the visible X/Z readbacks.

## Primed pointer admission, concurrency, and Chess

With `focus → key1`, an owned `activeInKeyWindow` view rejecting first mouse received hover/down/drag/up when the real pointer was inside. With the real pointer outside, down/drag/up still reached it but hover did not, whether fields 91/92 named the window or were zero. Both outside arms received the moved event in AppKit; the view callback was missing. This isolates a hover admission gate beyond those two event fields on this fixture, not a drag requirement on other apps. Traces: `.work/focus-pointer-final*`.

The guarded HID follow-up used raised, spatially separated owned windows with exact executable/PID/window identity and an unobscured point. This excludes the cursor overlay itself from the occlusion test; it does not bypass application-window occlusion. The original click guard was unchanged. The human app received four marked moves and a down within the primed receiver's down/up interval. It did not report the tagged up at `sendEvent` in the typing overlap arm; the helper posted it, so full human mouse delivery is unverified. The receiver handled all six drags and released its local latch. Its samples showed shared left up and recorded the expected HID cursor movement; they do not rule out a brief shared hold between samples. Human typing was **70/70**, with no observed foreground/key/responder loss or AX focus notification; separate overlap composition samples were **237/237** marked with the original responder. Clicking the human app without an overlapping drag also preserved the receiver's local active/key state and **70/70** typing.

An intentional HID click into the receiver made it the real frontmost app, unlike priming alone. The typing guard withheld 12 sends during the handoff; 58/58 posted characters reached the original human editor. Clicking the human fixture again restored foreground ownership and generated actual receiver resign-key and resign-active notifications. The receiver then reported inactive/non-key; the handoff composition run kept **240/240** marks with the original responder despite key loss. Human-pad-directed moves immediately before the return click still went to the then-active receiver. That is a measured routing difference during the intentional handoff, not harm from a background gesture. There was no independent proof about arbitrary receiver capture/gesture state after deactivation. Traces: `.work/focus-mouse-raised*` and `.work/focus-mouse-mark*`.

Chess exposes board squares as AX buttons, not the full native view hierarchy. Its installed binary links Metal/MetalKit and contains `MBCBoardMTLView` and `MBCBoardView`, mouse handlers, tracking-area updates, and a `nextEventMatchingMask:untilDate:inMode:dequeue:` selector. That selector does not prove the live board used a tracking loop; neither `acceptsFirstMouse` behavior nor gesture-recognizer registration was read in-process. Minimal priming with target or zero window-under-pointer fields completed posting with byte-identical primed/during/after captures and **70/70** typing in both arms. Even the real foreground private route completed without changing pixels, so receiver inactivity alone does not explain the null result. The previous foreground HID control moved a pawn with the same local coordinates; a new matched attempt was interrupted by a foreground transition before dragging and is not a positive control. The specific closed Chess gate is **unresolved**: a receive-side trace of down admission and subsequent event retrieval would distinguish press rejection from live-coordinate/button or tracking-loop requirements. Traces: `.work/chess-static.txt`, `.work/chess-minimal*`, `.work/chess-private-front*`, `.work/chess-gate-native.jsonl`, and `.work/chess-matched-native*`.

Evidence: `.work/focus-final*`, `.work/focus-subsets*`, `.work/full-krita-{hover,new-path}/`, `.work/full-chess-drag/`, `.work/full-maps-russia/`, `.work/focus-freeform-full2/`, and `.work/freeform-focus-{prediction.txt,baseline/,native/}`.

## Motion consumption and matched controls

- **Blender 5.3.1:** [The matching GHOST Cocoa view](https://github.com/blender/blender/blob/v5.3.1/intern/ghost/intern/GHOST_WindowViewCocoa.hh#L148) forwards `mouseDragged:` into [GHOST_SystemCocoa::handleMouseEvent](https://github.com/blender/blender/blob/v5.3.1/intern/ghost/intern/GHOST_SystemCocoa.mm#L1564). Normal moves and drags consume `event.locationInWindow`; cursor-warp mode instead queries `event.window.mouseLocationOutsideOfEventStream`, wraps at the bounds, rejects stale events and maintains accumulated warp offsets. The separate `getCursorPosition` queries `+[NSEvent mouseLocation]`; `CGEventGetLocation` is not a read in this handler. `event.deltaX/Y` is used later in scroll handling, not in either mouse-drag branch. `transform_invoke` can request modal cursor grab, and the window manager checks Continuous Grab and operation flags before enabling warp; the live branch and preference were not instrumented. The first delta-consistent rerun still moved the cube to **−0.57191 m**, opposite the **+1.6879 m** HID comparison. Changing only the parked cursor from (660,489) to (660,530) with the same synthetic waypoints/deltas after undo gave **−1.545 m**. That supports a queried-pointer dependency, but neither distinguishes a down/threshold query from per-move warp nor proves the live branch. Evidence: `.work/motion-blender-{delta,park}*`, `.work/motion-{delta,park}-transform.png`.
- **Chess:** The previous path completed at HID but had no effect on the already advanced board. With a legal pawn on the g-file, the foreground HID control and a new primed-private arm started from the same board after undo and used the same probe, event kinds, waypoints, declared click/number/pressure/delta setup and nominal 34 ms cadence. Both completed all seven postings. HID moved the pawn and changed the turn to Black; private priming records returned zero and its primed/during/after captures were byte-identical, with White still to move and **70/70** human typing. HID derives actual pointer/window routing and shared press state, while private posting explicitly addresses PID and window; equal delivered fields and scheduling are not proven. This rules out the path or legal move as the cause of the private null in the paired run, not press admission versus subsequent tracking/capture. Evidence: `.work/motion-chess-g-{hid,private}*`.

**Inkscape 1.4.4:** The new baseline freezes pixels that agree across three primed frames and counts only a persistent difference on that mask over two post frames. With the document reset to X=115 and the original HID waypoints, **1,726,598 / 1,777,600** pixels remained comparable (**97.1%**); all seven events were sent. Selection handles switched to rotation mode, but X remained **115** in the toolbar and the rectangle did not move. HID moved it to **153.045**. This is now an executed drag with no intended translation despite a valid pixel observation and **70/70** foreground typing. The exact source of pre-gesture pixel variability was not isolated; the mask does not assume blinking or a particular toolkit. Evidence: `.work/motion-inkscape-from-115*`, `.work/broker-inkscape-native*`.

## Frozen motion-consensus holdouts

Predictions registered before any holdout gesture using the broker with consistent event deltas and three-before/two-after pixel consensus:

| Fresh application | Gesture and prediction | Independent effect |
|---|---|---|
| Pencil2D (Qt drawing canvas) | A pencil stroke is expected to reproduce after minimal priming: an admitted Qt press and local latch should let the canvas follow the event coordinates. | A stroke connected through the intended bends, compared with identical foreground HID waypoints on a blank canvas. |
| FreeCAD (Qt/Coin viewport) | A CAD-navigation middle-button pan is out of scope for this left-only broker. For a left-only multi-turn drag on an empty area in the active Box selection command, predict native-equivalent selection after priming if the Qt viewport keeps a local drag latch. | Same objects selected as the foreground HID area-selection control, not just rubber-band pixels. |
| ColorSync Utility (AppKit/OpenGL; fallback if Pencil2D cannot launch) | Predict that the profile gamut drag is not native-equivalent in the background: the OpenGL link alone does not indicate how the model rotation reads motion, and the inactive route is not yet validated. | Gamut orientation relative to its reference axes after the same foreground HID drag. |
| Tiled (Qt canvas; fallback if FreeCAD cannot render) | Predict the primed rectangle-selection tool will reach the native-equivalent tile bounds on a blank map. A Qt press needs to arm the tool, but thereafter tile selection should use event-local coordinates rather than the physical cursor. | Same rectangle alignment, width and height in the tile-grid overlay after release, compared with the foreground HID control. |

Independently require foreground typing, exact window/pointer preconditions and a positive HID effect. Unsupported setup or a refused gesture is unscorable, not evidence of a closed receiver gate.

Before the first **Rectangular Select** gesture, source inspection superseded the Tiled local-latch prediction. [Tiled 1.12.2 `TileSelectionTool`](https://github.com/mapeditor/tiled/blob/v1.12.2/src/tiled/tileselectiontool.cpp) stores `event->screenPos()` on down but tests the initial drag distance against `QCursor::pos()`. Predict no selection when the real cursor is parked at the synthetic down point, and a selection if it is parked beyond the threshold without changing the waypoints. Once selecting, the bounds follow the tool's tile position. The earlier toolbar-click setup left the stamp tool active and did not test either prediction.

Pencil2D was x86_64-only and failed to launch on the arm64 test machine without Rosetta (`-10669`). FreeCAD opened but its viewport reported “QOpenGLWidget is not supported on this platform” and did not render the test box. Neither sent the scored gesture; neither counts as a failed receiver effect.

| Application | Independent outcome | Prediction |
|---|---|---|
| ColorSync Utility 12.2.0 | Rotation reproduced: HID and the broker after a fresh launch used the same waypoints and had pixel-identical interior gamut crops both before and after. An initial broker trial also rotated the model, but was not scored because switching tabs had not reset orientation. | Wrong |
| Tiled 1.12.2, real cursor at synthetic down | All seven broker events posted; no tile selection and no stable-region pixel difference. Foreground HID produced a rectangular selection with the same waypoints. | Correct |
| Tiled 1.12.2, real cursor parked 65 pt right and 47 pt down | The broker selected the same tile bounds as HID; the canvas crop matched byte-for-byte. Both broker arms used the same event position/delta stream. | Correct |

The two scored Tiled predictions share one tool and are not independent apps: **2/3** scorable cases on **two** fresh apps, with the default cursor-at-down position correctly predicted on **1/2** apps. The installed Tiled links Qt 6.10.2, whose [Cocoa getter](https://github.com/qt/qtbase/blob/v6.10.2/src/plugins/platforms/cocoa/qcocoacursor.mm#L51) maps `[NSEvent mouseLocation]` to Qt screen coordinates. Matching source, the live Rectangular Select overlay, and the controlled parked-point change support a queried-global-pointer admission threshold; they do not show that subsequent bounds depend on the global pointer. All scored broker arms preserved **70/70** typing and sampled foreground, responder, cursor and shared-button state, with no observed AX focus notification. Physical Japanese IME was not tested. Evidence: `.work/motion-colorsync-{hid,matched}*` and `.work/motion-tiled-select-{hid,private,offset}*`.

## Queried-pointer backing and Blender trajectory

**macOS 26.6.2 (25G83), arm64, SIP enabled.** Read-only disassembly from our own process resolved these call chains (offsets are relative to each image):

| AppKit entry | Backing read |
|---|---|
| `+[NSEvent mouseLocation]` (+0x65f74) | Calls authenticated import stub +0x10f70b0 → `SLSCurrentInputPointerPosition`; AppKit flips the screen Y axis. SkyLight gets `CGSScoreboard()` and loads two floats through its first pointer, with a fallback global if the scoreboard is null. The separate `SLSGetCurrentCursorLocation`/ `CGSGetCurrentCursorLocation` alias also uses the scoreboard, but is not this AppKit call target. |
| `-[NSWindow mouseLocationOutsideOfEventStream]` (+0x65f30) | Calls class `mouseLocation`, then tail-calls `convertPointFromScreen:` on the window. No separate window pointer state is read by this wrapper. |
| `+[NSEvent pressedMouseButtons]` (+0x11a348) | Enumerates 0…31 with selector argument 1 in `SLSInputButtonState` (AppKit import stub +0x10f74d0). The state helper takes the scoreboard's second pointer, dereferences it and tests bit 0 at byte `0x194 + button`. Do not equate that selector with the public CGEvent source-state enum. |

`CGSScoreboard` (+0x2bc4) returns an already-cached object on its hot path. On initialization it calls `_CGSGetEventShmem` and `CGSEventScoreboardCreateFromShmemEntries`. Thus the normal getter reads mapped WindowServer event state; it is neither a synchronous WindowServer request per sample nor a cache of the last delivered coordinates. This proves the backing and initialization path, not that two clients have identical mappings or that a receiver-selectable scoreboard setter exists.

**Owned receiver.** Under minimal priming and the existing PID posting route (including window-local coordinates, zero mouse subtype, target and pointer-window fields), the inside arm delivered move/down/drag/up at local X=140→180 while the queried window X stayed 200. In the outside arm, down/drag/up arrived at the same X values while the getter stayed −20. AppKit screen X stayed at the actual parked X (310 inside, 90 outside); the local view latch was down at press/drag and released on up, while the AppKit shared left bit remained up throughout. Both arms gave the human fixture 70/70 typed characters with no foreground or key loss or AX focus notification. The tested route is not a receiver-only write. No evidence-backed alternate write was found or attempted; no guessed connection property or event type was sent to WindowServer. Tiled and Blender were not run with an unproven setter.

### Blender: fixed input, three parked starts

On the disposable Blender 5.3.1 Move gizmo scene, the object was reset to Z=0 before each arm. The synthetic viewport coordinates and deltas were identical (down at local 660,459; drag to Y=434,410,384,356; up at the last point; then a plain move). Only setup parking X was varied at Quartz Y=489. Per-event window captures add time between events, so this is not a timing-equivalent replay of the original broker or HID. The Z readbacks below are in meters:

| Parked X | Before / primed | Initial move / down | Drag 1 | Drag 2 | Drag 3 | Drag 4 | Up | Next move / final |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 610 (left) | 0 | 0 | −0.5736 | −0.5736 | −0.5736 | −0.5736 | −0.5736 | −0.5736 |
| 660 (center) | 0 | 0 | −0.57191 | −0.57191 | −0.57191 | −0.57191 | −0.57191 | −0.57191 |
| 710 (right) | 0 | 0 | −0.57023 | −0.57023 | −0.57023 | −0.57023 | −0.57023 | −0.57023 |

All 24 step captures completed, the parked cursor and shared button did not change at the sender's samples, and foreground typing was 70/70 in each arm without foreground, key or responder loss. Thus the magnitude depends on the parked point in this sample, but there was no sign flip. All displacement was already visible after the first drag and remained after up and a plain move. A second drag was not tested. The fixed-X plateau does **not** tell whether the receiver latched a value at admission or repeatedly queried a stationary cursor. The matching Blender source predicts per-move reads **if** warp mode is entered; the live branch was not traced. To discriminate, hold initial setup fixed and perturb only the queried location after an admitted first drag in a separate diagnostic, or trace the actual mode. Do not infer grab-point or cross-view shared-state causality from this test. Tiled's source already separates the global threshold from subsequent event-derived tile bounds; no fresh Tiled trajectory was measured.

Evidence: `.work/getter-blender-{left,center,right}/`, the corresponding JSONL traces, and `.work/getter-blender-z-{left,center,right}.png`.

#### After-drag perturbation and repeat

Both Blender arms started with the Move gizmo active at Z=0 and the actual pointer at (660,489). Both sent the same framed gestures twice, without re-priming between them. Only the perturbation arm warped the actual pointer to (660,530) **after drag sample 1 and its capture**, then returned it to (660,489) after the first up and before the second down. All 15 event frames completed in each arm.

| Arm (Z, meters) | First down | First drag 1 | First drag 2–4 and up | Second down | Second drag 1–4 and up |
|---|---:|---:|---:|---:|---:|
| Parked control | 0 | −0.57191 | −0.57191 | −0.57191 | −1.1599 |
| Parked, then 41 pt down after drag 1 | 0 | 0 | −1.545 | −1.545 | −1.545 |

The pre-warp first capture in the shifted arm did not yet show a transform, so that trial alone cannot localize the first live getter invocation. Together with the parked plateau, the earlier stationary (660,530) result, and the separate [borrowed waypoint run](CURSOR-BORROWING.md) whose Z changed on multiple successive drags (0 → +0.53451 → +1.0981 → +1.6879), the data support a live motion-phase dependency rather than a start-only value. Screen captures are not direct tracing of the GHOST mode or proof of a read on every event. The second control drag moved a further −0.58799 m; the shifted second drag did not move the object after restoring the original real pointer. That repeat is history-sensitive at the operation level, but the first drag also changed object/gizmo geometry: identical screen coordinates do not guarantee the second press grabbed the same handle. This does not isolate capture history from a changed hit test. The two arms each kept 70/70 typed characters and showed no AX focus notifications, foreground change or key loss.

Evidence: `.work/matched-blender-repeat/` and `.work/reset-blender-perturb/` (including `z.png` and the associated JSONL traces). No second-drag Tiled arm was run.

### Chess: PID tap observations

The listen-only Chess PID tap saw all seven gesture records in both arms on the already-advanced white-turn board. Match by event number 17 to exclude an additional priming-associated type 1 record at (0,0). Gesture phases, positions, pressure, flags, click state, button number, subtype and pointer-window fields matched; the initial move's Y delta did not (HID 15, private 0, with differing pointer setup); down through up deltas matched. Source PID (41), source-state field 45 (HID=1, private readback was not a valid public state-ID enum value), secondary window field 52 (440579 vs 190), and field 101 (60 vs the private probe marker) differed. These readings are at the PID tap, not a view handler or evidence that Chess tests any of those fields.

Neither arm made the attempted move on that advanced board. The earlier valid paired g-file result (HID moved/private did not) did not have a tap. A new private arm at local (520,493)→(520,447) **did** move a pawn and changed the turn to Black, with all seven PID records, 70/70 human typing, no observed AX focus notification/foreground/key loss, and no sampled real cursor move or shared left hold. The attempted matched HID arm was refused before dispatch because White was no longer to move. This disproves a blanket Chess private-route failure but does not identify a field that explains the earlier failure. Evidence: `.work/chess-pidtap-{foreground,private,f-private,f-hid}*`.

### Scoreboard mapping across processes

Two simultaneous owned `GetterTrace` clients reported WindowServer connection IDs **799367** and **1039415**. Their scoreboard wrappers were private (different VM object IDs). However, recursive Mach VM region information for the dereferenced cursor and button bytes showed **the same full VM object ID**, `a1b6972ed68caf6a`, and the same object offsets, `0x18000` and `0x181dc`, at different virtual addresses (`0x1033a8000` and `0x1048e4000` for the pointer). Both pages reported `SM_TRUESHARED` and current/max `VM_PROT_READ`. These clients share the same state bytes for the tested getters within this GUI session; distinct connection IDs do not select independent copies. This does not establish the layout of other pages or visibility across login sessions. The WindowServer writer and other connection-specific fields were not inspected.

Build `GetterTrace.m` as in the README and run two copies of `.work/getter-trace --scoreboard 662c0d40` concurrently. The offset is specific to 25G83 and points to the cached scoreboard slot identified in its disassembly. The probe reads only its own address space; no system process was attached. Evidence: `.work/board-{a,b}.log`.

The private `SLSWarpCursorPosition` symbol takes a connection in the public warp path: disassembly shows `SLWarpMouseCursorPosition` calling `SLSMainConnectionID`, then tail-calling it. The public path demonstrably moves the cursor seen by another process, so a connection argument alone is not a receiver-only setter. `SLSSetConnectionProperty` is exported, but no property tied to these read-only bytes was identified or written. No single-connection pointer/button write API was demonstrated.

### Real-cursor borrowing (degraded, separate)

See [CURSOR-BORROWING.md](CURSOR-BORROWING.md). A timed warp and restore is not a per-connection pointer.

### Stock TextMate launch boundary (SIP enabled)

An ad-hoc non-hardened owned control loaded the inert dylib and emitted its constructor marker. Two fresh direct launches of the unmodified installed TextMate executable (baseline and `DYLD_INSERT_LIBRARIES` set only for the child) both stayed alive for two seconds and exited 0 on termination; neither emitted the marker. The target has hardened runtime, `disable-library-validation=true`, `get-task-allow=false`, and no `allow-dyld-environment-variables` entitlement. Thus the tested launch route did not load the module despite the library-validation exception. This is a stock-app contrast to Devin ③'s owned loader controls, not evidence of exactly where dyld filtered the request. No getter interposition, attach, re-signing, input-source change, or system-policy change was performed. A launch-time route requires a new process and a receiver that permits the environment and library; an explicit plugin would instead need a host contract granting access to the consuming layer.
