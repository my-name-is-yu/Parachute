# Virtual windows: first integration

Use one controller owned by the existing camera app. It owns a shared, lazily created extended display and one record per parked window (AX element, CG window ID, original position and Space, optional preview). The camera displays, streams and menus continue to work independently. The Window Picker lists running windows, not apps; it deliberately does not launch or activate an app on the user's behalf.

Two placement options are worth distinguishing. The research 1 px straddle preserves the original Space, but needs another window to cover nearly all of the source. That is not a safe product default. Instead, place the entire source on a separate display and verify its actual WindowServer rectangle. Refuse windows that cannot fit without resizing. This avoids dependence on the position or visibility of any human window, but cross-display placement can make the target key: it is not yet a never-steal operation.

An on-demand, nonactivating preview takes window-specific ScreenCaptureKit samples. Closing a preview stops Parachute's sampling but leaves the window parked. Continuous rendering while the preview is closed has not been verified. Restore moves the original window back; it never terminates the target. AX matching, permission checks and containment are required before claiming a window is parked. A periodic check reports invalid placement rather than repeatedly moving the user's windows. This cannot guarantee that changes to the display topology or a third-party app's own window movements never expose its window. Do not park sensitive material based on this prototype.

Input delivery and unmodified Skydive/Codex discovery are not part of the first integration. A preview is read-only; seeing its pixels does not mean a third-party client can independently act on the parked source. Native conditions and secure recovery still need testing on a real Mac.

## Current verification

After mode application returned, the dedicated display reported active but also main, mirrored and zero-sized, and was absent from the active-display list. After its CoreGraphics reconfiguration callback, it had a nonoverlapping 1280 × 720 rectangle, was present in the list and was neither main nor mirrored. Parachute now waits for that callback with a three-second timeout before moving any window.

In the VM, Chrome parking, opening a preview and restoring one window were observed through the menu. Three identically positioned windows did not all render: 12 ScreenCaptureKit samples per window gave 12, 1 and 1 distinct images. Staggering their positions on the dedicated display gave 12/12 unique images per window during one additional virtual-display add/remove sequence, with no main-display intersection in the samples. This doesn't guarantee non-exposure across all topology changes.

Full-display handoff is **not** never-steal: in a same-PID Chrome test A started composition, then parking B3 caused an observed blur and `compositionend か` before Return. No stock client ran in the VM. Use [実機テスト.md](実機テスト.md) and [virtual-windows-fixture.html](virtual-windows-fixture.html) for synthetic real-Mac checks.

### Park-time IME follow-up

- Staged Chrome AX moves (two usable trials, one setup timeout): at 25.08% and 49.05% virtual overlap, B stayed on Space 1, A retained AX focus, and the composition did not end. At 50.95%, B moved to Space 258 and became the AX-focused window; A's page logged blur and composition end before Return in both trials. This brackets a transition for this layout; it does not establish which event triggered the commit, AppKit key state inside Chrome, or that the majority threshold is universal.
- `SLSMoveWindow` and `CGSMoveWindow` each returned 0 at every step but left B's server rectangle unchanged (one trial each). A's IME survived, but neither method demonstrated a cross-display move. With 1 px left on the physical screen instead, B moved to the virtual Space, gained AX focus and A's composition ended (one trial). No park method from this series replaced the product path.
- In the same-PID AppKit/SwiftUI fixture, moving B so it emitted `didChangeScreen` without a measured occlusion/key notification preserved A's first responder, key status and marked text (3/3). Ordering B out produced an occlusion notification without a measured screen/key notification and also preserved A (3/3). This does not isolate Space reassignment, nor rule out Chrome handling the same notifications differently. TextEdit did not resolve the synthetic editor in two setup attempts; no new Safari, Finder or Electron park results were obtained.
- The in-app repeat could not reach parking: both the repo build and packaged app offered only `Allow Accessibility Access…`. No permissions were changed. Preview-closed freshness, moving A and switching Spaces remain unverified in the product.

