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
