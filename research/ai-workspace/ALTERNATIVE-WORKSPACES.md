# Alternative workspace boundaries (VM research)

The bar is unchanged: ordinary apps and work state on one Mac, no physical flash or input/focus/IME disruption, and explicit user stop. Rank a route by which layer it removes from the critical path, not by how many private APIs it uses.

## Browser-local rendering and input: opt-in `chrome.debugger`

**Source facts.** [Chrome's extension API](https://developer.chrome.com/docs/extensions/reference/api/debugger) lists `Input`, `Page`, `Emulation`, and `Target` among its exposed CDP domains. Domain exposure is not a promise that every command is allowed for every target. The [tested Chrome version's attach code](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/extensions/api/debugger/debugger_api.cc) normally creates a debugger warning on unpacked attach. It skips that warning for policy-installed extensions; this is browser source behavior, not a proposal to hide an intervention control. [Chrome's force-install policy](https://chromeenterprise.google/policies/extension-install-forcelist/) requires MDM, MCX domain joining, or Chrome Enterprise Core for off-store force installation on macOS. Writing a plist is not equivalent to enrolling and cannot establish that the policy or install succeeded. The VM reported `Enrolled via DEP: No`, `MDM enrollment: No`, and no `ExtensionInstallForcelist` in the user defaults domain; MCX and Chrome Enterprise enrollment were not checked.

**Why this is worth testing.** A browser-local control plane may remove native window positioning, global cursor delivery and AX tree availability from ordinary page interactions. It does not solve native dialogs, arbitrary apps, the native IME, or autonomous stock-client targeting by itself. A new top-level Chrome window may still invoke native activation even if a renderer click does not.

**Conditions and reproduction.** Chrome 159.0.8154.107 on the VM, one disposable ordinary profile (no remote-debugging switch), two windows in the same process. Run `python3 -B research/ai-workspace/evidence/fixture-debugger/lab.py /path/to/new-log.jsonl`, open the printed A URL, open a second window with the same URL except `role=B`, and use Load unpacked on the fixture directory. Click the extension in B to arm, then focus A and verify a composing `input` event with marked `か` before typing `attach` on the server's stdin. Subsequent commands are `click`, `canvas`, `keys`, `navigate`, `tab`, `window`, and `capture`. Use Chrome's Cancel control or click the fixture action again to detach; the lab also accepts `stop`. Do not use this fixture on live pages or a signed-in work profile.

**Measured.** Attach put the debugger warning in **both A and B** and resized both viewports. A stayed AX-focused. The fresh marked `か` in A survived attach and the command batch without an intervening A blur, keydown or composition end. B's page logged one click, drag button states `1,1,1,0`, exact `x日本語`, and a navigation load. The background tab appeared in **A's tab strip**, not B's, without switching away from A. The background window had a native window on the physical display and its page loaded without focus, but its first rendered physical frame was not sampled.

| B at capture | A during capture | Acknowledged screencast frames / distinct encoded frames |
|---|---|---:|
| Visible on the physical display | Marked `か` remained active | 25 / 25 |
| AX-minimized, page hidden | Same marked text; no additional A input or blur | 1 / 1 |
| Fully off the physical display on V, `(-1190,110,640,540)`, Space 15 | A's prior composition ended during B's restore/placement sequence. After reselecting A, a new marked `か` survived capture and committed on intentional Return. | 21 / 21 |

**Inference and limits.** With the standard warning intact this route does not meet the unchanged-human-screen requirement. Off-physical capture remained live in the sample, but one minimized frame does not show liveness. Distinct encoded frames are not visual equivalence. No fully offscreen measurement without a virtual display succeeded; Chrome constrained the attempted position back onto the physical display. Focus emulation, covered and hidden capture, policy installation, and use with a real work profile or a stock client remain unverified.

### Silent debugger and explicit extension window routing

**Conditions.** Relaunched the same disposable ordinary profile once with `--restore-last-session --silent-debugger-extension-api`; there was no remote-debugging listener. The fixture action and lab `stop` still allow explicit detachment. Start the lab at the restored tabs' original loopback port (the optional second argument). Re-arm from B; for each Chrome-foreground run, clear A on ABC, switch to Japanese, refocus A's field and require an `input` with `composing:true` and marked `か` before dispatch. `capture` runs after B is off the physical display and A has fresh marked text. Use `extensionTab`, then `tabInput` after T loads; the latter focuses only T's fixture field before inserting text via CDP. `minimizedWindow` and `unfocusedWindow` load the fixture's magenta marker; a physical-display stream starts before creation and stays running through AX placement. `PlacementSteps.swift` reads back the new window by native ID; use `pos` and, for the minimized route only, `restore`. For the unfocused route a human click activates the regular Parachute research window while B is already on V.

**Facts — two usable trials per route under these conditions.**

| Route | Result |
|---|---|
| CDP attach and input | No warning in either window in the attached snapshots; A stayed at **640×453** with no resize event. B logged one click, drag buttons `1,1,1,0`, exact `x日本語`, and a navigation load in each trial. A committed only on intentional Return. |
| CDP screencast on V | **22/22** distinct encoded frames in each 2.6 s sample with B fully on Space 42 and A composing. No A blur, keydown, or composition end before Return. |
| Inactive extension tab | T appeared only in B's tab list and stayed inactive. With its DOM field focused by CDP, T logged exact `日本語` while the page was hidden. A committed only on Return. |
| Minimized extension window | The API response said `normal` and unfocused; AX then reported minimized. AX accepted a virtual position while the window had no reported Space. No active key/main set request was logged for it before restore; restore produced **both** active set requests and ended A's composition. Despite final Space 42 membership, both restores sampled **on-screen physical-intersecting geometry** during the transition. No marker pixels were detected in 151 and 130 complete physical samples over the respective capture intervals. |
| Unfocused extension window; Parachute foreground | First nonempty on-screen samples were already on V at `(-1198,112,640,540)`, before the explicit AX position write and before the external AX creation callback in the selected trace. Parachute stayed foreground, Chrome's AX focus stayed on B after creation and parking, and no active key/main set request for the new window was logged. No marker pixels in 91 and 55 complete physical samples. A was not composing: a human click had activated Parachute before dispatch. |

**Inference.** The warning no longer resized A in this launch, and explicit extension window IDs avoided the earlier CDP target routing into A. The minimized route does not preserve A's IME and is not a safe whole-window creation path. The unfocused result warrants testing which state determined the initial display; it does not establish that Parachute foreground alone chooses V.

**Unverified.** No marker in complete samples does not exclude window chrome, a minimized thumbnail, or a transition between samples. The visible positive control detected the same marker in 23 frames. Encoded screencast hashes establish liveness, not visual equivalence. The earlier CDP `Target.createTarget` routes were not repeated with the flag; this run used explicit extension tab and window routing. No marked-text guarantee for Parachute-foreground creation, no physical-Mac or stock-client verification, and no Chrome engine proposal because the native-window gate failed. See [filtered evidence](evidence/silent-debugger.jsonl); raw traces are under `~/.devin-files/parachute-virtual-windows/` and the visually inspected attached screenshots (`silent-attached-confirmed-{1,2}.png`) are in its `debugger.KQlXQI/` subdirectory.

### Chrome foreground: window birth and modal surfaces

**Conditions.** Same disposable Chrome profile and silent flag, B at `(-1220,90,640,540)` on V (Space 42), and A focused on the physical display (Space 1). Each dispatch required fresh, focused marked `か` in A. For the anchor control, `anchorWindow` created H unfocused on V while Parachute was foreground; no active key/main set was logged for H from creation through its four test trials. For window birth, start the geometry observer and physical capture before dispatch; the fixture loads a magenta marker in the new page. “First on-screen” below means the first nonempty sample WindowServer marked on-screen, including alpha zero; it does not mean the first composited frame.

| Chrome-foreground route (two trials per arm) | First on-screen sample and routing | Active key/main requests and A's IME | Complete physical frames with marker |
|---|---|---|---|
| `unfocusedWindow`, without / with H | All four at `(82,132,640,540)` on Space 1 | None for the new window; A committed only on Return | 0/46, 0/46 / 0/40, 0/46 |
| `boundedWindow`, without / with H | All four at requested `(-1170,135,640,540)` on Space 42 | None for the new window; A committed only on Return | 0/50, 0/27 / 0/44, 0/46 |
| `spawnBlank` | No new native window; the active tab was already in B at `tabs.onCreated`, so no cross-window move ran | B requested key and main; A blurred and ended composition both times | 0/31, 0/50 |
| `spawnPopup` | Both first samples on Space 42 at alpha zero: `(-500,30,500,446)` and `(-1170,135,500,446)`. Both first positive-alpha samples were at the requested virtual position | The popup requested key and main before the routing acknowledgment; A blurred and ended composition both times | 0/50, 0/48 |

Both popup trials logged `windows.onCreated` → `tabs.onCreated` → routing acknowledgment → N load → first on-screen sample. These are loopback receipt and sampling times, not compositor ordering guarantees. The first popup's transparent sample at the original geometry also rules out treating the routing acknowledgment as a WindowServer positioning fence. The earlier visible marker control detected magenta in 24 complete frames in its full trace. Zero detections do not prove no flash of browser chrome or no exposure between captures; in particular, the four unbounded windows had physical on-screen geometry.

**Dialogs.** Each row compares two marked-text-gated trials per available mode. Native means the fixture clicks B with CDP but does not enable the dialog handler or chooser interception. Start with B's fixture page loaded; use `dialogNative` / `dialogManaged`, `nativeChooser` / `interceptChooser`, then the action in the table. Observe before dismissal. Cancel native dialogs explicitly; if needed, choose Leave on the disposable fixture and use `resetB` to return to B before the next gate. Do not use `resetB` to bypass a pending prompt.

| Action | Native UI and key behavior | Managed result |
|---|---|---|
| `alert` | Visible on V; one sampled active-key appearance request for the alert, neither trial showed an A blur or composition end before dismissal | `Page.handleJavaScriptDialog` dismissed both; no A interruption or active key/main set for B or its alert. One alert surface was sampled on V, so this did **not** guarantee suppression |
| `confirm` | Visible on V; no sampled active key/main set for either dialog and no A interruption before dismissal | Both dismissed, with dialog surfaces sampled and no A interruption or active key/main set for B or the dialogs |
| `beforeunload` | “Leave site?” visible on V and AX reported a focused dialog; B requested key/main, the dialog requested key, and A ended composition in both trials | Both canceled, but B still requested key/main and A ended composition in both trials. The managed trials did not establish a rendered-dialog result |
| `openFile` | System file chooser on V; B requested main, chooser requested key, A ended composition | `Page.setInterceptFileChooserDialog` emitted `Page.fileChooserOpened`; no on-screen panel, key/main request, or A interruption was sampled |
| `savePanel` | `showSaveFilePicker` sheet on V; B requested main, sheet requested key, A ended composition | The same interception emitted `Page.fileChooserOpened` and the save promise rejected with `AbortError`. No panel or A interruption was sampled; this did not save a file |
| `download` | The two clicks downloaded the synthetic response to the default Downloads directory; A did not interrupt during the samples | `Browser.setDownloadBehavior` with `deny` returned `-32601` (“wasn't found”) through the tested tab-scoped extension debugger. No managed download result; one new Chrome surface intersected the physical display, but its contents were not identified |

**Conditional Chrome engine (research only).** The narrow path worth retaining is an explicitly armed extension on a consenting Chrome profile, the silent debugger flag, and an existing B parked on V while Parachute is foreground. Keep the human's A in ordinary Chrome. Feed the preview/proxy from B's CDP screencast; map proxy positions through the displayed content rect and frame scaling to B's viewport CSS pixels. Click is a left down/up pair; drag adds ordered moves with the left-button mask held; scroll sends `mouseWheel` with CSS-pixel deltas; committed text goes to `Input.insertText` rather than macOS IME. Use explicit B IDs for inactive tabs and bounded, unfocused extension-managed windows. Retain a human stop/detach control independent of the stock client. Native chrome controls and arbitrary sites that invoke activating actions are outside this verified path. A full engine needs a pre-activation policy for links/popups and a noninterrupting modal/download path; creation hooks and post-open dialog dismissal do not provide those guarantees.

The fixture implements the mapping without a stock-client adapter: while armed on B, send newline-delimited lab commands such as `proxy {"type":"down","x":65,"y":46}`, matching `up`, `drag` between down/up, `proxy {"type":"scroll","x":140,"y":135,"deltaX":0,"deltaY":95}` and `proxy {"type":"text","text":"代理入力"}`. One live batch on V produced a B click, drag buttons `1,1,1,0`, exact `代理入力`, and scroll to 95; A committed only on intentional Return. `detach`, the extension action, and lab `stop` remain available. Stock-client event capture, coordinate conversion and pause behavior, actual file selection/saving via CDP, browser-target download control, physical-Mac behavior, and exhaustive visual isolation remain unverified.

Evidence: [filtered trace](evidence/chrome-foreground-dialogs.jsonl). Raw event, WindowServer, geometry and capture traces are under `~/.devin-files/parachute-virtual-windows/`; native V screenshots include `native-alert-1-v.png`, `gate-native-confirm-1-v.png`, `gate-native-beforeunload-1-v.png`, `native-openFile-1-late-v.png` and `native-savePanel-1-v.png`.

### Pre-dispatch routing, beforeunload guard, and downloads

**Conditions.** Same silent-debugger fixture, with A physically focused and composing fresh marked `か`, B on V (Space 42), two usable trials per route. Arm the extension on B, run `attach` and `installHooks`, and use `inspectHooks` to verify the fixture page and both bindings before the IME gate. `Page.addScriptToEvaluateOnNewDocument` installs the main-world hooks on the armed top-level B fixture document. The worker verifies the calling context URL and the current B window before routing. This fixture does not auto-install hooks on every tab or frame and does not run on external sites.

| Route | Measured result | Physical magenta marker |
|---|---|---|
| `hookTab` + `hookBlank` / `hookOpen` | Both entry points reached the extension before native dispatch; the new tab loaded inactive in B with no new on-screen native window. `window.open` returned `null` in both trials | Blank 0/59; open 0/85 |
| `hookWindow` + `hookBlank` / `hookOpen` | Both entry points produced unfocused windows; first on-screen samples were all at `(-1170,135,640,540)` on V. `window.open` returned `null` in both trials | Blank 0/86; open 0/88 |
| `activateRouted` | `chrome.tabs.update({active:true})` selected the routed tab inside B; B's original page became hidden and the target became visible. The native AX focus sampler stayed on A in both trials | 0/82 |
| `neutralizeUnload` + `beforeunload` | The early capture listener stopped propagation before the fixture's later canceling handler. Both navigations loaded D; neither produced a sampled dialog. Use `resetB` and re-enable the guard on the fresh B document before repeating | No new on-screen Chrome window sampled |
| `apiDownload` | `chrome.downloads.download` with a fixed relative path and `saveAs:false` wrote both 28-byte fixture files with matching contents, without a save chooser. **Both trials produced new on-screen Chrome surfaces on physical Space 1.** A separate gated screenshot identified Chrome's Downloads bubble over A | See screenshot; the magenta page marker is not a detector for Chrome UI |
| `browserDownload` | `chrome.debugger.getTargets()` did not list a browser target; attaching to target ID `browser` returned `No target with given id browser.` twice. Browser-scoped `Browser.setDownloadBehavior` was not reached | No new on-screen Chrome window sampled |

**IME and key:** Across all 16 trials, A committed only on intentional Return. No active key or main set request for B or a created window was logged during the samples. The page's own `document.hasFocus()` is distinct from native AX focus; neither active-tab state nor the downloads bubble implied that B became key.

**Inference and limits.** Pre-dispatch routing avoided the focus side effects of reacting to `tabs.onCreated` and `windows.onCreated` in this fixture. It does not implement `WindowProxy` compatibility: a site that writes to the returned window, uses `opener`, depends on window names, or expects native popup behavior will differ. Other activation forms (e.g. auxiliary clicks), nested frames, unrelated navigation, and other beforeunload registration or removal paths were not tested. Only the early guard route was tried, not `tabs.remove`. Blocking beforeunload can discard work; the fixture guard is explicit and not a product default. `detach` / lab `stop` remove the injected script and current hooks while attached; if Chrome detaches externally, reload the fixture to clear any remaining document hooks. Zero marker samples are not proof of zero browser-chrome exposure. The downloads bubble means `saveAs:false` alone fails the unchanged-human-screen gate; no browser-target ID was obtained by the tested extension route, and no browser-debug listener or stock client was used.

Evidence: [filtered trace](evidence/chrome-preflight.jsonl); raw traces, extractor, and the physical screenshot `preflight-download-ui.png` are under `~/.devin-files/parachute-virtual-windows/`.

### Profile download UI and registered-window routing

**Conditions.** Disposable Chrome profile with the silent debugger switch, A on physical Space 1, B on V/Space 42, one Chrome process, no sign-in. A passed the focused, marked-`か` gate before each trial. Keep the extension action and detach/stop available. The loopback fixture is not a product integration.

- **Downloads:** With `downloads.ui`, run `disableDownloadUi`, do the IME gate and `apiDownload` twice, then run `enableDownloadUi`. Both files matched the fixture payload. Neither physical screenshot showed the Downloads bubble, shelf, or chooser; A committed `か` only on Return. The geometry observer started shortly after dispatch, so the windows and pixels sampled do not exclude an earlier transient. [Chrome documents](https://developer.chrome.com/docs/extensions/reference/api/downloads#method-setUiOptions) that `setUiOptions` affects **every window in the profile**. Toggling around an AI download shortens the affected interval but also hides UI for concurrent human downloads; this is not AI-only suppression. The fixture explicitly re-enabled UI and attempts to restore it on orderly stop.
- **Iframes and same-document navigation:** From the parked B fixture, use `attach`, `registerWorkspace`, then relay `navigate` to `/trial?role=B&workspace`. Click viewport points `(50,389)` and `(119,389)` in the iframe. In both trials, the iframe's `_blank` opened an inactive marker tab in B. After `history.pushState`, `window.open("")` returned a handle; assigning `location` loaded the child, a delayed `postMessage` delivered the test payload, and `close()` removed the child. A committed only on Return; the marker was absent from 124 complete physical samples.
- **Window scope:** Static MAIN and isolated scripts are scheduled at `document_start` in all matching frames. The MAIN script leaves native `open` and link behavior alone until an isolated port is authorized for B's Chrome window ID. The fixture uses `registerWorkspace` in place of a product registration handshake. Each request checks the originating tab's current window and the child handles are per document. The document-start scope decision is asynchronous: an early inline script can still get the native function before authorization. Same-origin iframe and SPA behavior were measured; cross-origin/OOPIF timing, unmatched origins, frame moves and script races were not.
- **Compatibility:** The returned object forwards write-only location and close; `postMessage` is a synthetic event with no `source`, no opener, JSON transport, and no buffering until the destination frame is ready. The iframe trial observed `event.isTrusted=false`, no source, no opener and no readable location. A flow requiring a native `WindowProxy`, named-window reuse, synchronous `document.write`, transferables, or bidirectional opener messaging is not supported. An out-of-scope destination is denied by the worker rather than opened natively. This fixture limits network destinations to the explicit Wikimedia sites and the original loopback origin. Neither login flows nor all matches on arbitrary sites were tested.

### Public workflow on V with competing physical input

**Procedure.** Under the same conditions, start B at `https://www.wikipedia.org/`. Target the real donation `_blank` anchor (only load the landing page; do not submit anything), navigate B to Wikipedia's Special:Search, relay the click at `(175,226)`, text `Japanese language` and Enter, then click the article result. Send a 550-pixel wheel delta, capture 2.6 seconds, then send back/forward. Use `workspaceState` and `workspaceTabs` to verify outcomes. Compile `evidence/fixture-debugger/human.swift` with `swiftc` and run it with argument `17` after the IME gate while dispatching the relay. The human fixture assumes physical A at `(60,110,640,540)`; it moves the real cursor, clicks the counter and refocuses the entry between intentional commits, then posts `ka`/Return via the HID tap. These are synthetic actions, not a real person or stock-client trial.

**Measured, two trials.** The real `_blank` link loaded the Wikimedia landing page inactive in B. The first run's readback showed two inactive landing tabs and the second added one; the first count is not proof of double dispatch because there was no immediately pre-click tab snapshot. Search input was exact, both result pages loaded, both opened the article and scrolled from y=0 to y=550, and back/forward returned to the results and article. The public portal's donation overlay blocked our initial search click; Special:Search avoided it. The two article screencasts delivered 24/25 and 16/16 distinct encoded frames. The magenta detector was active during 361 complete physical frames, but the public pages had no unique magenta marker. No new physical Chrome layer-0 window was sampled; two transient geometry IDs were sampled on V. This does not rule out a brief browser-chrome change or another window layer.

**A's keys and IME.** Each public run delivered all 52 expected keydowns (`k×17`, `a×17`, `Return×18`) and all six counter clicks to A. No A page event reported loss of document focus; successful AX reads named A throughout, one AX read failed, and no active key/main request for A, B, or the sampled new windows was logged during dispatch. Text fidelity was **not** exact: 6 and 3 of 18 committed syllables were `あ` instead of `か`. The same physical driver with no relay dispatch reproduced 4 and 6 substitutions. That control disproves the relay being necessary for the substitutions; it does not identify the cause or prove no effect on their rate. Human-side character integrity is still unverified with real hardware input.

Evidence: [filtered trace](evidence/chrome-workspace-relay.jsonl). Raw events, geometry and frame logs, download screenshots `site-ui-{1,2}.png`, and `extract-workspace.py` are under `~/.devin-files/parachute-virtual-windows/`.

## Compositor hosting and WindowServer ownership

| Mechanism | Measured or source fact | Does not establish |
|---|---|---|
| SCWindow source | In prior runs fully parked B could render live with preview closed. Across a Mission Control switch with unchanged B window geometry and membership, B disappeared from the on-screen list and 12 captures had the same hash. | Whether a hosted compositor context would keep Chromium producing frames. |
| `CALayerHost` | An owned producer explicitly published a CAContext ID and a second process visibly rendered changing `HOST TICK` values. The separate window lookup returned nil for visible Chrome B and for the producer's ordinary AppKit window. | That an external window ID identifies a hostable CAContext; that attaching a consumer overrides upstream renderer throttling. |
| Native window property calls | [Existing external VM readbacks](PRODUCT-VIRTUAL-WINDOWS.md) showed no membership change from `SLSMoveWindowsToManagedSpace` / `SLSAddWindowsToSpaces`, nor a verified frame/alpha change from tested foreign-window setters. External `SLSOrderWindow` returned 1000 on minimized B; level setter returned 0 but did not restore it. | Which exact permission check rejected each request; same-owner movement controls and privileged counterfactuals were not measured here. |
| Dock | Local signature inspection exposed `com.apple.private.skylight.universal-owner` and `com.apple.private.SkyLight.displaycontrol`. SIP reported enabled. | SIP alone caused those outcomes, that universal ownership is sufficient for every operation, or that foreground Dock behavior can be reproduced from Parachute. |

**Lookup boundary.** On this VM's SkyLight, disassembly of `SLSGetWindowLayerContext` shows a mapped-window lookup and a `CGSCurrentProcessOwnsConnectionID` check with a nil return on failure. The nil readback for the owned ordinary window means this is not a positive control for that getter; the separate producer-published ID is a positive control for hosting only. Chromium's [remote layer declarations](https://github.com/chromium/chromium/blob/main/ui/base/cocoa/remote_layer_api.h) likewise distinguish a producer's published ID from a native window ID. Chrome B could not be attached by this route, so minimized, offscreen, hidden and occluded Chrome hosting are unmeasured. No attempt was made to bypass the ownership check.

**Reproduce the control.** Build `evidence/LayerHostProbe.m` with `clang -fobjc-arc -framework AppKit -framework QuartzCore` from this directory. Run the resulting binary with `produce 55`, then in another process with `host <printed context ID>`. The counter and producer heartbeat should advance independently of the consumer capture. `lookup <fixture window ID>` queries only the specified native window.

## Supported app-local extension points and injection feasibility

**Measured signing facts:** Chrome was signed with `kill,restrict,library-validation,runtime`; TextEdit had no runtime flag but was sandboxed; Safari had library validation and sandbox entitlements. The locally signed Parachute had neither runtime nor library-validation flags. No `disable-library-validation` or `allow-dyld-environment-variables` entitlement was found in these inspected entries. Missing flags on an Apple system binary do not establish that SIP will allow a foreign library. These were signing readbacks only.

**Owned-process control:** Built the two tiny C fixtures below and tested with SIP enabled. The marker ran in the plain host only when requested. With the same host re-signed for hardened runtime, the host's main function still ran but the marker did not. This demonstrates an owned-process load boundary, not the precise system check or any way to bypass it. It does not establish that the constructor can run in Chrome or an Apple process.

```sh
# From the repository root, with TEST_DIR set to a private existing VM directory.
clang -Wall -Wextra -Werror research/ai-workspace/evidence/OwnedLibraryHost.c -o "$TEST_DIR/host"
clang -Wall -Wextra -Werror -dynamiclib research/ai-workspace/evidence/OwnedLibraryMarker.c -o "$TEST_DIR/marker.dylib"
cp "$TEST_DIR/host" "$TEST_DIR/hardened-host"
codesign --force --sign - --options runtime "$TEST_DIR/hardened-host"
"$TEST_DIR/host"
DYLD_INSERT_LIBRARIES="$TEST_DIR/marker.dylib" "$TEST_DIR/host"
DYLD_INSERT_LIBRARIES="$TEST_DIR/marker.dylib" "$TEST_DIR/hardened-host"
```

| Boundary | Feasibility for workspace control |
|---|---|
| Direct library injection into a third-party or system process | Not tested. Signing metadata does not imply a supported execution path; Chrome's observed flags are contrary evidence. Do not assume launched-by-Parachute is an authorization to load arbitrary code into the app. |
| App-owned plug-in / helper | Strong control over an owned renderer or fixture, not over arbitrary app windows. A supported plug-in can give an app-local API only where the host intentionally exposes one. |
| Input method / Services | User-selected input methods and user-invoked Services can be useful semantic surfaces. Neither is evidence of a second independent native IME or arbitrary target delivery. |
| Chrome Native Messaging | Supported connection between a consenting extension and an allowlisted helper. Helper runs outside Chrome; it does not itself grant native input routing, CDP, or hidden compositor access. |

Only the self-built host was subjected to the library-load control. Chrome, Skydive, Codex, SIP and TCC were not modified. The least-coupled next live trial is the browser-local transport, not a system-process modification.

## Chrome new-window birth after the reboot

**Conditions.** Disposable Chrome profile, never-key B parked on V, Parachute verified foreground before each dispatch. The regular Parachute research fixture (no product parking session) ran two usable sets; the installed product ran one after clearing an unrelated Developer Tools Access prompt and hiding the Simulator window that intercepted the picker click. The gate was foreground Parachute, not marked text in A. The Dock calls in the regular-window control activated a different disposable Chrome instance and are not usable target trials.

**Measured with the installed product.** Every new standard Chrome window was first sampled on physical Space 1, then sampled on V (Space 40). Times below are milliseconds from dispatch; the AX callback is from the separate observer, not the product's internal callback.

| Route | First physical geometry | External AXWindowCreated | First virtual geometry | Physical capture |
|---|---:|---:|---:|---|
| AX File → New Window | 117.5 | 112.8 | 176.1 | 7 complete frames, no unique content marker |
| AppleScript make new window | 276.8 | 303.6 | 314.9 | 39 complete frames, no unique content marker |
| Dock New Window | 647.7 | 689.0 | 703.4 | 26 complete frames, no unique content marker |
| `target=_blank` | No new native window | None | — | C loaded and took page focus; 0/43 complete frames with its marker |
| `window.open` popup | 148.4 | 149.1 | 180.5 | C marker visible in 1/7 complete physical frames |

The popup marker appeared at presentation time 736.417 s, between the first physical and first virtual geometry samples. The regular-window fixture left the AX, AppleScript and popup windows on the physical display in both usable sets; `_blank` reached C without a new native window. The three non-marker routes' capture counts do not establish that their chrome was never drawn. Chrome became foreground after each installed trial, so the foreground gate did not prevent activation.

**Inference and limits.** These routes did not establish native birth on V. Installed auto-parking took effect, but did not prevent popup exposure. External notification time is not a measurement of the internal product callback or exact move dispatch. An absence of marker frames is not proof of zero physical exposure, and A's IME was not tested in this foreground setup. The results do not explain the previous window relocation during display setup.

Evidence: `evidence/chrome-window-birth.jsonl`; raw VM trace: `~/.devin-files/parachute-virtual-windows/active-placement-va6ulmar/` (installed) and `active-placement-psmhdr91/` (regular-window control). `ChromeDisplayTimeline.swift` records native frame, Space and the external AX creation notification on the same uptime clock.

## Extension parking of key-history windows and relaunch

On the VM (Chrome 159), each parking trial clicked physical B and verified it was focused, then refocused physical A and waited for marked Japanese `か` before dispatch. Chrome stayed foreground; Parachute was not foreground. Both minimized variants minimized B before starting the IME gate. All eight trials switched the active menu-bar display from physical to V and ultimately placed B on V (Space 243, from physical Space 1).

| `chrome.windows.update` route, two trials | B active appearance requests (key/main, by native window ID) | A commits only on Return | Physical marker during dispatch intervals |
|---|---|---:|---|
| Position, `focused:false` | Neither / neither | 0/2 | 1/18, 1/14 |
| Position + width/height, `focused:false` | Both / neither | 0/2 | 2/16, 1/22 |
| Minimized → normal with V bounds, `focused:false` | Key only / both | 1/2 | 13/23, 17/34 (0 before dispatch) |
| Move while minimized → normal, `focused:false` | Both / both | 0/2 | 10/20, 19/40 (0 before dispatch) |

Other Chrome window IDs requested active appearance in several intervals, including both position-only trials. B's lack of a logged request is not evidence that A stayed focused. Both minimize routes returned `state:"minimized"` from the restore call even though the WindowServer later showed B on screen at its requested V bounds. The normal-window marker was already visible before dispatch, so those counts measure how long it remained visible, not newly exposed pixels. The minimized-window counts do show new physical exposure during restore. No marker was detected after the measured dispatch intervals. No route passed, so the reverse placement was not tested and the production path was left unchanged.

For relaunch, a research-only unpacked extension snapshotted two already parked synthetic windows by distinct fixture URL. After a graceful quit and session restore, the startup worker matched both new Chrome window IDs and called `windows.update` with the saved V bounds and `focused:false`. In two completed trials the first on-screen samples were already on V at alpha zero. Update acknowledgments arrived 90 and 108 ms after those samples, respectively, and before the first positive-alpha samples. The calls did not change the restored bounds; this is evidence of Chrome's own session placement in this layout, not an extension guarantee of first-frame parking. The physical capture found 0/267 and 0/281 marker frames. An earlier attempt timed out waiting for update acknowledgments but likewise sampled V placement and 0/277 physical marker frames. The two completed trials waited out the old fixture's outstanding long poll before queuing repark; the timeout's cause was not independently verified.

The marker counts do not rule out browser-chrome-only exposure or a flash between samples. This test did not use Parachute's guarded setup relaunch or verify an A composition across Chrome exit. The relaunch harness used `--restore-last-session --silent-debugger-extension-api` and `ChromeDisplayTimeline relaunch` to observe both Chrome PIDs. See [filtered trace](evidence/chrome-extension-placement.jsonl) and `extension-placement-b/`, `extension-relaunch-a/`, and `extension-relaunch-b/` under `~/.devin-files/parachute-virtual-windows/` for raw logs. `fixture-debugger/window-placement.js` is loaded only by the VM fixture's unpacked worker.

## Tab transplant between physical and virtual windows

With Chrome 159 foreground on the VM, the fixture clicked physical B and verified it was focused. With fresh marked `か` in physical A, it created a new unfocused blank window at V bounds, moved the original tabs, and removed the blank. The reverse used a fresh unfocused window at B's exact original bounds. Both directions were measured twice per variant. The old window closed when its last tab moved; the original tab IDs and order survived. When the blank tab was removed in the three-tab arms, the first tab was selected; `tabs.update({active:true})` restored the original middle tab without keying the window.

| Variant | Scroll by original tab: before → after park → after restore (px) | Physical marker frames during park | Physical marker frames during restore |
|---|---|---|---|
| Move all three at once | 165/165/165 → 0/165/165 → 0/165/0 | 4/22, 6/30 | 11/20, 8/16 |
| Move active tab first, then remaining tabs | 165/165/165 → 0/165/0 → 0/165/0 | 5/22, 6/24 | 11/16, 19/28 |
| Single tab | 165 → 165 → 165 | 6/25, 4/26 | 20/26, 19/28 |

In all six round trips A committed only on intentional Return in both directions. No active key/main appearance requests were logged during those dispatch intervals. The physical display kept the sampled active menu bar. The outgoing physical window's last sample was still on Space 1. The new parked window's first on-screen and first positive-alpha samples were on V (Space 243); no geometry sample of the replacement intersected the physical display, and there were no post-park marker hits. The during-park counts include the already visible source's tail. On passive restore the new window was physically visible on Space 1 as intended, without keying. In two separate follow-ups, deliberately clicking the restored title bar transferred AX focus, logged active key and main requests for the restored window, and ended A's composition.

The active tab preserved scroll in every arm. Both three-tab arms lost background-tab scroll; two no-move controls using the same focus/IME gate and CDP readback retained all three offsets. The exact event that reset scroll was not isolated. Form values, the live JavaScript token, per-tab session storage, and the synthetic cookie survived; actual authenticated sites were not tested. Same-document back and forward reached the expected entries on every tab. The single-tab result does not establish a general state-preserving park/restore path, so production wiring and the guarded parked-window relaunch remain unchanged.

See [filtered trace](evidence/chrome-tab-transplant.jsonl), the research-only `fixture-debugger/tab-transplant.js`, and raw logs under `~/.devin-files/parachute-virtual-windows/transplant-b/`, `transplant-controls/`, and `transplant-followup/`. Physical capture detects the fixture marker, not arbitrary browser chrome or a flash between samples.

### Three-tab scroll repair and the physical tail

With the same Chrome-foreground, key-history B and marked-`か` gate, the fixture read each tab's top-level `[scrollX, scrollY]` through CDP, moved the tabs, restored the active tab, and then restored the offsets with instant scrolling. In both unmodified-visibility trials, one background tab read y=0 before repair on park and a different background tab read y=0 before repair on restore. All three read y=165 immediately after repair and on a separate readback in both directions. A committed only on Return. The test does not cover nested scrollers, focused elements, or selections.

| Park variant (two trials each) | Marker frames from dispatch to end of observation | Marker frames after concealment acknowledgment or return | A committed only on Return |
|---|---|---|---:|
| Scroll repair, no concealment | 5/20, 7/34 | — | 2/2 |
| Select a temporary blank tab in physical B before moving its original tabs | 10/50, 11/49 | 8/48, 9/47 | 0/2 |
| External `SLSSetWindowAlpha(0)` | 9/26, 10/27 | 8/25, 9/26 | 2/2 |
| External `SLSOrderWindow(…, 0, 0)` | 12/32, 9/36 | 10/30, 8/35 | 2/2 |

Selecting a blank tab logged active key and main requests for the physical source B in both trials. Alpha returned 0 but B stayed at sampled alpha 1; order-out returned 1000 and B stayed on-screen until transplant. Neither native attempt logged active key/main requests. The active menu-bar display stayed physical in every trial. The last detected marker was 294–406 ms from dispatch, rounded to the nearest millisecond. The marker was absent after the observation intervals (0/78 complete samples), and replacement geometry was on V from its first on-screen sample. These are physical capture samples, not a guarantee against exposure between frames.

The scroll gate passed for the fixture but the tail gate did not. No production path, installed E2E, ZIP, or product instructions changed. See [filtered trace](evidence/chrome-tab-transplant-tail.jsonl), `TransplantNativeHide.swift`, and raw logs under `~/.devin-files/parachute-virtual-windows/transplant-tail-a/`.
