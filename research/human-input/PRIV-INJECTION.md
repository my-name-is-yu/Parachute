# Privileged dylib injection — barrier measurement (VM, SIP enabled, root available)

Measured by lead, not sidekick. Own test targets only (`.work/priv/`), synthetic.
Target = tiny C binary; injected dylib writes `/tmp/priv_marker.txt` from a constructor.
Injection attempted via `sudo lldb -p <pid> -o 'expr (void*)dlopen(path, RTLD_NOW)'`.

| Target signing | Root attach | dlopen injection | Why |
|---|---|---|---|
| Non-hardened (ad-hoc, no runtime) | ok | **success** (marker written) | no hardened runtime |
| Hardened runtime + `get-task-allow`, dylib ad-hoc signed | ok | **blocked**, `dlopen` returns NULL | library validation: "mapping process and mapped file (non-platform) have different Team IDs" |
| Hardened runtime + `get-task-allow` + `disable-library-validation` | ok | **success** (marker written) | library validation off |
| Hardened runtime, **no** `get-task-allow` | **blocked** ("Not allowed to attach to process") | n/a | task-access denied; `sudo vmmap` still reads memory |

## Facts
- The blocker for injecting into a hardened app is **library validation**, not debugger/task access. Even as root with `get-task-allow`, an ad-hoc (different-Team-ID) dylib is rejected unless the target also carries `com.apple.security.cs.disable-library-validation`.
- A hardened app **without** `get-task-allow` cannot be attached to at all (even as root, SIP on), so codeless remote-thread injection has no attach primitive. (Root can still *read* memory via `vmmap`/`task_for_pid`.)

## Implication for unmodified third-party apps
- Real Google Chrome / most notarized apps ship hardened runtime + library validation, **no** `get-task-allow`, **no** `disable-library-validation`. => **generic dylib injection is not possible on stock macOS (SIP on), even with admin rights.**
- Injectable classes: (a) non-hardened apps (DYLD at launch), (b) hardened apps that opt into `disable-library-validation` (some Electron builds), (c) anything we launch and can re-sign without hardened runtime (our Chromium-snapshot result). Real Chrome fails re-sign-and-run (phase 5–6).
- To inject into an arbitrary hardened app would require either SIP/AMFI off (platform-signing the dylib) — not a shippable product constraint — or an Apple-granted entitlement we don't have.

## Consequence for architecture
The per-app in-process virtual-cursor independence (independent pressed-state + tracking) that passed §7 for Chromium/Electron is **not deliverable to unmodified hardened apps via injection on stock macOS**. For those, fall back to non-injection routes (CDP for browsers; AX for geometry; gesture-boundary handover for WindowServer-owned UI) or evaluate whether WindowServer attributes button state per event-source/connection (open test).
