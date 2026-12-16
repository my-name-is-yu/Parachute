import assert from "node:assert/strict";
import {execFileSync, spawn} from "node:child_process";
import {closeSync, openSync, readFileSync} from "node:fs";
import {dirname, join} from "node:path";
import {setTimeout as delay} from "node:timers/promises";
import {runStopTrials} from "./stop_probe.mjs";

const [portFile, fixture, pid, native, ...placement] = process.argv.slice(2);
const destination = placement.slice(0, 4).map(Number);
const [manual, relay, display] = placement.slice(4);
const out = dirname(dirname(portFile));
const [port, path] = readFileSync(portFile, "utf8").trim().split(/\r?\n/);
const ws = new WebSocket(`ws://127.0.0.1:${port}${manual === "1" ? "/devtools/browser" : path}`);
const pending = new Map();
let sequence = 0;
const log = (kind, fields = {}) => console.log(JSON.stringify({kind, t: Number(process.hrtime.bigint()), ...fields}));
const deadline = setTimeout(() => process.exit(2), 150_000);
ws.addEventListener("message", ({data}) => {
  const message = JSON.parse(data);
  if (message.method === "Target.detachedFromTarget") log("ws-detached", message.params);
  const waiter = pending.get(message.id);
  if (!waiter) return;
  pending.delete(message.id);
  if (message.error) waiter.reject(new Error(message.error.message));
  else waiter.resolve(message.result);
});
const send = (method, params = {}, sessionId) => new Promise((resolve, reject) => {
  const id = ++sequence;
  pending.set(id, {resolve, reject});
  ws.send(JSON.stringify({id, method, params, sessionId}));
});
async function evaluate(session, expression) {
  const {result, exceptionDetails} = await send("Runtime.evaluate", {
    expression, awaitPromise: true, returnByValue: true,
  }, session);
  if (exceptionDetails) throw new Error(result.description ?? exceptionDetails.text);
  return result.value;
}
const attach = async targetId => (await send("Target.attachToTarget", {targetId, flatten: true})).sessionId;
const detach = sessionId => send("Target.detachFromTarget", {sessionId});
const windows = () => JSON.parse(execFileSync(native, ["windows"], {encoding: "utf8"}));
function cg(bounds) {
  const {front, rows} = windows();
  const candidates = rows.filter(w => w.kCGWindowOwnerPID === Number(pid) &&
    w.kCGWindowName === "Parachute Takeover B" && w.kCGWindowLayer === 0 && w.kCGWindowIsOnscreen &&
    Math.abs(w.kCGWindowBounds.X - bounds.left) <= 2 && Math.abs(w.kCGWindowBounds.Y - bounds.top) <= 2 &&
    Math.abs(w.kCGWindowBounds.Width - bounds.width) <= 2 && Math.abs(w.kCGWindowBounds.Height - bounds.height) <= 2);
  assert.equal(candidates.length, 1, JSON.stringify(candidates));
  const w = candidates[0];
  return {front, wid: w.kCGWindowNumber, frame: w.kCGWindowBounds};
}
const place = frame => execFileSync(native, ["place", pid, "Parachute Takeover B", ...frame.map(String)]);
const targets = async () => (await send("Target.getTargets")).targetInfos;
const readRows = file => readFileSync(join(out, file), "utf8").split("\n").slice(0, -1)
  .filter(line => line.startsWith("{")).map(line => JSON.parse(line));
let proxy;

