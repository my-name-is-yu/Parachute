const { app, BrowserWindow } = require("electron");
const [url, data] = process.argv.slice(2);
if (!/^http:\/\/127\.0\.0\.1:\d+\/trial$/.test(url) || !data) process.exit(2);
app.setPath("userData", data);
app.whenReady().then(async () => {
  const windows = [];
  for (const role of ["B", "A"]) {
    const window = new BrowserWindow({ x: role === "A" ? 80 : 760, y: 140,
      width: 640, height: 520, webPreferences: { sandbox: true } });
    windows.push(window);
    await window.loadURL(url + "?role=" + role);
  }
  app.setAccessibilitySupportEnabled(true);
});
