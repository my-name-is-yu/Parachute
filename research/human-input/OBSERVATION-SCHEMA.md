# Whole-trial input observations (v1)

Team ② should score the full trial, not just the last caret or screenshot. Store one record per trial, with ordered observations, a matching solo control, and explicit receipt and effect coverage. [`phase31.py`](phase31.py) emits complete JSONL **synthetic examples**, including the two counterexamples below. Its model scorer deliberately accepts only its own complete traces; do not treat it as a macOS log decoder.

| Trial field | Meaning for a measured trial |
|---|---|
| `schemaVersion`, `id`, `evidence` | Stable per-trial ID; use `vm-observed`, `historical-partial`, or `synthetic-model`. Never aggregate these as equivalent. |
| `target` | Actor/window aliases, plus separate gate results for disposable PID, dedicated profile or document, window, virtual display and connection if applicable. Record verification and scope, not connection addresses, tokens or local profile paths. Missing gates block input, not just scoring. |
| `condition` | A gesture and matched solo ID; B first and second routes; B's next-point region: inside active selection, outside selection but inside A's window, or outside A's window; A motion present during B or release-only. Record actual order, not just scheduled arm. |
| `coverage` | Receipt layers and process/window/view aliases observed; whether each source, layer and stage had continuous observation. Record drop/overflow, omitted input and unreadable samples. A missing trace record is not evidence of non-delivery without coverage. |
| `events` | One row per A/B input and stand-alone checkpoint; stable `id`, `actor`, `kind`, `stage`, `point` with coordinate space, `postMs` or checkpoint time, `actorDown` logical states and `sharedButtons` observed states separately. Include move vs drag classification, click count and flags where exposed. Use `null` for unknown, not `false`. |
| `events[].receipts` | One row per reached layer, with `layer`, `target` (process/window/view aliases as available) and `timeMs`. Match to the input by identity and sequence; a PID tap does not establish an in-view or DOM receipt. An empty list has no meaning without coverage at the intended and alternative recipients. |
| `events[].effect` | Independently timed readback: selection endpoints or range, capture owner per actor if exposed, and any drag/scroll/IME change. Record range units, exact caret/selection marker, and query start/end when available. Do not infer capture from actor-down state or infer composition commit from visible text. |

Use a common monotonic time base or record the clock mapping and uncertainty. Tie each AX sample to the latest provable arrival prefix and its query interval. Report posting-to-receipt and receipt-to-observed-effect separately; a sampled effect is not a precise application timestamp.

## Required checkpoints and scoring

1. Record A's down and initial selection drag; record B's first locally delivered drag and finish it. Post B's **next** down while A is still logically down. B's position and delivery route are independent variables, and the log must show which actor and view actually received each edge.
2. Score the target of every A move during B's next press and of A's up separately. Include an explicit release-only arm in which the interleaved A move is omitted, **not** the A up. Record A/B logical buttons at both A up and B up.
3. Read the selection/capture immediately after attempted A up, again at idle without input, and again after a diagnostic move with A logically up. Distinguish stale selection with no change from continued selection or a later delayed update. A sample taken before the corresponding arrival cannot prove failed application. If the idle or movement read is missing, leave release continuation unverified.
4. Score the subsequent A click's own delivery and caret separately. Also record the settled state after that click. Compare custody, release, effect sequence and delays to the matched solo control before crediting equivalence.
5. For IME only after a reproducible solo gate: record input-source identity, marked-text transitions, explicit confirmation input, committed text, and next-character effect independently of pointer outcome.

## Counterexamples for the scorer

The first B drag is isolated in all synthetic overlap examples. The next B press either keeps routing local, or **injects** a capture fault that makes B the recipient of A's interleaved edges. This injection is an assumption, not a finding about Qt dispatch internals, Chrome, TextEdit or WindowServer. Region labels vary coordinates, not the injected fault policy.

| Example | While B holds its next press | After A's up and B's release | Subsequent A click |
|---|---|---|---|
| Wrong move recipient | A's move is received by B while B has capture; A's up also goes to B. | A's logical button is up but A's capture is still latched. A's diagnostic move extends selection. | Final caret matches solo. |
| Hidden release leak | No A move was sent while B held; A's up still goes to B. | The idle selection alone looks stable, but the first post-release move extends it. | Final caret matches solo. |

Run from this directory:

```sh
python3 -B phase31.py
python3 -B -m unittest -v test_phase31
python3 -B phase31.py --historical .work/phase25
```

The first command is the JSONL example generator. The last only reads existing local files and prints aggregate timing; it does not launch any app, open a connection, or emit endpoint identifiers.

## Live VM records

```sh
mkdir -p .work/phase31
python3 -B phase31_live.py --output .work/phase31/live.jsonl
python3 -B phase31.py --live .work/phase31/live.jsonl > .work/phase31/scored.jsonl
python3 -B phase31_live.py --app Chrome --ime --output .work/phase31/ime.jsonl
```

Use an isolated VM with existing Accessibility and event permissions. Do not authorize new permissions, enable new input sources, or run another interactive experiment concurrently. The harness only posts input after the per-trial identity/window checks. The Chrome run uses a per-trial local fixture callback, not CDP; the exported records omit the callback address and per-trial fixture identifier. TextEdit preflight rejects an existing instance and checks the launched application's AX document path. The harness never posts B through HID or warps the cursor.

The live route labels are `local` (direct view handlers) and `normal` (ordinary **in-process AppKit event queue** after a direct B first stroke). Both send to the disposable B window, not the WindowServer hit-test path. The B region label and `requestedARegionPoint` express the corresponding geometry against A's active range/window; the delivered B event's point is in the proxy's own coordinate space. They are not tests of a shared global B hit at those coordinates. `selectionTimeline` carries independent checkpoints. For Chrome, a browser timestamp and HTTP receipt are both kept; for TextEdit, AX query start and end bound each sample. PID receipt and a stable selection after post-release movement do not prove which private TextEdit handler ran.