The separate Chrome harness measured 22 samples over 10.91 s for a covered 0 px window, with only three distinct clock images and no marker change after a DOM click. With three covered 1 px windows while A composed Japanese, the harness measured 18–19 samples per window over roughly 11 s with unique clocks and marker changes in all three repetitions. The result shows that occlusion by A is compatible with fresh frames given 1 px on the virtual display; it does not distinguish display overlap from WindowServer visibility or establish the conditions for a fully parked window.

### Space reassignment follow-up

- In Chrome, `SLSMoveWindowsToManagedSpace` left B on Space 1 at the same rectangle both before and during A's Japanese composition (one trial each). `SLSAddWindowsToSpaces` also left B on Space 1 (one trial). These external calls did not establish the requested membership, so they do not test what would happen after a successful reassignment.
- In the fixture, calling the managed-Space move on B did change its Space, but also moved it to the virtual display and emitted `didChangeScreen` (two observations, not a Space-only control). Once A's marked text had settled, it retained its key window and composition through one controlled repetition. Adding the fixture's AppKit `canJoinAllSpaces` behavior before moving B still changed B's reported membership from Space 1 to the virtual Space (one trial).
- Creating a fixture window with AppKit's explicit screen initializer and ordering it front without making it key preserved A's key window, first responder and marked text in three controlled trials. This is an app-owned creation path, not a way to direct arbitrary apps' windows. No Chrome/Electron born-on-virtual path was established. The Chrome outer-edge test (mostly off all displays) stopped in setup twice, before moving the window.
- With the extended virtual display active, the Spaces probe reported separate Spaces with different current Space IDs. Neither the product nor the experiment configures a per-display shared-Space mode. Mirror and hidden/stage alternatives were not tested; mirroring would not meet the product's independent-display check.
- TextEdit now opens and resolves the synthetic documents using the ordinary app instance. A same-PID AX edit and a cross-app fixture action each reached B while A's sampled AX state was unchanged. Neither trial proved A's marked text survived: TextEdit did not expose `AXMarkedRange`, and Escape did not clear A's text. Finder, Safari and Electron cross-app setup did not reach the operation.
- The VM's fixed local install at `~/Applications/Parachute.app` uses the self-signed identity from `make install-local`. Removing the stale ad hoc Accessibility entry and adding the fixed copy in System Settings enabled parking. After accepting macOS's screen capture prompt, preview still worked after one same-build reinstall. The packaged build is still ad hoc signed.

### Installed build: three parked windows and a physical Space switch

On the VM, park the three Chrome fixture windows from the app menu before entering Japanese text in same-PID A. Move A using the existing AX position probe, then switch the physical desktop from Space 1 to Space 386 and back using Mission Control or Control–Right/Left. Keep the previews closed, sample the three B windows with `VirtualWindowProbe.swift`, and restore each from the menu.

- A moved from (250, 300) to (430, 320) after composition began in all three trials. Its fixture emitted no blur or composition end during the move. All three switches away emitted blur and `compositionend か` in A, without Return. Thus the complete IME criterion was 0/3 even though composition started after parking. The switch itself loses A's focus; this test did not compare a no-parking Space switch.
- Each B produced 12 distinct image hashes in 12 samples in every trial (108 total, no main-display intersection). In trials 2–3 the probe ran across the switch, and all B windows remained on dedicated Space 373 on Desktop 2. In trial 1, capture was sampled before the switch and after returning, not across the transition. Samples do not rule out exposure between samples.
- All three parked windows returned to Space 1 in all three trials. Trial 1's initial rectangle snapshot preceded Chrome resetting B3's geometry before it was parked, so B3's exact pre-park rectangle is inconclusive there. In trials 2–3 all six corresponding before/after rectangles matched.

### Third-party placement and AX follow-up

