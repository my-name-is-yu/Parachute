const { app, BrowserWindow } = require("electron");
const [url, data, variant] = process.argv.slice(2);
if (!/^http:\/\/127\.0\.0\.1:\d+\/trial$/.test(url) || !data) process.exit(2);
app.setPath("userData", data);
if (variant === "process-per-site") app.commandLine.appendSwitch("process-per-site");
app.whenReady().then(async () => {
  console.log(JSON.stringify({kind: "version", chrome: process.versions.chrome, electron: process.versions.electron}));
  const windows = [];
  for (const role of variant === "background" ? ["B"] : ["B", "A"]) {
    const window = new BrowserWindow({ x: role === "A" ? 80 : 760, y: 140,
      width: 640, height: 520, webPreferences: { sandbox: true } });
    windows.push(window);
    await window.loadURL(url + "?role=" + role);
  }
  console.log(JSON.stringify({kind: "renderers", pids: windows.map(w => w.webContents.getOSProcessId())}));
  app.setAccessibilitySupportEnabled(true);
});