try {
  log("awaiting-connection");
  await new Promise((resolve, reject) => {
    ws.addEventListener("open", resolve, {once: true});
    ws.addEventListener("error", reject, {once: true});
  });
  log("connected");
  const all = await targets();
  const targetId = all.find(t => t.type === "page" && t.url === fixture)?.targetId;
  assert(targetId, "B target missing");
  let worker;
  for (const item of all.filter(t => t.type === "service_worker" && t.url.startsWith("chrome-extension://"))) {
    const candidate = await attach(item.targetId);
    if (await evaluate(candidate, "chrome.runtime.getManifest().name") === "Parking probe") {
      worker = candidate;
      break;
    }
    await detach(candidate);
  }
  assert(worker, "probe extension worker missing");
  const chrome = expression => evaluate(worker, expression);
  const tab = async () => {
    const tabs = await chrome("chrome.tabs.query({})");
    const matching = tabs.filter(t => t.url?.startsWith(fixture));
    assert.equal(matching.length, 1, JSON.stringify(tabs.map(t => ({id:t.id,url:t.url}))));
    return matching[0];
  };
  const tabId = (await tab()).id;
  const dbg = `{tabId:${tabId}}`;
  const extAttach = () => chrome(`chrome.debugger.attach(${dbg}, "1.3")`);
  const extDetach = () => chrome(`chrome.debugger.detach(${dbg})`);
  const extRead = async () => (await chrome(`chrome.debugger.sendCommand(${dbg}, "Runtime.evaluate",
    {expression:"innerHeight",returnByValue:true})`)).result.value;
  const viewport = session => evaluate(session, "({width:innerWidth,height:innerHeight,doc:performance.timeOrigin})");
  let session = await attach(targetId);
  log("initial-viewport", {ws:await viewport(session)});
  for (const first of ["websocket", "extension"]) {
    for (let rep = 1; rep <= 3; rep++) {
      if (first === "extension") {
        await detach(session);
        await extAttach();
        session = await attach(targetId);
      } else await extAttach();
      log("both-attached", {first, rep, ws: await viewport(session), extensionHeight: await extRead()});
      if (first === "extension") {
        await detach(session);
        log("after-websocket-detach", {rep, extensionHeight: await extRead()});
        session = await attach(targetId);
      }
      await extDetach();
      await delay(250);
      log("after-extension-detach", {first, rep, ws: await viewport(session), events: await chrome("detaches.splice(0)")});
    }
  }

  async function identity() {
    const browser = await send("Browser.getWindowForTarget", {targetId});
    const native = cg(browser.bounds);
    const {id, windowId, url} = await tab();
    assert.equal(browser.windowId, windowId);
    return {...native, targetId, tabId:id, windowId, url, ...await viewport(session)};
  }
  let final;
  for (let rep = 1; rep <= 3; rep++) {
    const before = await identity();
    const {X, Y, Width, Height} = before.frame;
    place(destination);
    await delay(500);
    const direct = await identity();
    log("direct", {rep, before, after: direct});
    assert.equal(direct.wid, before.wid);
    assert.equal(direct.frame.X, destination[0]);
    place([X,Y,Width,Height]);
    await delay(500);
    const source = await chrome(`chrome.windows.get(${before.windowId})`);
    const job = {id: rep, chromeWindow: before.windowId, source: [source.left,source.top,source.width,source.height],
      destination};
    const result = await chrome(`transplantTabs(${JSON.stringify(job)}, () => true, async () => {}, async () => null)`);
    log("transplant-result", {rep, result});
    assert.equal(result.chromeWindow !== undefined, true, JSON.stringify(result));
    await delay(500);
    const parked = await identity();
    log("transplant", {rep, before, after: parked});
    assert.notEqual(parked.wid, before.wid);
    assert.equal(parked.doc, before.doc);
    const url = fixture + "&rep=" + rep;
    await send("Page.navigate", {url}, session);
    for (let attempt = 0; attempt < 30; attempt++) {
      const live = await viewport(session).catch(() => null);
      if (live?.doc !== undefined && live.doc !== parked.doc) break;
      await delay(100);
    }
    await delay(300);
    const navigated = await identity();
    log("navigate", {rep, before: parked, after: navigated});
    assert.equal(navigated.wid, parked.wid);
    assert.notEqual(navigated.doc, parked.doc);
    final = navigated;
    const newURL = fixture + "&new=" + rep;
    const created = await send("Target.createTarget", {url:newURL, newWindow:true, background:true,
      left:destination[0]+25, top:destination[1]+25, width:destination[2], height:destination[3]});
    await delay(350);
    const replacement = await send("Browser.getWindowForTarget", {targetId:created.targetId});
    log("new-window", {rep, old:final, newTargetId:created.targetId, ...replacement});
    assert.notEqual(replacement.windowId, final.windowId);
    await send("Target.closeTarget", {targetId:created.targetId});
    if (rep !== 3) {
      place([X,Y,Width,Height]);
      await delay(500);
    }
  }
  log("parking-complete", {trials:3});
  await send("Page.enable", {}, session);
  const fd = openSync(join(out, "proxy.jsonl"), "w");
  proxy = spawn(relay, ["generic", String(final.wid), `--reuse-display=${display}`, "--video-freshness"],
    {stdio:["ignore",fd,fd]});
  closeSync(fd);
  let host;
  for (let i = 0; i < 45; i++) {
    const evidence = readRows("proxy.jsonl");
    host = evidence.find(r => r.kind === "lab-ready");
    if (host && evidence.some(r => r.kind === "video-frame" && r.queued)) break;
    await delay(100);
  }
  assert.equal(host?.display, Number(display), "native proxy missing or on the wrong display");
  await runStopTrials({
    send: (method, params) => send(method, params, session),
    capture: async (mode, rep, phase) => {
      const file = join(out, `${mode}-${rep}-${phase}.png`);
      execFileSync("/usr/sbin/screencapture", ["-x", "-o", "-l", String(host.wid), file]);
      assert(readFileSync(file).length > 8);
      return {t:Number(process.hrtime.bigint())/1e6, window:host.wid};
    },
    reset: async (mode, rep) => {
      const previous = await viewport(session);
      await send("Page.navigate", {url:fixture + "&stop=" + mode + rep}, session);
      for (let attempt = 0; attempt < 30; attempt++) {
        const current = await viewport(session).catch(() => null);
        if (current && current.doc !== previous.doc && current.height > 170) break;
        await delay(100);
      }
      await delay(350);
    },
    score: (start, end) => readRows("page.jsonl").filter(r => r.role === "B" && start <= r.t/1e6 && r.t/1e6 <= end),
    log,
  });
} finally {
  proxy?.kill();
  clearTimeout(deadline);
  ws.close();
}