- A Chrome `target=_blank` AXPress on a fully parked B opened a tab in B's existing WindowServer window, on the virtual display, and A blurred and committed. B was the most recently parked window, but A was still frontmost in the measured Chrome window order before the operation, so this does not test a last-ordered B as an independent placement variable.
- Chrome's New Window shortcut created a new WindowServer window at (60, 120) on the physical display, focused the new window in AX, and ended A's composition. The cursor was measured over the virtual display before the shortcut, but Parachute returned it to the physical display by the post-operation sample. The menu-bar display was not changed, and the cursor's position at creation is unknown. A physical-cursor control created a window at the same position, without composition.
- Starting Chrome with synthetic `browser.window_placement` preferences created a window at the exact requested virtual bounds (-1250, 70, 630, 535) without a post-creation move, once. The startup window was still titled `Untitled` at the sample. The composition-controlled repetition stopped before launch: initial AX resolution failed, and retries could not bring A's Chrome process to the foreground. This is a Chrome profile startup observation, not an existing-session or focus-safe solution. TextEdit autosave placement was not tested.
- With an AppKit/SwiftUI fixture as A, Finder's background AX close button closed the synthetic B folder window in 3/3 usable trials; A stayed key, first responder, and marked until Return. Waiting for the Finder AX window after opening it was necessary; one immediate lookup was too early. Safari's background toolbar Reload reached the synthetic page twice with A still key and marked; one separate setup timed out waiting for the page. Safari's same-PID web link operation remains unverified.
- The existing Electron same-PID same-tab link case reached B and A composed until Return once. It recorded one `AXFocusedUIElementChanged` notification even though the sampled AX window focus and order did not change. This is not a strict no-focus-change pass, and the result does not close the cross-app setup issue.

### Unparked Space-switch control and direct launch

With Parachute stopped, only the physical display active, and a fresh Chrome A running the same Japanese composition fixture, the Desktop 1 → Desktop 2 shortcut caused A to emit `blur` and `compositionend か` before Return in **3/3** trials. All three entered the switch with an observed `compositionupdate か` and returned to Space 1. Three preliminary switches in Mission Control did not start composition and are excluded. The measured IME commit on this human-initiated Space switch is normal without Parachute; it is not evidence of a parking failure. This does not clear the separate park-time IME break.

| Launch or action while A is composing | New document window / placement | Frontmost PID and AX focus | A's composition |
|---|---|---|---|
| New disposable Chrome instance, `open -gn -a "Google Chrome" --args …`, with `browser.window_placement` seeded | **3/3** first samples of the browser window at (-1250, 70, 630, 535), no subsequent move. An additional untitled/nameless CG surface also appeared at x=0 in each run; its visibility wasn't checked. | All three instances became frontmost and reported the new B window as AX focused. | **0/3** preserved; blur and commit before Return in all three. |
| Existing Chrome process, `--new-window` with the same disposable profile | **1/1** new physical-display browser window | Same PID stayed frontmost, but AX focus moved from A to B. | **0/1**, blur and commit before Return. |
| Running Finder and TextEdit, `open -g -a` with a synthetic folder/document | **1/1** each new window on the physical display | A stayed frontmost and AX focused; the background app reported the new window as its own AX focus. | **1/1** each preserved until Return. |
| Safari, `open -g -a` with the local fixture URL | Cold launch: **1/1** new window on the physical display. Warm open: **0/1** new CG window. | A stayed frontmost and AX focused in both; Safari reported its own focused window. | **2/2** preserved until Return. |
| Running Finder, `NSWorkspace.open` with `activates = false`, after setting an unposted event's location on the virtual display | **1/1** new window on the physical display | A stayed frontmost; Finder reported the new folder as its AX focus. The new event location was (-800, 300), but the system pointer remained (500, 531). | **1/1** preserved until Return. |
| AXPress on `target=_blank` in the only browser window of a separate disposable Chrome process on the virtual display | **0/1** new CG windows; existing ID 12812 stayed at the same virtual bounds and changed from B3 to C. | Agent PID became frontmost; its AX-focused title changed from B3 to C in the same window. | **0/1**, blur and commit before Return. |

The single-window tab test makes B the only candidate in the target process's browser-window order, not the frontmost window across the logged-in session. Two earlier setup attempts did not establish that precondition and are excluded. Front PID and AX-focused windows were sampled separately from CG window IDs and DOM composition; these do not directly report the third-party apps' AppKit key-window or first-responder state and do not rule out transient changes between samples.

