const { app, BrowserWindow } = require("electron");
const [url, data, variant, popupX] = process.argv.slice(2);
if (!/^http:\/\/127\.0\.0\.1:\d+\/trial$/.test(url) || !data) process.exit(2);
app.setPath("userData", data);
if (variant === "process-per-site") app.commandLine.appendSwitch("process-per-site");
app.whenReady().then(async () => {
  console.log(JSON.stringify({kind: "version", chrome: process.versions.chrome, electron: process.versions.electron}));
  const windows = [];
  for (const role of variant === "background" ? ["B"] : ["B", "A"]) {
    const window = new BrowserWindow({ x: role === "A" ? 80 : 760, y: 140,
      width: 640, height: 520, show: variant !== "relay", webPreferences: { sandbox: true } });
    windows.push(window);
    if (role === "B" && variant === "popup-pixel") {
      const x = Number(popupX);
      if (!Number.isInteger(x)) process.exit(2);
      window.webContents.setWindowOpenHandler(({ url: target }) => ({
        action: target === url + "?role=C" ? "allow" : "deny",
        overrideBrowserWindowOptions: { x, y: 100, width: 630, height: 535 }
      }));
      window.webContents.on("did-create-window", popup => {
        console.log(JSON.stringify({ kind: "popup", bounds: popup.getBounds(),
          focused: popup.isFocused(), humanFocused: windows[1].isFocused() }));
      });
    }
    await window.loadURL(url + "?role=" + role);
    if (variant === "relay") {
      if (role === "B") window.showInactive();
      else window.show();
    }
  }
  console.log(JSON.stringify({kind: "renderers", pids: windows.map(w => w.webContents.getOSProcessId())}));
  app.setAccessibilitySupportEnabled(true);
});
