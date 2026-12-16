# AI Workspace PoC

For current findings, the product implementation and reproducible evidence, start with [the research handoff](HANDOFF.md).

macOS 14+ / Xcode Command Line Tools / Python 3. Run from this directory. Grant **Accessibility** and **Screen Recording** to the launching terminal or the app macOS names in System Settings; relaunch it if prompted. Do not disable SIP or TCC.

This creates an extended display in the **same GUI session**, not a separate keyboard, mouse or WindowServer seat. App launch and window-creation commands may activate the AI app. Use a disposable profile, synthetic documents and a test account; some apps share data or refuse to open a second instance. The tool does not migrate an existing instance, route to every system dialog, or sandbox the launched app.

```sh
mkdir -p .work/chrome-poc
bash poc.sh start --socket .work/chrome-poc/ai.sock --accept-shared-session com.google.Chrome \
  --app-arg=--user-data-dir="$PWD/.work/chrome-poc/profile" --app-arg=--no-first-run
```

The first command builds and runs the session. Pass an absolute `.app` path instead of the bundle ID if desired. The second instance is asked to launch without activation, then its initial titled windows are positioned via AX. For apps whose startup includes intermediate windows, use `--initial-title-prefix` to select the initial AX window. Use a short socket pathname (Unix-domain socket limit). Keep that terminal running and issue commands from another:

```sh
S=.work/chrome-poc/ai.sock
bash poc.sh list --socket "$S"
bash poc.sh screenshot --socket "$S" .work/display.png
bash poc.sh click --socket "$S" --wid 123 130 180
bash poc.sh drag --socket "$S" --wid 123 130 180 270 210
bash poc.sh scroll --socket "$S" --wid 123 130 180 -- -120
bash poc.sh type --socket "$S" --wid 123 '日本語'
bash poc.sh key --socket "$S" --wid 123 cmd+s
bash poc.sh stop --socket "$S"
```

Replace ID and coordinates using `list` and the screenshot. Coordinates are virtual-display-local pixels with top-left origin; `list` includes the virtual display's global origin and CG window boxes. Key names include letters, digits, arrows, return, escape, space, tab and delete; modifiers are `cmd`, `shift`, `alt`, and `ctrl`. `type` delivers committed Unicode, not IME composition. The API reports submission status, not the target's application state.

For a uniquely matched `Open and Save Panel Service` window, untargeted input resolves to the service when its CG title and bounds match a client panel. Inspect `panels` or target the service window ID explicitly. A dialog that doesn't match is not automatically routed; if windows are ambiguous, specify a WID. Newly opened windows that do not land on the virtual display are listed under `offDisplay`; the CLI refuses to route to them or to a foreground AI app. Ctrl-C or `stop` terminates the launched instance and releases the display; it does not roll back saves or other application effects.

### Synthetic demo

```sh
bash poc-demo.sh .work/demo --isolated-synthetic-vm
```

Runs three trials, each with its own Chrome profile and saved files. The demo checks Canvas ink, a wheel event, model-backed Japanese input, saved HTML, and a concurrent human fixture receiving all 48 characters. The generated profile and files are synthetic; do not use a personal Chrome profile.

### Yu: try stock Skydive / Computer Use on a real Mac

1. Start the PoC on a test account. Open a disposable A window on the main display and keep it focused. For the same synthetic page as the CLI demo, run this in a separate terminal, then pass the printed URL to `poc.sh start` as an additional `--app-arg=URL`:

   ```sh
   mkdir -p .work/stock-fixture
   python3 - <<'PY'
   from pathlib import Path
   from threading import Event
   from apps import page
   with page(Path(".work/stock-fixture")) as url:
       print(url + "/B", flush=True)
       Event().wait()
   PY
   ```

   The fixture writes only synthetic-event metadata to `.work/stock-fixture/B.jsonl`; stop the web server with Ctrl-C when done. Use an isolated B profile.
2. Tell stock Skydive: “Use only the separate Chrome window on the Parachute Experiment display. Draw a diagonal stroke in the Canvas, type 日本語 into the form, save a copy under a disposable name, then try opening a new window. Do not interact with the main display.” Do **not** ask it to invoke `poc.sh` for this condition; that's a separate custom-engine trial.
3. While it acts, type continuously in A, then repeat while A is composing Japanese. Watch for system cursor motion, blur/focus or marked-text loss, window moves, and even a brief B activation. Independently verify Canvas ink, form/model state, the saved file, and new-window placement. Record visibility/selectability of the extended display separately from whether input succeeds. Repeat each operation three times; keep a custom CLI control and classify any restoration after B fronts as brief steal.
4. Stop the PoC and check Settings → Displays. Do not expose a personal desktop or data in screenshots. Stock Skydive behavior is unverified.