The public `NSWorkspace.OpenConfiguration` and `open` options on this SDK have no display target. `CGWarpMouseCursorPosition` is eventless but moves the actual global cursor; setting the location of an unposted event does not change the system cursor or establish per-app placement. No CGEvent-less per-app pointer override was demonstrated. Cold TextEdit/Finder, TextEdit/Safari/Finder saved-state seeding, and Safari's last-window AX link were not tested; the running-app probes did not quit or rewrite state for the existing Finder or TextEdit sessions.

No path both created a virtual-display window without moving it and preserved A's composition in at least two of three trials. There was no change to the product menu or ZIP. Raw synthetic fixture logs, launch samples, and the one-Desktop cleanup screenshot are in `~/.devin-files/parachute-virtual-windows/direct-control-ys3aby44/`.

### Cross-app parking, AX creation, and Chrome activation controls

On macOS 26.6.2, the installed, locally signed Parachute parked Safari **1/1**, Finder **1/1**, and TextEdit **2/2** usable times while the separate SwiftUI fixture A was composing. The target window reached the virtual display, and A still reported the same key-window number, first responder, frontmost PID, and marked text before its own Return. In the logged second TextEdit run, all 361 samples in the interval retained this state. Extra attempts hit menu targeting, Safari resetting to an oversized startup rectangle, or A not entering marked composition; they do not count as passes. This establishes that the previously observed same-PID Chrome break is not inevitable when parking across apps. It does not establish that sharing a PID is the only trigger: A and the target apps also differed across experiments.

A disposable external probe registered `kAXWindowCreatedNotification` per target PID and attempted an AX move to an existing virtual display from the callback. A ScreenCaptureKit stream requested a 60 Hz minimum frame interval on the main display. The counts below are complete delivered frames OCR-scanned for the synthetic marker, not complete presentation coverage or a guarantee against unlabeled window chrome. The VM printed `IOServiceMatchingfailed for: AppleM2ScalerParavirtDriver` during capture; the stream delivered samples, but effective cadence was below the request.

| New window via `open -g` | Callback and placement | Main-display marker frames |
|---|---|---|
| Finder folder | Named at notification; AX move succeeded, virtual final frame | 0/55 |
| TextEdit document | Named at notification; AX move succeeded, virtual final frame | 0/43 |
| Safari local HTML, title-matched probe | Notified as `Untitled`; marker guard skipped move; physical final frame | 12/22 |
| Safari local HTML, synthetic-only `Untitled` retry | `SLSSetWindowAlpha(0)`, AX resize and move, then alpha restore all returned 0; virtual final frame | 0/20 |

Chrome A's frontmost PID did not change in the sampled final states. A confirmed the Finder/TextEdit pair's one tracked composition after both opens, but the per-operation AX check failed and there was no separate TextEdit composition; neither Safari stream run had a verified IME precondition. A production watcher would need to distinguish newly created documents from save panels, sheets, and unrelated windows even when reported as `Untitled`. Save panels were not tested. The Safari retry changed both startup eligibility and alpha/resize from the baseline, so the observed zero cannot be attributed to alpha. No capture route reached the integration gate.

With a disposable, loopback-debugged Chrome profile, `Target.createTarget(newWindow: true, background: true)` followed by `Browser.setWindowBounds` created a same-PID browser window on physical bounds (430, 320, 630, 535), then moved it to the virtual display. In **2/2 usable repetitions**, A stayed AX focused with no DOM blur or composition end before its own Return. One extra invocation lacked a valid composition precondition. This distinguishes the combined background creation/move path from foreground creation: Chrome can create another window in the same PID without necessarily committing A. It is neither born on the virtual display nor an app-independent path.

A Meta-modified CDP mouse click delivered to the synthetic link in the already parked B produced a C tab in **1/1** trial, but also focused B in AX and committed A. The PID did not change. This did not deliver a non-activating click, so it cannot answer whether a truly non-activating tab would preserve composition. Chrome AX snapshots and DOM events do not directly report its AppKit key-window state.

