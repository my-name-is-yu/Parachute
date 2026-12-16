# Stock reference — 8fae161

`research/stock-client/` below contains the runtime files from commit `8fae161`. The accompanying `Display.mm` is pinned to the same commit so that the original `screen` script can extract its display constructor unchanged. For original results and evidence see [ACTIVATION.md](https://github.com/my-name-is-yu/Parachute/blob/8fae161/research/stock-client/ACTIVATION.md).

From `baseline/research/stock-client`, use separate terminals:

1. `./screen` (wait for `Pine Lab ready`).
2. `./chrome` (a disposable Chrome profile).
3. `./relay` (wait for `read 0`).
4. `./run Panel trace virtual relay` (Skydive), or `./run Codex panel trace virtual relay`.

Ask for coordinate clicks on Orchid 0, then Orchid 1. To close, run `./stop Panel Codex`, `./close-chrome`, then `touch .work/release`. Close the panel before removing the display.
