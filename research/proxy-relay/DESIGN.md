# Parachute proxy: design comparison

**Goal:** A stock computer-use client operates Chrome B without affecting human Chrome A. Success means independent B state change and stable proxy pixels, not an API acknowledgment.

| Proxy representation | UX, interference and setup | Custom code and evidence |
|---|---|---|
| **Video only** | Actual pixels and coordinate input; no semantic targeting. Client activation and cursor behavior still matter. Needs capturable proxy pixels. | Lowest: one surface and transform. Stock Skydive/Codex clicked the pinned synthetic control on a real Mac; live multi-step VM trials worked, but ScreenCaptureKit stalled under full occlusion. |
| **Video + partial AX text** | Supported clients can write an editable field without activation. Adds AX permissions and field compatibility requirements. | Medium: field binding, value/range forwarding and validation. External writes worked in the VM; stock-client typing is unverified. |
| **Generated actionable elements** | Semantic targeting for AX-first clients; a stale tree can disagree with pixels. Does not prevent activation. | Highest projected cost: per-role actions, geometry, identity and invalidation. VM single-button control worked; no verified general-purpose tree. |

| Executor | UX and interference | Setup, custom code and evidence |
|---|---|---|
| **AX** | Background actions on advertised controls; uneven editing, scroll and dialog coverage. Does not fix covered video; AXPress new tab interfered with A. | AX permission and a usable tree; substantial role/action code. Enhanced AX exposed WebArea and clicked B in 3/3 VM trials. |
| **CDP extension** | Browser input, fresh covered pixels and inactive tabs in B. Global warning even for single-tab attach; dismissal detached it. | Install/pair an extension and loopback bridge (~540 lines, excluding probes). Covered catalog/travel/controls each 3/3 in the VM. |
| **CDP browser WebSocket** | Browser input and viewport capture. Setup prompt/bar interfere, but closing the bar keeps the socket. Separate AI-window tabs preserved A in the VM. | Toggle, explicit approval per connection, manual bar dismissal (~510 executor lines). Normal Chrome VM: controls 3/3 and practical 7/7 with marked IME; one unknown submit, one independently verified submission. |
| **PID events** | Can reach non-key **proxy** without cursor movement. Direct delivery to shared Chrome PID does not guarantee B routing; activation can end A's IME. | Small bridge, no debugger. VM PID-to-proxy regressions passed via AX; stock posting routes remain unverified. |

**Recommendation:** Regular nonactivating video proxy and shared intent receiver. Chrome uses one explicitly approved socket, flattened target sessions, screencast plus screenshot fallback, and virtual-display AI windows. Keep AX as the non-CDP fallback; add partial AX text only where it helps stock clients. Cursor warp is opt-in: it restores after motion, not activation. Never replay an unknown non-idempotent action without evidence of non-delivery.

**Real-Mac gates:** Signed helper discovery and stock input/typing without activating; approval/bar impact; actual covered video, display layout and AI-window placement; stock tap attribution, physical pointer tracking and visible displacement. Verify independent state and external pixels. See [evidence](RESULTS.md) and [operator handoff](generic/REAL-MAC.md).