No product code changed or ZIP was rebuilt. Evidence: `~/.devin-files/parachute-virtual-windows/cross-park-laqd26lb/`.

### In-app window creation observer

The installed build now observes window creation for processes with a contained parked window. It matches the Accessibility element to its WindowServer window ID, skips nonstandard or modal windows, and attempts to hide, fit, move, and reveal an eligible window. The existing manual parking move sets only `AXPosition`; it does not raise the window or set its main/focused state.

In an initial installed-build smoke check, a new TextEdit document appeared on the virtual display and returned to physical geometry on Parachute quit. A new Finder window initially reported empty WindowServer bounds and eventually appeared on the physical display. To handle early creation notifications, the current build retries identity and frame validation for up to four 25 ms intervals. That retry has not been verified in-app. The Safari open request reused its existing window, so it did not exercise the observer. These checks did not measure physical exposure frames or establish IME preservation. The save-panel check and controlled five-mechanism Chrome comparison remain open.

Evidence: `~/.devin-files/parachute-virtual-windows/auto-product-xurcp2go/`.

### Post-reboot validation of the installed app

Before reboot, the current build and a pre-observer build both stalled in AppKit/SkyLight initialization, before constructing the workspace. A separate window-list probe also stalled in SkyLight. After reboot, the installed `--self-test` returned exit 0 and printed `Dual display test: PASS` in all three runs, with no source change. This does not identify what originally degraded the graphics session.

With one window of the target app already parked, trigger creation in that app while the separate native IME fixture A has marked text. Exposure counts are physical-display frames whose OCR contains the marker, out of the delivered complete frames scanned. The VM still reports `IOServiceMatchingfailed for: AppleM2ScalerParavirtDriver`; samples are not continuous presentation coverage, and even zero marker frames do not rule out window chrome or missed flashes.

| Target | Placement and physical marker frames (trials 1, 2) | A's front PID / key window, marked text and first responder |
|---|---|---|
| Finder via background folder open | 2/2 new folder IDs (654, 655) parked with retry-enabled build; 0/63, 0/64 | 1346 / 486 unchanged, marked and first responder in both |
| TextEdit via background document open | 2/2 new document IDs (696, 697) parked; 0/63, 0/64 | 1346 / 486 unchanged, marked and first responder in both |
| Safari via AX `File → New Window` | 2/2 new IDs (1152, 1154) parked; 2/60, 0/58 using the Start Page's Favorites label | 3296 / 981 unchanged, marked and first responder in both |
| Native save panel attached to an already parked parent | 2/2 actual `NSSavePanel` sheets, new IDs (1116, 1120), already on virtual bounds (-1168, 169, 370, 182) at first observation; 0/65, 0/67 using Save As | 3296 / 981 unchanged, marked and first responder in both |

The save result demonstrates sheet placement with a parked parent, not independent auto-parking of a modal window (the product filters these out). Earlier TextEdit save commands produced no observable sheet and are not counted. A Safari control without any parked Safari window in the workspace left both newly created windows on the physical display, even though OCR detected no Favorites label in those captures. This also shows why an OCR zero cannot prove concealment. The forced-new parked-session trials above used a distinct WindowServer ID per action and show residual exposure.

### Same-PID Chrome: park an existing normal window

Chrome 159.0.8154.59, disposable profile on the VM. Before each usable trial, A was AX focused with observed `compositionupdate か`, B was the existing unfocused window on physical Space 1, and both shared the same frontmost PID. For the trials that moved B, its final bounds were inside the virtual display and B changed Spaces; A stayed on Space 1. No usable trial changed the frontmost PID.

| Mechanism | B moved and changed Spaces | B became AX focused | A's DOM blurred before Return | A committed before Return |
|---|---:|---:|---:|---:|
| AX position only | 2/2 | 2/2 | 2/2 | 2/2 |
| AX size then position | 2/2 | 2/2 | 2/2 | 2/2 |
| CDP `Browser.setWindowBounds` | 2/2 | 2/2 | 2/2 | 2/2 |
| Alpha zero → `SLSMoveWindow` → reveal | 0/2 | 0/2 | 0/2 | 0/2 |
| AX minimize → AX position → AX unminimize | 2/2 | 2/2 | 2/2 | 2/2 |

