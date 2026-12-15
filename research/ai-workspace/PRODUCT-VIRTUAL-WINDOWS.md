# Virtual windows: first integration

Use one controller owned by the existing camera app. It owns a shared, lazily created extended display and one record per parked window (AX element, CG window ID, original position and Space, optional preview). The camera displays, streams and menus continue to work independently. The Window Picker lists running windows, not apps; it deliberately does not launch or activate an app on the user's behalf.

Two placement options are worth distinguishing. The research 1 px straddle preserves the original Space, but needs another window to cover nearly all of the source. That is not a safe product default. Instead, place the entire source on a separate display and verify its actual WindowServer rectangle. Refuse windows that cannot fit without resizing. This avoids dependence on the position or visibility of any human window, but cross-display placement can make the target key: it is not yet a never-steal operation.

An on-demand, nonactivating preview takes window-specific ScreenCaptureKit samples. Closing a preview stops sampling, not rendering on the virtual display. Restore moves the original window back; it never terminates the target. AX matching, permission checks and containment are required before claiming a window is parked. A periodic check reports invalid placement rather than repeatedly moving the user's windows. This cannot guarantee that changes to the display topology or a third-party app's own window movements never expose its window. Do not park sensitive material based on this prototype.

Input delivery and unmodified Skydive/Codex discovery are not part of the first integration. A preview is read-only; seeing its pixels does not mean a third-party client can independently act on the parked source. Native conditions and secure recovery still need testing on a real Mac.

## Current verification

After mode application returned, the dedicated display reported active but also main, mirrored and zero-sized, and was absent from the active-display list. After its CoreGraphics reconfiguration callback, it had a nonoverlapping 1280 × 720 rectangle, was present in the list and was neither main nor mirrored. Parachute now waits for that callback with a three-second timeout before moving any window.

In the VM, Chrome parking, opening a preview and restoring one window were observed through the menu. Three identically positioned windows did not all render: 12 ScreenCaptureKit samples per window gave 12, 1 and 1 distinct images. Staggering their positions on the dedicated display gave 12/12 unique images per window during one additional virtual-display add/remove sequence, with no main-display intersection in the samples. This doesn't guarantee non-exposure across all topology changes.

Full-display handoff is **not** never-steal: in a same-PID Chrome test A started composition, then parking B3 caused an observed blur and `compositionend か` before Return. No stock client ran in the VM. Use [実機テスト.md](実機テスト.md) and [virtual-windows-fixture.html](virtual-windows-fixture.html) for synthetic real-Mac checks.

The separate Chrome harness measured 22 samples over 10.91 s for a covered 0 px window, with only three distinct clock images and no marker change after a DOM click. With three covered 1 px windows while A composed Japanese, the harness measured 18–19 samples per window over roughly 11 s with unique clocks and marker changes in all three repetitions. The result shows that occlusion by A is compatible with fresh frames given 1 px on the virtual display; it does not distinguish display overlap from WindowServer visibility or establish the conditions for a fully parked window.

## Real-Mac reproduction (synthetic windows only)

1. On macOS 14 or later, build and run using `make && open Parachute.app`. Open two windows of the same Chrome instance with disposable test pages: a text input for A and a changing clock plus a clickable marker for B. Keep B smaller than 1256 × 664 points.
2. Open **Parachute → Virtual Windows → Park a Window** and select B. If Parachute reports an error, record its text and stop; do not continue a stock-client trial with B still on the physical display. If parking works, open B’s **Show Preview** and watch the clock for at least 10 seconds. Hide and reopen the preview, check that the clock advances, then use **Restore Window** and verify the original position and Space.
3. In a separate stock-client control without Parachute, start Japanese composition in A and ask unmodified Skydive or Codex Computer Use to click only B’s marker. If Parachute successfully parks B, repeat with B parked and the Parachute preview closed. Record whether the client discovered B, whether B’s marker changed, whether A lost focus or committed marked text before your own Return, and whether B appeared on the physical screen. Repeat each eligible condition three times. Finding or clicking a preview is not evidence of operating B.
