const { app, BrowserWindow } = require('electron');
const { createServer } = require('node:http');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { once } = require('node:events');
const { setTimeout: delay } = require('node:timers/promises');

async function main() {
    await app.whenReady();
    const fixture = readFileSync(join(__dirname, 'fixture.html'));
    const server = createServer((request, response) => {
        if (request.method === 'GET' && request.url === '/') {
            response.setHeader('Content-Type', 'text/html; charset=utf-8');
            response.end(fixture);
        } else {
            request.resume();
            response.writeHead(request.method === 'POST' && request.url === '/observe' ? 204 : 404).end();
        }
    });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    let window;
    try {
        window = new BrowserWindow({ width: 920, height: 520, show: false,
            webPreferences: { offscreen: true, partition: 'electron-control' } });
        const page = window.webContents;
        await page.loadURL(`http://127.0.0.1:${server.address().port}/`);
        page.debugger.attach('1.3');
        const evaluate = code => page.executeJavaScript(code);
        const send = (method, params) => page.debugger.sendCommand(method, params);
        const { start, end, wheel, drop } = await evaluate(`(() => {
            const line = document.getElementById('text').firstChild;
            const edge = (offset, right) => {
                const range = new Range();
                range.setStart(line, offset);
                range.setEnd(line, offset + 1);
                const r = range.getBoundingClientRect();
                return { x: right ? r.right - 2 : r.left + 2, y: (r.top + r.bottom) / 2 };
            };
            const center = id => {
                const r = document.getElementById(id).getBoundingClientRect();
                return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
            };
            window.controlEvents = {};
            for (const kind of ['drop', 'mousemove']) {
                document.addEventListener(kind, event => {
                    controlEvents[kind] = { id: event.target.id, trusted: event.isTrusted,
                        buttons: event.buttons, text: event.dataTransfer?.getData('text/plain') };
                });
            }
            return { start:edge(4, false), end:edge(14, true), wheel:center('wheel'), drop:center('drop') };
        })()`);
        const mouse = (type, point, button = 'none', buttons = 0) => send('Input.dispatchMouseEvent', {
            type, ...point, button, buttons, clickCount: type === 'mouseMoved' ? 0 : 1,
        });
        await mouse('mouseMoved', start);
        const hover = await evaluate("({ ...controlEvents.mousemove, css: document.getElementById('text').matches(':hover') })");
        await mouse('mousePressed', start, 'left', 1);
        for (let i = 1; i <= 8; ++i) {
            await mouse('mouseMoved', { x: start.x + (end.x - start.x) * i / 8, y: start.y }, 'left', 1);
        }
        await mouse('mouseReleased', end, 'left');
        const selection = await evaluate('({ text: String(getSelection()), anchor: getSelection().anchorOffset, focus: getSelection().focusOffset })');
        await send('Input.dispatchMouseEvent', { type: 'mouseWheel', ...wheel, deltaX: 0, deltaY: 48 });
        const data = { items: [{ mimeType: 'text/plain', data: 'Parachute synthetic drag' }], dragOperationsMask: 1 };
        for (const type of ['dragEnter', 'dragOver', 'drop']) {
            await send('Input.dispatchDragEvent', { type, ...drop, data });
        }
        let result;
        for (let i = 0; i < 20; ++i) {
            result = await evaluate("({ drop: controlEvents.drop || null, scrollTop: document.getElementById('wheel').scrollTop })");
            if (result.scrollTop && result.drop) break;
            await delay(25);
        }
        console.log(JSON.stringify({ selection, hover, ...result }));
        if (selection.text !== '青い空に白い雲が流れる' || selection.anchor !== 4 || selection.focus !== 15 ||
            hover.id !== 'text' || !hover.css || !hover.trusted || hover.buttons !== 0 || result.scrollTop !== 48 ||
            !result.drop?.trusted || result.drop.text !== 'Parachute synthetic drag' || result.drop.id !== 'drop') {
            throw new Error('Electron fixture readback did not match');
        }
    } finally {
        window?.destroy();
        server.close();
    }
}

main().then(() => app.exit(0), error => {
    console.error(error);
    app.exit(1);
});