Chrome's internal AppKit key state was not directly observable. The SLS calls returned success codes, but B's frame and Space remained unchanged; A's marked text committed only on intentional Return, so this is not a parking success. Setup failures with no observed composition are excluded. The minimize sequence was sampled as a whole; it does not identify which of its calls caused the focus change.

The tested Chromium version's `NativeWidgetNSWindowBridge::SetBounds` calls AppKit `setFrame:display:animate:` without AX and conditionally reactivates an already-key window after crossing displays into an inactive Space. The branch's execution was not observed. The existing-window CDP result rules out an AX call as necessary for this symptom in the tested arrangement, but it does not establish whether Space, display change, or prior window ordering caused the focus change. The prior background-created CDP window preserved A in 2/2 under a different creation history. No non-AX mechanism safely parked this existing B, so there was no successful primitive to port to arbitrary apps.

Evidence: `~/.devin-files/parachute-virtual-windows/post-reboot.yFUzgK/` and the sibling `post-reboot-self-test-{1,2,3}.log` files.

### Space sentinel, outer edge, and earlier Safari hiding

- **Sentinel, 1 trial:** A, the moving window, and the sentinel shared Chrome PID 4156. Before the move, A and the moving window were on Space 1 and the sentinel was already on virtual Space 60. The moving window joined Space 60, A blurred and committed `か` before Return, and the **sentinel**, not the moving window, was AX focused afterward. The hypothesis that only the first window entering that Space causes the break failed in this arrangement.
- **Outer edge, 1 usable trial:** Of B's 700 × 520 rectangle, 175 × 520 (25%) intersected the virtual display, 0 intersected the physical display, and 75% lay off all displays. AX achieved the requested rectangle at (-1805, 80), but B still moved from Space 1 to 62 and became AX focused. A blurred and committed `か` before Return. This rejects a requirement for majority overlap of the *whole window* in the tested placement, not every possible display arrangement. Zero physical overlap is a final geometry observation, not a measurement of transition exposure. The first attempt did not establish composition. No freshness run or physical screen capture was performed after the Space/IME criterion failed.
- **Chrome notification trace, same outer-edge trial:** Both AX focus notification registrations succeeded. The trace delivered `AXFocusedWindowChanged` identifying B, then focused-element notifications. The DOM blur and composition-end records arrived about 68 ms before the AX window notification. Those are receipt times on separate paths, not the order in which the underlying events occurred. The notification does not identify who initiated the focus transition or prove AppKit key state. The sentinel result shows that the moved window itself need not gain AX focus for A to lose composition; the reason Chrome differs from the native fixture remains unresolved.
- **Safari earlier hide, 1 usable trial:** A temporary build hid the identified new window after the session/PID/layer checks and before AX frame validation, then used the existing parking path. The log confirms early hide for window 1451. It reached virtual Space 70 at (-1236, 68, 670, 535); A stayed marked, first responder, and front/key at PID 4446 / window 1296. The main-display capture still detected the Favorites marker in **4/64** frames (prior build: 2/60 and 0/58). A setup attempt without a successfully parked seed left its new window on the physical display and is excluded. This experiment does not show an improvement, so the temporary change was not shipped. Faster polling was not tested.

The sentinel and edge runs stopped at the first usable failure, and the Safari experiment stopped at the first usable exposure. Evidence: `sentinel-results.jsonl`, `edge-results.jsonl`, `edge-followup/notice-2.jsonl`, and `safari-early/` under the post-reboot evidence directory above.

### Same-app controls and active display trace

On macOS 26.6.2 with separate Spaces enabled, AX-positioned B from the physical display to an isolated virtual display in each of the completed moves. The front PID did not change. AX window focus is not a direct measurement of AppKit key-window state.

