# Menu continuity without holding human input

## Coordinate priority: Blender on a virtual 1 px strip

Reused the `b4a6605` Krita geometry and legacy preview rather than rerunning the Krita matrix. Stock Blender 5.3.1's default Box Select ran in a 1110×650 pt window at (−1210, 46) on a 1× virtual display, with zero overlap with the physical display. The separate cover measured 1109×650 pt, leaving a 1 backing-pixel strip; its interior and the pointer path were covered. The proxy's held frame showed the viewport marquee, and the same crop returned to its pre-gesture pixels after release. A listen-only receiver PID tap recorded all 11 tagged posts (2 hover, 2 down, 5 drag, 2 up); the prime-related extra event was excluded by tag. This is both receiver ingress and a rendered effect, not proof of the internal capture state or native Move gizmo equivalence. The interval yielded 16 legacy snapshots and zero complete SCK samples. A got its drag up, next hover and down/up and stored `abcd`; the real pointer remained outside B for every tagged post. No target changes or Chrome APIs were used.

Repeat the Blender steps in [COORDINATE-RELAY](COORDINATE-RELAY.md), but use `--placement covered --reveal-strip 1 --legacy-preview` and concurrently start the README's listen-only `.work/mouse-tap PID 15` before the gesture. Evidence: `.work/blender-onepx/proxy-{before,held,after}.png`, geometry and events in its JSONL, and `.work/blender-onepx-pidtap.log`.

## Menu comparison

Agent Screen [54f8879](https://github.com/Fanzzzd/agent-screen/tree/54f8879) separates known AX menu-opener classification (`apps/macos/src/mac/shared_app/mod.rs`), the coordinate entry point's right/control-click and AX hit classification (`mac/input/mouse.rs`), and post-open recovery (`mac/menu_guard.rs`, `mac/ax/menus.rs`). At this revision `menu_guard.rs` is directly under `mac/`. Its early guard can start a **human-input hold** before dispatch; its cleanup distinguishes accepted `AXCancel` from disappearance of the matched window. This experiment borrows the risk classification and disappearance check, **not** the input hold.

Both triggers were deliberate isolated-VM diagnostics: an owned blue NSView with custom drawing exposing an AXGroup, and the editor on a throwaway page in unmodified Safari. Both used `AXShowMenu` solely to get a reproducible native tracking loop; preliminary private clicks into the owned window did not log pad receipt or open the menu, so this is not evidence that those coordinate clicks are safe or would hit arbitrary custom menus. The preflight refused the known Safari context request; the drawn view's role did not reveal its side effect. A separate foreground editor received one tagged HID key at a configured offset from the trigger, independent of menu observation, AX return or close. No event was held, replayed, discarded by the harness, or redirected; the owned fixture's menu log corroborates the early missing keys. The observe arm cleans up after 330 ms from detection, not before the next key. The cancel arm looks for a new PID-owned popup row, uses an AX hit/parent walk to request cancellation, and separately checks that the same row disappeared.

| Arm | Custom-drawn control | Safari |
| --- | --- | --- |
| No trigger | A stored the key | A stored the key |
| Opener preflight, key ~25 ms | AXGroup not classified; dispatch opened the menu; A missed the key | Known context route refused; no menu; A stored the key |
| Late cleanup, key ~24 ms | A missed the key | A missed the key |
| Immediate cleanup, key ~0.4 ms | A missed the key | A stored the key |
| Immediate cleanup, key ~24–25 ms | A missed the key | A missed the key |
| Immediate cleanup, key ~128 ms and ~267 ms | A stored both single-key trial markers | A stored both single-key trial markers |

Every opened menu in the final matrix returned success from `AXCancel` and was observed to disappear. A remained sampled foreground in every arm. Thus native menu tracking can steal the next key without changing the sampled foreground app. Safari's ~0.4 ms marker was sent before detection and can beat the opening race; it does not establish protection by cancellation. The ~24–25 ms losses disprove post-open dismissal as a lossless guard without holding keys. The two later successful offsets are observations, not a safe lower bound. A known menu-opening operation can be vetoed without delaying the human; an ordinary coordinate in an unknown GUI cannot be certified safe by a negative AX hit. Cleanup is damage limitation, not prevention. This tested native menus, not arbitrary custom-drawn popovers, physical keyboards, or IME.

## Reconcile outcomes without duplicate input

Munim [a41b6d2](https://github.com/munimtechnologies/munim-computer-use/tree/a41b6d2), `macos/Sources/main.swift:insertTextWithoutFocus`, reads old text and selection, calculates the expected edit, then verifies readback. A timed-out edit may still land even when immediate readback is unchanged; unreadable, timed-out and differently changed results do not trigger another insertion. Keep those distinctions, not Munim's focus-taking fallback.

| Result | Coordinate evidence and caller action |
| --- | --- |
| **Refused** | Proof no requested input was dispatched; e.g. known menu risk before any post. A new attempt requires fresh preflight and a new decision; the existing ID may already be consumed. If only priming was sent, report it separately; the receiver may already have changed. |
| **Effect observed** | Compare a fresh identity-bound baseline and postcondition; use stable pixels or an independent receiver oracle. The Blender held marquee confirms the requested in-progress effect; its disappearance alone does not confirm selection. For menus, AX success is acknowledgment; a matched row disappearing confirms only that menu's closure, not A's key receipt. |
| **Indeterminate** | Includes timeout, crash after claim, partial gesture, stale/unreadable pixels, unexpected change, or a posted action whose expected result is not visible. Do not resend, switch routes, or generate a new ID to bypass the existing durable claim. Reobserve the same target with a fresh frame and an effect-specific oracle; only independent proof of non-application and no pending delivery can justify considering a new intent. A negative visual sample or a duplicate response is not that proof. |

The broker already claims IDs before priming/dispatch and compares stable pixels; no product or broker path changes were made.

## Reproduce in the disposable VM

Build the standard fixture in the README and the separate probe:

```sh
xcrun swiftc -swift-version 6 -parse-as-library -D ROUTING_PROBE \
  Control.swift MenuTiming.swift -o .work/menu-timing
python3 menu_timing_trials.py .work/menu-drawn drawn
python3 menu_timing_trials.py .work/menu-safari safari
```

This intentionally risks a single synthetic keystroke in each arm and must not run while a human is working. Use a fresh output directory and close unrelated menus. The final raw traces are under `.work/menu-timing-{drawn,safari}-final/`.
