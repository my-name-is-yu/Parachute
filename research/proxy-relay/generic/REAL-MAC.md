# Live relay: real-Mac handoff

Run on a disposable Chrome profile/window with synthetic content. Do not choose a window containing private or live-account data. Keep the [stock-client baseline](../baseline/README.md) available and run it separately if the live relay fails.

```sh
cd research/proxy-relay/generic
make windows
make run WID=12345
```

Choose the numeric ID for the exact Chrome B title printed by `make windows` (not A, and not a tab title in another window). In System Settings → Privacy & Security, add and enable `../.work/Parachute Live Relay.app` in Accessibility and Screen & System Audio Recording, then relaunch. The regular helper is **Parachute Live Relay**; it publishes **Parachute Video Proxy**. Check `../.work/generic-real-mac.log` for the missing grant under `permissions-required`, or for `lab-ready` (nonzero display ID, policy 0) and `video-start`. A missing display is a stop, not an automatic move to the physical display. The helper does not move B; visible, covered and virtual-display targets are separate tests. Keep B unminimized and restart the helper after resizing B.

1. On the physical display focus A and prepare marked Japanese `か`. Note the active app, key window, cursor and A/B/proxy order and bounds.
2. Ask stock Skydive to list or directly target **Parachute Live Relay**, read the **Parachute Video Proxy** pixels, and coordinate-click a harmless button, then another control selected from the updated picture. Do not provide AX element numbers, the real window ID or coordinates. Repeat with Codex using coordinate clicks.
3. Record picker vs direct targeting, app activation vs panel key, Chrome state and updated pixels, whether A was ever blurred, and whether `か` remained marked until deliberate Return. Record cursor and window geometry independently. Record `generic-hit`, `generic-hit-fallback`, `generic-relay` and `generic-unsupported`; an AX success status alone is not evidence that the page changed.
4. Quit the helper before switching conditions or ending the trial. When the helper owns the virtual display, quitting releases it. Do not place human windows there.

Use `make run WID=12345 FLAGS='--read-only'` to isolate discovery and capture; `--native-input` removes the inactive PID bridge without changing AX targeting; `--physical` isolates display placement; `--hit-only` disables the bounded geometry fallback; `--extra` enables experimental wheel/slider/text handling (off by default). The baseline isolates the renderer and coordinate relay as a pair, using its original single-button AX readback instead of ScreenCaptureKit. Unsupported hits do not forward raw events to Chrome.

For a control page, run `python3 ../run.py ../.work/local-mixed manual --mixed` in a separate terminal and open the printed B URL. The three colored controls change position after each successful activation. The automated VM coverage harness is only for an isolated GUI session: it switches input sources, moves the cursor and posts diagnostic keys to its disposable Chrome instance.
