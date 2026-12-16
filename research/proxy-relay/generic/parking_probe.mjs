import assert from "node:assert/strict";
import {execFileSync, spawn} from "node:child_process";
import {closeSync, existsSync, openSync, readFileSync} from "node:fs";
import {dirname, join} from "node:path";
import {setTimeout as delay} from "node:timers/promises";
import {runParkingStop, runPressCleanup, runStopTrials} from "./stop_probe.mjs";

const [portFile, fixture, pid, native, ...placement] = process.argv.slice(2);
const destination = placement.slice(0, 4).map(Number);
const [manual, relay, display, mode, workloadMode, chain] = placement.slice(4);
let human = workloadMode === "both" ? "typing" : workloadMode;
const out = dirname(dirname(portFile));
const [port, path] = readFileSync(portFile, "utf8").trim().split(/\r?\n/);
const ws = new WebSocket(`ws://127.0.0.1:${port}${manual === "1" ? "/devtools/browser" : path}`);
const pending = new Map();
let sequence = 0;
const log = (kind, fields = {}) => console.log(JSON.stringify({kind, t: Number(process.hrtime.bigint()), ...fields}));
const deadline = setTimeout(() => process.exit(2), chain==="1" ? 900_000 : workloadMode === "both" ? 600_000 : mode === "adaptive" ? 360_000 : 150_000);
const drags = new Map();
ws.addEventListener("message", ({data}) => {
  const message = JSON.parse(data);
  if (message.method === "Input.dragIntercepted") drags.set(message.sessionId,message.params.data);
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
async function until(check, message, attempts = 50) {
  for (let i = 0; i < attempts; i++) {
    const result = await check();
    if (result) return result;
    await delay(100);
  }
  throw Error(message);
}
let proxy;

async function adaptive(nativeWindow, session, phase, stopStage) {
  const fd = openSync(join(out, phase + "-proxy.jsonl"), "w");
  const video = spawn(relay, ["generic", String(nativeWindow.wid), `--reuse-display=${display}`, "--video-freshness"],
    {stdio:["ignore",fd,fd]});
  closeSync(fd);
  let v = nativeWindow;
  const binding = async () => {
    const live = await identity();
    for (const key of ["wid","frame","windowId","tabId","targetId","session","frameId","loaderId","doc","url"])
      assert.deepEqual(live[key],nativeWindow[key],phase+": "+key+" changed");
    return live;
  };
  const layoutReady = b => b.visible==="visible" && b.ready==="complete" &&
    b.width===b.canvas[0] && b.height===b.canvas[1];
  const sameLayout = (a,b) => a.width===b.width && a.height===b.height && a.dpr===b.dpr;
  const score = start => readRows("page.jsonl").filter(r => r.t>=start && r.documentId===v.doc);
  const post = async (type,x,y,buttons,button="left") => {
    log("dispatch", {phase,type,x,y,buttons,session,doc:v.doc});
    await send("Input.dispatchMouseEvent",{
      type,x,y,buttons,button,modifiers:0,...(type === "mouseMoved" ? {}:{clickCount:1}),
    },session);
    log("dispatch-ack", {phase,type});
  };
  const stroke = async (x,y) => {
    const start = Number(process.hrtime.bigint());
    await post("mouseMoved",x,y,0,"none");
    const matches = type => score(start).some(r => r.type===type && Math.abs(r.x-x)<2 && Math.abs(r.y-y)<2);
    await until(() => matches("pointermove"), phase + ": hover not observed before press");
    await post("mousePressed",x,y,1);
    let end = x;
    try {
      await until(() => matches("pointerdown"), phase + ": press acknowledged but not observed", 5);
      end = x+45;
      await post("mouseMoved",end,y,1);
      await delay(120);
    } finally {
      await post("mouseReleased",end,y,0);
    }
  };
  const pixels = (host, name) => {
    const path = join(out, phase + "-" + name + ".png");
    execFileSync("/usr/sbin/screencapture",["-x","-o","-l",String(host.wid),path]);
    const [image,point] = execFileSync(native,["stack-pixels",path],{encoding:"utf8"}).trim().split("\n").map(JSON.parse);
    return {path,image,point};
  };
  let workload;
  try {
    const host = await until(() => {
      const trace = readRows(phase+"-proxy.jsonl");
      const host = trace.find(r => r.kind === "lab-ready");
      if (host && trace.some(r => r.kind === "video-frame" && r.queued && r.origin===v.wid)) return host;
    }, phase + ": no frame from rebound native window");
    assert.equal(host?.display, Number(display));
    assert.deepEqual(host.content.slice(2),[v.frame.Width,v.frame.Height]);
    if (human !== "idle") {
      const focused = () => evaluate(aSession, 'document.hasFocus() && document.activeElement.matches("input")');
      if (!await focused()) {
        const a = windows().rows.find(w => w.kCGWindowOwnerPID===Number(pid) &&
          w.kCGWindowName==="Parachute Takeover A" && w.kCGWindowLayer===0);
        assert(a,"A window missing");
        const height = await evaluate(aSession,"innerHeight");
        const {X,Y,Height} = a.kCGWindowBounds;
        log("a-focus-setup",{phase});
        execFileSync(native,["focus",String(X+72),String(Y+Height-height+27)]);
        await until(focused,"A draft did not gain focus");
      }
    }
    v = await until(async () => {
      const first = await binding();
      if (!layoutReady(first)) return;
      await delay(350);
      const live = await binding();
      if (layoutReady(live) && sameLayout(first,live)) return live;
    },phase+": viewport did not settle");
    log("adaptive-live-binding",{phase,binding:v});
    assert.equal(pixels(host,"before").point.x,-1,"purple target was present before the first stroke");
    if (human !== "idle") {
      const fd = openSync(join(out,phase+"-human.jsonl"),"w");
      const since = Number(process.hrtime.bigint());
      workload = spawn(native, ["human-work",human,"0","0","0","0"], {stdio:["ignore",fd,fd]});
      closeSync(fd);
      await until(() => readRows("page.jsonl").some(r => r.t>=since && r.role==="A" && r.kind==="human"
        && r.composing===(human==="ime")), "no A input of requested kind", 25);
    }
    const start = Number(process.hrtime.bigint());
    await stroke(v.width*.25,v.height*.45);
    for (let attempt=0; attempt<24; attempt++) {
      const {path,point} = pixels(host,attempt);
      if (point.x >= 0) {
        const live = await binding();
        if (!layoutReady(live) || !sameLayout(live,v)) {
          log("mapping-changed",{phase,before:v,after:live});
          if (layoutReady(live)) v = live;
          await delay(100);
          continue;
        }
        const x = point.x*v.frame.Width, y = v.height-(1-point.y)*v.frame.Height;
        assert(x>0 && y>0 && x+45<v.width && y<v.height);
        await stroke(x,y);
        const released = Number(process.hrtime.bigint());
        await until(() => pixels(host,"after").image.colors[5]>0,phase+": no second-stroke ink in proxy",20);
        const events = score(start);
        const a = readRows("page.jsonl").filter(r => r.t>=start && r.role==="A");
        const interference = a.filter(r=>["blur","compositionend","pointer"].includes(r.kind));
        const result = {phase, human, wid:nativeWindow.wid, screenshot:path,
          hit:events.some(r => r.kind==="adaptive-arrival" && r.hit),
          ink:events.some(r => r.kind==="adaptive-ink"), pixelInk:true,
          aUpdates:a.filter(r=>r.t<=released && r.kind==="human" && r.composing===(human==="ime")).length,
          aInterference:interference.map(r=>({kind:r.kind, afterRelease:r.t>released}))};
        log("park-adaptive", result);
        if (human !== "idle") {
          assert(result.aUpdates>0,phase+": no concurrent A updates");
          assert(await evaluate(aSession, 'document.hasFocus() && document.activeElement.matches("input")'));
        }
        if (stopStage) {
          drags.delete(session);
          await runParkingStop({
            stage:stopStage,
            arm:stage => evaluate(session,`window.chainTarget(${JSON.stringify(stage)})`),
            send:(method,params) => send(method,params,session),
            post,
            score:since => score(since*1e6),
            log:(kind,row) => log(kind,{phase,...row}),
            dragData:() => drags.get(session),
            sample:async (name,after) => {
              const sample = pixels(host,name);
              const live = await binding();
              if (!layoutReady(live) || !sameLayout(live,v)) {
                if (layoutReady(live)) v = live;
                return;
              }
              if (after ? sample.image.colors[5]===0 : sample.image.colors[5]>0 || sample.point.x<0) return;
              return {path:sample.path,t:Number(process.hrtime.bigint())/1e6,
                point:{x:sample.point.x*v.frame.Width,y:v.height-(1-sample.point.y)*v.frame.Height}};
            }
          });
        }
        return result;
      }
      await delay(100);
    }
    log("park-adaptive", {phase,wid:nativeWindow.wid,hit:false,ink:false,reason:"target not visible"});
    return {hit:false,ink:false};
  } finally {
    workload?.kill();
    video.kill();
  }
}

let identity, aSession;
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
  let session = await attach(targetId);
  if (mode === "adaptive" && manual === "1") {
    log("dismiss-bar");
    await until(() => existsSync(join(out,"operator-dismissed")), "bar dismissal checkpoint missing", 1200);
  }
  const worker = await until(async () => {
    for (const item of (await targets()).filter(t => t.type === "service_worker" &&
        /^chrome-extension:\/\/[^/]+\/worker\.js$/.test(t.url))) {
      const candidate = await attach(item.targetId).catch(() => null);
      if (!candidate) continue;
      if (await evaluate(candidate, "chrome.runtime.getManifest().name").catch(() => null) === "Parking probe") {
        log("worker-bound", {targetId:item.targetId});
        return candidate;
      }
      await detach(candidate).catch(() => {});
    }
  }, "Parking probe worker did not wake; load the extension and reload A", 300);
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
  if (human !== "idle") {
    const aTarget = (await targets()).find(t => t.type==="page" && t.url===new URL("?role=A&marked",fixture).href);
    assert(aTarget,"A target missing");
    aSession = await attach(aTarget.targetId);
  }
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

  identity = async function () {
    const browser = await send("Browser.getWindowForTarget", {targetId});
    const native = cg(browser.bounds);
    const {id, windowId, url} = await tab();
    assert.equal(browser.windowId, windowId);
    if (mode !== "adaptive") return {...native, targetId, tabId:id, windowId, url, ...await viewport(session)};
    const {frameTree:{frame}} = await send("Page.getFrameTree", {}, session);
    const page = await evaluate(session, `({width:innerWidth,height:innerHeight,doc:performance.timeOrigin,
      dpr:devicePixelRatio,url:location.href,visible:document.visibilityState,ready:document.readyState,
      canvas:[document.querySelector("canvas")?.width,document.querySelector("canvas")?.height]})`);
    assert.equal(page.url,url);
    assert.equal(frame.url,url);
    return {...native,targetId,tabId:id,windowId,session,frameId:frame.id,loaderId:frame.loaderId,...page};
  };
  async function resetAdaptive(previous, tag) {
    const url = fixture+"&phase="+tag;
    const navigation = await send("Page.navigate", {url}, session);
    assert(!navigation.errorText,navigation.errorText);
    return until(async () => {
      const v = await identity().catch(() => null);
      if (v && v.doc!==previous.doc && v.url===url && v.loaderId===navigation.loaderId &&
          v.ready==="complete" && v.visible==="visible" && v.width===v.canvas[0] && v.height===v.canvas[1])
        return v;
    }, tag+": replacement document/viewport not ready");
  }
  let final;
  const stages = ["decision","delivered","pressed","dnd"];
  const trials = chain==="1" ? 3*stages.length : workloadMode==="both" ? 6 : 3;
  for (let rep = 1; rep <= trials; rep++) {
    const stopStage = chain==="1" ? stages[(rep-1)%stages.length] : undefined;
    if (rep===4 && workloadMode==="both") {
      log("select-ime");
      await until(() => existsSync(join(out,"ime-ready")), "IME checkpoint missing", 1200);
      human = "ime";
    }
    const before = await identity();
    const {X, Y, Width, Height} = before.frame;
    place(destination);
    await delay(500);
    const direct = await identity();
    log("direct", {rep, before, after: direct});
    assert.equal(direct.wid, before.wid);
    assert.equal(direct.frame.X, destination[0]);
    if (mode==="adaptive") {
      const rebound = await resetAdaptive(direct,"direct-"+rep);
      log("adaptive-binding", {phase:"direct-"+rep,binding:rebound});
      const result = await adaptive(rebound,session,"direct-"+rep,stopStage);
      assert(result.hit && result.ink, "adaptive loop after direct move");
    }
    place([X,Y,Width,Height]);
    await delay(500);
    const sourceIdentity = await identity();
    const source = await chrome(`chrome.windows.get(${sourceIdentity.windowId})`);
    const job = {id: rep, chromeWindow: sourceIdentity.windowId, source: [source.left,source.top,source.width,source.height],
      destination};
    const result = await chrome(`transplantTabs(${JSON.stringify(job)}, () => true, async () => {}, async () => null)`);
    log("transplant-result", {rep, result});
    assert.equal(result.chromeWindow !== undefined, true, JSON.stringify(result));
    await delay(500);
    const parked = await identity();
    log("transplant", {rep, before:sourceIdentity, after:parked});
    assert.notEqual(parked.wid, sourceIdentity.wid);
    assert.equal(parked.doc, sourceIdentity.doc);
    if (mode==="adaptive") {
      const rebound = await resetAdaptive(parked,"transplant-"+rep);
      log("adaptive-binding", {phase:"transplant-"+rep,binding:rebound});
      const result = await adaptive(rebound,session,"transplant-"+rep,stopStage);
      assert(result.hit && result.ink, "adaptive loop after transplant");
    }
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
    if (rep !== trials) {
      place([X,Y,Width,Height]);
      await delay(500);
    }
  }
  log("parking-complete", {trials});
  if (mode !== "adaptive") {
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
  const pageSend = (method, params) => send(method, params, session);
  const reset = async (name, rep) => {
    const previous = await viewport(session);
    await pageSend("Page.navigate", {url:fixture + "&stop=" + name + rep});
    for (let attempt = 0; attempt < 30; attempt++) {
      const current = await viewport(session).catch(() => null);
      if (current && current.doc !== previous.doc && current.height > 170 &&
          await evaluate(session, 'document.readyState === "complete" && !!document.querySelector("canvas")'))
        return;
      await delay(100);
    }
    throw Error("replacement fixture not ready");
  };
  if (mode === "press") await runPressCleanup({send:pageSend, evaluate:expr => evaluate(session, expr), reset, log});
  else await runStopTrials({
    send: pageSend,
    capture: async (mode, rep, phase) => {
      const file = join(out, `${mode}-${rep}-${phase}.png`);
      execFileSync("/usr/sbin/screencapture", ["-x", "-o", "-l", String(host.wid), file]);
      assert(readFileSync(file).length > 8);
      return {t:Number(process.hrtime.bigint())/1e6, window:host.wid};
    },
    reset: async (name, rep) => {
      await reset(name, rep);
      await delay(350);
    },
    score: (start, end) => readRows("page.jsonl").filter(r => r.role === "B" && start <= r.t/1e6 && r.t/1e6 <= end),
    log,
  });
  }
} finally {
  proxy?.kill();
  clearTimeout(deadline);
  ws.close();
}
