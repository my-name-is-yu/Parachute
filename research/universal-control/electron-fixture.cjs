const { app, BrowserWindow } = require("electron");

const url = new URL(process.argv[2]);
if (url.protocol !== "http:" || url.hostname !== "127.0.0.1") {
  throw new Error("expected a loopback fixture URL");
}

app.whenReady().then(() => {
  if (process.argv.includes("--fixture-accessibility")) {
    app.setAccessibilitySupportEnabled(true);
  }
  const window = new BrowserWindow({
    width: 720,
    height: 500,
    webPreferences: { sandbox: true, contextIsolation: true, nodeIntegration: false },
  });
  window.loadURL(url.href);
});

app.on("window-all-closed", () => app.quit());
