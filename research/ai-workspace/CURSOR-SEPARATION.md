# Cursor separation: VM relay control

The [real-Mac Skydive evidence](https://github.com/my-name-is-yu/Parachute/blob/8fae161/research/stock-client/ACTIVATION.md) measures proximity at down, not the visible pointer or how it got there. Skydive's physical trials pre-activated the proxy app; its virtual trials did not. Skydive is not installed on this VM. The following compares relay delivery with both displays attached; it does **not** reproduce stock-client activation.

## Separate measurements

| Variable | Observed in the VM |
|---|---|
| Global pointer position | Sender pre/post and receiver samples stayed at Quartz `(270,325)` during the routed drag. No cursor overlay or continuous motion was sampled. |
| Physical mouse stream | No hardware input was interleaved; a stable pointer at rest does not prove no jump, dropped input, or stolen drag during human use. |
| Event delivery target | Mode 7 (window-only SLPS focus pair plus stamped SkyLight events) reached the non-key B panel with down, two drags and up in all four conditions. The sender still saw A front; B reported inactive and non-key at receipt. Mode 1 (CGEvent post-to-PID with window fields) and mode 2 (SkyLight window fields/location without focus records or private stamps) posted without error and reached no fixture mouse handlers in the four conditions each. This comparison does not separate focus records from stamping. |
| App-perceived pointer | B's `event.locationInWindow` followed the local stroke from `(145,192)` to `(255,182)`; within the same callbacks `NSEvent.mouseLocation` still read A's pointer at AppKit `(270,875)` (inverted y axis). The preliminary routed move produced no recorded standalone move, tracking-area enter, or exit. Chrome CSS `:hover` and cursor artwork were not measured. |
| B's button state | B's `NSEvent.pressedMouseButtons` left bit stayed false even in down/drag handlers. In cooperative tracking mode, a nested `.eventTracking` loop started on down and consumed both drags and the up on **both** screens without that bit. Ordinary dispatch likewise received both drags and up. |

The positive tracking control disproves a blanket claim that the state bit is necessary for AppKit to receive or track a drag. It does not fix Chromium. For the HTML Canvas path, [Chromium 159's Cocoa renderer host](https://github.com/chromium/chromium/blob/159.0.8154.107/content/app_shim_remote_cocoa/render_widget_host_view_cocoa.mm#L1138) handles mouse events individually: down sets `_hasOpenMouseDown`, up clears it, and the handler builds and routes each event. This is not a nested tracking loop. [The event builder](https://github.com/chromium/chromium/blob/159.0.8154.107/components/input/web_input_event_builders_mac.mm#L105) gets the move's held modifier from `NSEvent.pressedMouseButtons`, separately from the drag type. The [earlier Canvas delivery evidence](PROXY-INPUT.md#follow-up-hid-fields-versus-window-targeted-drag) shows that Chrome received the moves but reported `buttons=0`. AppKit tracking in the fixture and Chromium Canvas held-button semantics are therefore separate results. This source check does not cover Chrome's native menu or other control-specific tracking loops.

For hover the same renderer host's `shouldIgnoreMouseEvent:` can reject an ordinary mouse move by default when its window is neither main nor key. That is a source-level constraint, not proof that the tested preliminary move reached that gate. Mode 7 uses SLPS only to send focus records, not a serialized mouse stroke. No verified per-connection button-state setter or direct SLPS mouse-record encoding was found; direct record delivery remains untested. An isolated route could still work for consumers that use event type, local location and their own tracking state rather than the pressed-button query.

## Warp and association control

[Apple documents](https://developer.apple.com/documentation/coregraphics/cgassociatemouseandmousecursorposition(_:)) cursor association for the foreground app: disconnecting leaves delta input with a constant absolute location. [Warp](https://developer.apple.com/documentation/coregraphics/cgwarpmousecursorposition(_:)) changes the global position without posting a mouse event. With the disposable foreground control app, disconnect, 24 pt warp, restore, and reconnect all returned 0. Both Quartz and AppKit's global queries reflected the warp, and Quartz returned to the original position after restore. There was no physical move or event-tap check during disassociation. This tests the position/query distinction, not an independent AI pointer; neither API is a suitable relay fallback if the human pointer must stay fixed.

## Reproduce

Use a disposable VM with normal event-posting/screen access, no active hardware drag, one physical display, and no other virtual displays. From `research/ai-workspace`, build the existing `Drive.m`, `Windows.m` and `../concurrent-window-control/VirtualDisplay.mm` helpers using the compile commands in [run.sh](run.sh). Build the receiver with `swiftc evidence/CursorPanel.swift -o .work/cursor-panel`, then run:

```sh
mkdir -p .work/cursor-evidence
python3 evidence/cursor-panel.py .work/cursor-panel .work/drive .work/display .work/windows .work/cursor-evidence
.work/cursor-panel control warp
```

The batch reuses one display, checks panel geometry and waits for its CG window ID to resolve before sending. It uses an identical panel implementation on each display but not a single panel instance moved between screens. No Skydive is involved. [Saved results](evidence/cursor-panel.jsonl) document the four conditions. A physical-mouse overlap trial should use the same live B route while a real human moves or holds a drag in a dedicated A fixture; only log that fixture's coordinates and button transitions. In parallel, test Skydive with a fixed same-PID panel and two attached screens; choose a cursor-independent ingress if available, since avoiding a warp on relay egress cannot hide ingress motion already caused by the client.
