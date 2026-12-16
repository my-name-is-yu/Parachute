import {existsSync, readFileSync} from "node:fs";
import {join} from "node:path";
import {setTimeout as delay} from "node:timers/promises";

const [profile, fixture, directory, ...cases] = process.argv.slice(2);
const [port] = readFileSync(join(profile, "DevToolsActivePort"), "utf8").split("\n");
if (!/^\d+$/.test(port) || !/^http:\/\/127\.0\.0\.1:\d+\/trial\?role=B$/.test(fixture)) throw Error("Invalid fixture");
const ws = new WebSocket(`ws://127.0.0.1:${port}/devtools/browser`);
const log = data => console.log(JSON.stringify(data));
const pending = new Map();
let sequence = 0;
ws.addEventListener("message", ({data}) => {
  const row = JSON.parse(data);
  pending.get(row.id)?.(row);
});
async function command(method, params = {}, sessionId) {
  const id = ++sequence;
  let timer;
  try {
    const result = await new Promise((resolve, reject) => {
      timer = setTimeout(() => reject(Error(`${method}: timeout`)), 3000);
      pending.set(id, resolve);
      ws.send(JSON.stringify({id, method, params, sessionId}));
    });
    if (result.error) throw Error(`${method}: ${result.error.message}`);
    return result.result;
  } finally {
    clearTimeout(timer);
    pending.delete(id);
  }
}
const evaluate = async (session, expression, userGesture = false) => {
  const {result, exceptionDetails} = await command("Runtime.evaluate", {expression, userGesture, returnByValue: true}, session);
  if (exceptionDetails) throw Error(exceptionDetails.text);
  return result.value;
};
const pages = async () => (await command("Target.getTargets")).targetInfos.filter(t => t.type === "page");
const windowFor = targetId => command("Browser.getWindowForTarget", {targetId});
const attach = async targetId => (await command("Target.attachToTarget", {targetId, flatten: true})).sessionId;
try {
  await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(Error("Manual approval timed out")), 120000);
    ws.addEventListener("open", () => { clearTimeout(timer); resolve(); }, {once: true});
    ws.addEventListener("error", () => { clearTimeout(timer); reject(Error("Connection failed")); }, {once: true});
  });
  const targets = await pages();
  const b = targets.find(t => t.url === fixture);
  const a = targets.find(t => t.url === fixture.replace("role=B", "role=A"));
  const [aWindow, bWindow, session, aSession] = await Promise.all([
    windowFor(a.targetId), windowFor(b.targetId), attach(b.targetId), attach(a.targetId)
  ]);
  log({kind: "attached", aWindow: aWindow.windowId, bWindow: bWindow.windowId});
  for (const name of cases) {
    await evaluate(aSession, "document.querySelector('#human').value = ''");
    log({kind: "waiting", name});
    const deadline = Date.now() + 120000;
    while (!existsSync(join(directory, name + "-go")) && Date.now() < deadline) await delay(50);
    if (Date.now() >= deadline) throw Error(`No operator marker for ${name}`);
    const url = fixture.replace("role=B", "role=C") + "#case=" + name;
    let targetId;
    const before = await evaluate(session, "({focused: document.hasFocus(), visible: document.visibilityState})");
    try {
      if (name === "window-open") {
        await evaluate(session, `void window.open(${JSON.stringify(url)}, "_blank", "noopener")`, true);
      } else if (name === "new-window") {
        ({targetId} = await command("Target.createTarget", {url, newWindow: true, background: true}));
      } else if (name === "ax-link") {
        await evaluate(session, `document.querySelector("#link").href = ${JSON.stringify(url)}`);
        log({kind: "ax-ready", name});
        const until = Date.now() + 10000;
        while (!existsSync(join(directory, name + "-done")) && Date.now() < until) await delay(30);
      } else {
        const emulated = name.endsWith("-emulated");
        const middle = name.startsWith("middle");
        await command("Emulation.setFocusEmulationEnabled", {enabled: emulated}, session);
        const point = await evaluate(session, `(() => {
          const link = document.querySelector("#link");
          link.href = ${JSON.stringify(url)};
          const r = link.getBoundingClientRect();
          return {x: r.x + r.width / 2, y: r.y + r.height / 2};
        })()`);
        for (const type of ["mousePressed", "mouseReleased"]) {
          await command("Input.dispatchMouseEvent", {type, ...point, button: middle ? "middle" : "left",
            buttons: type === "mouseReleased" ? 0 : middle ? 4 : 1, modifiers: middle ? 0 : 4, clickCount: 1}, session);
        }
        await command("Emulation.setFocusEmulationEnabled", {enabled: false}, session);
      }
      for (let i = 0; !targetId && i < 20; i++) {
        targetId = (await pages()).find(t => t.url === url)?.targetId;
        if (!targetId) await delay(100);
      }
      if (!targetId) { log({kind: "result", name, before, created: false}); continue; }
      const opened = await windowFor(targetId);
      const openedSession = await attach(targetId);
      const state = await evaluate(openedSession,
        "({focused: document.hasFocus(), visible: document.visibilityState, title: document.title})");
      log({kind: "result", name, before, created: true, windowId: opened.windowId,
        bounds: opened.bounds, inA: opened.windowId === aWindow.windowId, inB: opened.windowId === bWindow.windowId, state});
      if (name === "new-window" && existsSync(join(directory, "virtual.json"))) {
        const bounds = JSON.parse(readFileSync(join(directory, "virtual.json"), "utf8"));
        await command("Browser.setWindowBounds", {windowId: opened.windowId, bounds});
        const moved = await windowFor(targetId);
        const {data} = await command("Page.captureScreenshot", {format: "png"}, openedSession);
        log({kind: "virtual", name, bounds: moved.bounds, screenshotBytes: Buffer.from(data, "base64").length});
      }
      await delay(700);
      await command("Target.closeTarget", {targetId});
    } catch (error) {
      log({kind: "case-error", name, error: error.message});
    }
  }
} finally {
  ws.close();
}
