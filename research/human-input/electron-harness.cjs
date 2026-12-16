const {app, BrowserWindow} = require('electron');
const [profile, address] = process.argv.slice(2);
const url = new URL(address);
if (url.protocol !== 'http:' || url.hostname !== '127.0.0.1') throw new Error('Expected loopback fixture');
app.setPath('userData', profile);
app.whenReady().then(async () => {
    const window = new BrowserWindow({width: 920, height: 520, x: 210, y: 220});
    await window.loadURL(url.href);
    window.webContents.focus();
}).catch(error => {
    console.error(error);
    app.exit(1);
});
