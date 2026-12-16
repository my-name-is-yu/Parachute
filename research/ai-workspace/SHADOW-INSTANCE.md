# Shadow browser in the same macOS session

**Research scope:** an isolated VM, Apple Silicon, macOS 26.6.2 / 25G83, Chrome 159.0.8154.107. Only temporary Chrome profiles and an HTTP origin on loopback were used. The user/GUI session was shared; each Chrome browser had a distinct PID. The harness did not inspect the keychain or access any real browser profile. This is a process-isolation experiment, not a recommendation to clone real application profiles.

## Live-copy and second-instance results

| Check | Result |
|---|---|
| Source still running; clone integrity | SQLite `quick_check` returned `ok`; the clone contained one nonempty encrypted row for the synthetic cookie; no root `Singleton*` files copied. |
| Synthetic authenticated request and localStorage | A (10749) and B (10909) each sent the valid cookie; each read the same localStorage sentinel. B had not been to the seeding endpoint. This verifies Chrome read its encrypted cookie in the second instance, not the exact Keychain item/access-control path. No keychain prompt telemetry was collected and the tested logs did not report a Keychain error. |
| Settings, extensions, saved password | Both sent `Accept-Language: fr,en-US;q=0.9,en;q=0.8`; the copied `fr,en-US` language setting applied at runtime. The seeded home-button setting did not survive source startup. Installed extensions and a saved-password record were not seeded or tested. |
| Copy timing control | The first run copied before Chrome persisted the cookie and localStorage. B had neither state. The successful run waited for an encrypted source row before snapshotting. Do not use a successful request by A as a disk-persistence check. |
| TextEdit and Safari | `open -g -n -a` returned 0 and concurrent second PIDs persisted through the roughly four-second sample for each. This did not test Safari profile isolation or background input. Prior [TextEdit experiments](WORKSPACE-STATUS.md#別-pid-と日常の環境) also observed a shared synthetic document across PIDs; process separation does not separate the backing file. |
| Electron | Two processes of a synthetic fixture initialized independent data directories selected with `--user-data-dir` (the fixture maps the flag to `app.setPath("userData", …)`). This is not evidence that every Electron app honors the flag or avoids its own single-instance lock. Neither native app tested refused a second PID; Chrome's same-directory launch is the known forwarding control, not a separate process. |

## Refresh and staleness

The ordered test against the same origin, with both browsers still running, produced the same result in the initial run and the final batch:

1. Refresh B through the fixture's HTTP endpoint. B accepted the new cookie; A still sent its old cookie, which the origin rejected.
2. Refresh A through the fixture's HTTP endpoint. A accepted the new cookie; B still sent its previous cookie, which the origin rejected.

Each destination updated through the server's `Set-Cookie`, not by importing the other browser's cookie or replacing a live database. This isolates origin rotation from local storage: locally both browsers retain a cookie, yet only the last refresher is authenticated. No explicit sign-out or real-site refresh/import was tested; server-side sign-out that revokes the shared session can affect both, while a purely local cookie clear need not propagate.

## Interaction matrix: setup blocked

B was moved after launch to `(-1225, 110, 640, 540)` on the extended virtual display; that shows parking, not birth on that display. In the final batch, all 10 attempts (two each for `_blank`, new window, canvas drag, shortcut and PID-targeted typing) stopped before delivering B's action. A stayed focused and the reported input source was Japanese, but DOM input was plain `k` then `ka` with no composition events. An AX focus step in the retry did not change the result. Input-source selection alone was not a valid marked-text control; the cause of the mismatch is unverified.

**No usable interaction trials**: no conclusion on A's composition during B input, B's new-window placement, physical exposure, or unmodified Skydive/Codex compatibility. The next control should establish native marked text before launching B, then verify it again once both PIDs are live and B is parked. If only the synthetic keys fail, use manual Japanese composition as the control rather than simulating marked text in the page.

## What a process boundary can and cannot isolate

- A separate PID gives AX and `CGEvent.postToPid` a different app endpoint. It also stops Chrome singleton forwarding when the browser has a different user-data directory. It is **not** a new native focus domain. Both apps still share WindowServer, frontmost-app selection, InputMethodKit, displays and Spaces. An operation addressed to B can still ask macOS to activate B; A can lose its key window or composition without receiving the original input.
- An APFS per-file clone is not an atomic snapshot of a directory. A successful SQLite integrity check only covers that database, and persisted state can lag browser memory. Copy browser-owned stores while the source is quiescent if consistency matters; SQLite's online backup API gives a transactionally consistent copy of the **cookie DB**, not of localStorage, Preferences, extensions, credentials or session restore collectively. A new user-data root also does not sandbox the copied data from the same macOS user.
- Sharing a server login is not sharing live state. Two local cookies can be valid concurrently on one site and immediately diverge on another. A rotation, revocation, CSRF change, sign-out or device-binding challenge can invalidate one or both. Do not replace a live browser's SQLite files, synchronize WALs, or write a shadow DB back into a real profile. An origin-mediated refresh or separate account must be evaluated independently.

## Reproduce

1. Start Chrome on an isolated user-data directory and serve a local fixture only. Have the origin issue a persistent, HttpOnly synthetic cookie and record booleans for cookie acceptance and a `localStorage` sentinel, not the cookie value. Allow the browser to commit writes; an HTTP request carrying the token can already succeed before the row is on disk.
2. Copy the synthetic `Default` and `Local State` into another new root; leave the root's `Singleton*` files behind. Make the cookie destination using SQLite online backup from a read-only source connection, verify `PRAGMA quick_check`, and do not reuse copied DB sidecars. The remaining per-file stores are best effort. Launch the same Chrome binary under the same macOS user with the new user-data root, check distinct browser PIDs, then use the local origin to verify the cookie and localStorage without printing credential material.
3. Park B on the one extended virtual display. Then, for each action (AX link, AX File → New Window, per-PID canvas drag, Cmd+L, Unicode key), verify native Japanese marked text on A's test page **before** delivery. Report separately the target effect, A's blur/early commit, and the new window's first sampled geometry. Events that merely post successfully without a page effect or shortcut state change are not successful input trials.

The original VM uses `~/.devin-files/parachute-virtual-windows/shadow-state.py` from the repository root with the fixture/helpers in [HANDOFF.md](HANDOFF.md); the one-off wrapper still has VM-local helper paths. The corresponding output is in `shadow-state-final.log` and `shadow-native.log` in that directory. [Selected synthetic results](evidence/shadow-instance.jsonl) are available in the repository. The test site models a new server token invalidating the prior token, not a general authentication implementation. Run against synthetic data only.