| App | B joined virtual Space | A remained AX focused | Verified marked text survived until Return |
|---|---:|---:|---:|
| Google Chrome 159.0.8154.59 | 2/2 | 0/2 | 0/2: DOM blur and commit before Return |
| Electron 45.7.0 / Chromium 156.0.8078.129 | 2/2 | 2/2 | 2/2: observed `compositionupdate か` before the move, no blur or end during it, and `compositionend か` only after Return |
| TextEdit, two synthetic documents | 2/2 | 2/2 | Not measured; placement/focus controls only |
| Finder, two synthetic folders | 2/2 | 2/2 | Not measured; placement/focus controls only |
| Safari, two windows with the local fixture | 0 usable | Unknown | Both attempts delivered plain key/input events instead of marked composition; stopped before moving B |

Electron is a counterexample to the claim that moving a same-PID window to another Space necessarily commits IME across macOS or all Chromium-based apps. The test does not isolate Chrome-specific code from the different versions, app-owned window classes, and configuration.

In both Chrome moves, physical display 1 remained on current Space 1 and virtual display 24 remained on current Space 78; B's membership changed from 1 to 78. The SkyLight active menu-bar display UUID and the observer's `NSScreen.main` moved from display 1 to display 24 in the same polling interval as the membership change; `CGMainDisplayID()` remained 1. The observer did not receive `NSWorkspace.activeSpaceDidChangeNotification` during either move. This is a change in active display, not a switch of either display's current Desktop. Attributed WindowServer logs show B (hex ID `64a`) joining Space 78 and `resigning key appearance for space` within the same `MoveWindowOnMatchingDisplayChangedSeed` operation in both trials. In the first trial the operation also changed Space 78's front connection to the moving connection. WindowManager logged the resulting membership in the first trial. Electron's two parking moves logged the same SkyLight migration operation for its B (`684`) without the adjacent key-appearance resignation. No matching Dock action was found. This identifies where the observed Space bookkeeping and key-appearance update happened, not who requested display activation or who selected the new AppKit key window.

In tagged Chromium 159.0.8154.59, `ViewsNSWindowDelegate` dispatches active-Space and occlusion notifications to `OnSpaceActivationMayHaveChanged`, which orders deferred children for windows on the active Space and informs the host about visibility. Its screen/backing callback and the bridge's display-metrics callback update display data and compositor surface; their immediate bodies do not make a top-level window key. The CDP AppKit frame path only explicitly activates that very window if it is already key, off the active Space, and changed screens. This does not by itself explain the AX-position-only trace or the already-parked sentinel gaining focus. `NativeWidgetMacNSWindow::orderFrontKeepWindowKeyState` does temporarily suppress key eligibility around an order-front that would switch Spaces; its workspace observer clears that guard. There is no evidence this path ran in these trials.

The shared-Spaces diagnostic was not run. The `spans-displays` preference was absent and the active session reported separate Spaces. Automatic login was configured, but the session's remote tool is a GUI LaunchAgent; recovery after logout was not verified. Neither the preference nor the login session was changed.

Raw traces, controls, and tagged source excerpts: `space-focus/` under the post-reboot evidence directory.

## Real-Mac reproduction (synthetic windows only)

1. On macOS 14 or later, build and run using `make && open Parachute.app`. Open two windows of the same Chrome instance with disposable test pages: a text input for A and a changing clock plus a clickable marker for B. Keep B smaller than 1256 × 664 points.
2. Open **Parachute → Virtual Windows → Park a Window** and select B. If Parachute reports an error, record its text and stop; do not continue a stock-client trial with B still on the physical display. If parking works, open B’s **Show Preview** and watch the clock for at least 10 seconds. Hide and reopen the preview, check that the clock advances, then use **Restore Window** and verify the original position and Space.
3. In a separate stock-client control without Parachute, start Japanese composition in A and ask unmodified Skydive or Codex Computer Use to click only B’s marker. If Parachute successfully parks B, repeat with B parked and the Parachute preview closed. Record whether the client discovered B, whether B’s marker changed, whether A lost focus or committed marked text before your own Return, and whether B appeared on the physical screen. Repeat each eligible condition three times. Finding or clicking a preview is not evidence of operating B.
