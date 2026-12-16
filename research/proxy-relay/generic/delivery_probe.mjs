import assert from "node:assert/strict";
import {spawn} from "node:child_process";
import {mkdirSync, readFileSync} from "node:fs";
import {createServer} from "node:http";
import {join, resolve} from "node:path";
import {setTimeout as delay} from "node:timers/promises";

const [directory, browser, mode] = process.argv.slice(2);
assert(directory && browser && ["drag","hover"].includes(mode));
const out = resolve(directory);
mkdirSync(out);
const log = (kind, fields = {}) => console.log(JSON.stringify({kind,t:Number(process.hrtime.bigint()),...fields}));
const events = [];
const server = createServer((req,res) => {
  if (req.method === "POST") {
    let body = "";
    req.on("data", chunk => body += chunk);
    req.on("end", () => {
      const event = JSON.parse(body);
      events.push(event);
      log("dom", event);
      res.writeHead(204).end();
    });
    return;
  }
  const url = new URL(req.url,"http://localhost"), trial = url.searchParams.get("trial") || "";
  res.setHeader("Content-Type","text/html");
  const frame = url.pathname === "/frame";
  const scenario = url.searchParams.get("scenario");
  const surface = url.pathname === "/outer"
    ? `<iframe style="position:absolute;left:150px;top:45px;width:440px;height:270px;border:0"
      src="http://localhost:${server.address().port}/frame?trial=${trial}&scenario=${scenario}"></iframe>`
    : scenario === "dnd" ? '<div id="source" draggable="true"></div><div id="target"></div>'
    : '<canvas id="target" width="135" height="90"></canvas><div id="off"></div>';
  res.end(`<!doctype html><style>body{margin:0;background:white}
  #source,#target,#off,#next{position:absolute;width:135px;height:90px;top:65px;background:#d6a}
  #source{left:30px;background:#6ad} #target{left:210px} #off{left:210px;display:none;background:#a65}
  #next{left:30px;top:170px} #target:hover{outline:5px solid blue}</style>${surface}
  ${url.pathname === "/outer" ? "" : '<button id="next">Next</button>'}
  <script>
  const trial = ${JSON.stringify(trial)}, scenario = ${JSON.stringify(scenario)};
  const report = (kind, data) => fetch("/event",{method:"POST",body:JSON.stringify({trial,event:kind,...data})});
  let held = false, clicks = 0;
  const target = document.querySelector("#target"), off = document.querySelector("#off");
  if (off && trial.includes("-off-")) off.style.display="block";
  for (const type of ["pointerover","pointermove","pointerdown","pointerup","pointercancel",
      "gotpointercapture","lostpointercapture","click","dragstart","dragenter","dragover","drop","dragend"]) {
    addEventListener(type,e => {
      const id = e.target.id || "";
      report(e.type,{id,trusted:e.isTrusted,buttons:e.buttons});
      if (scenario === "dnd") {
        if (type === "dragstart") {
          e.dataTransfer.setData("text/plain","fixture");
          report("start-effect",{id});
        }
        if ((type === "dragover" || type === "drop") && id === "target") e.preventDefault();
        if (type === "drop") { target.style.background="green"; report("drop-effect",{id}); }
      }
      if (type === "pointerdown" && id === "target" && scenario === "canvas") {
        held = true;
        target.setPointerCapture(e.pointerId);
      }
      if (type === "pointermove" && id === "target" && held && e.buttons === 1) {
        target.getContext("2d").fillRect(e.offsetX,e.offsetY,10,10);
        report("ink-effect",{id});
      }
      if (type === "pointerup" || type === "pointercancel") held=false;
      if (type === "click" && ["target","off","next"].includes(id)) {
        e.target.style.background = (++clicks % 2) ? "green" : "#d6a";
        report("click-effect",{id,clicks});
      }
    },true);
  }
  report("ready",{frame:${frame}});
  </script>`);
});
await new Promise(resolve => server.listen(0,"127.0.0.1",resolve));
const profile = join(out,"profile"), portFile = join(profile,"DevToolsActivePort");
const chrome = spawn(browser,["--no-first-run","--no-default-browser-check","--site-per-process",
  "--remote-debugging-port=0",`--user-data-dir=${profile}`,"about:blank"],{stdio:"ignore"});
const waitFor = async (check, ms=1500) => {
  const limit = Date.now()+ms;
  do {
    const value = check();
    if (value) return value;
    await delay(20);
  } while (Date.now()<limit);
};
const deadline = setTimeout(() => { chrome.kill(); process.exit(2); }, 120_000);
let ws;
try {
  const endpoint = await waitFor(() => { try { return readFileSync(portFile,"utf8"); } catch {} },10000);
  assert(endpoint,"DevToolsActivePort");
  const [port,path] = endpoint.trim().split("\n");
  ws = new WebSocket(`ws://127.0.0.1:${port}${path}`);
  const pending = new Map(), drags = [];
  let seq = 0;
  ws.addEventListener("message",({data}) => {
    const row = JSON.parse(data);
    if (row.method === "Input.dragIntercepted") drags.push(row.params.data);
    const reply = pending.get(row.id);
    if (!reply) return;
    pending.delete(row.id);
    if (row.error) reply.reject(Error(row.error.message));
    else reply.resolve(row.result);
  });
  await new Promise((resolve,reject) => {
    ws.addEventListener("open",resolve,{once:true});
    ws.addEventListener("error",reject,{once:true});
  });
  let sessionId, trial;
  const call = (method,params={},sid=sessionId) => new Promise((resolve,reject) => {
    const id = ++seq;
    pending.set(id,{resolve,reject});
    ws.send(JSON.stringify({id,method,params,...(sid ? {sessionId:sid} : {})}));
  });
  const input = async (method,params) => {
    const id = seq+1;
    log("send",{trial,id,method,type:params.type,point:params.x === undefined ? undefined : [params.x,params.y]});
    try {
      await call(method,params);
      log("ack",{trial,id,ok:true});
    } catch(error) {
      log("ack",{trial,id,ok:false,error:error.message});
      return false;
    }
    return true;
  };
  const mouse = (type,x,y,buttons=0) => input("Input.dispatchMouseEvent",{
    type,x,y,buttons,modifiers:0,pointerType:"mouse",
    button:type==="mouseMoved" && !buttons ? "none" : "left", ...(type==="mouseMoved" ? {} : {clickCount:1}),
  });
  const seen = (event,id) => events.some(r => r.trial===trial && r.event===event &&
    (id===undefined || r.id===id) && (r.trusted ?? true));
  const navigate = async (route, scenario) => {
    await call("Page.navigate",{url:`http://127.0.0.1:${server.address().port}/${route}?trial=${trial}&scenario=${scenario}`});
    assert(await waitFor(() => events.some(r => r.trial===trial && r.event==="ready" && r.frame===(route==="outer")),4000));
    await delay(300);
  };
  const press = async (x,y) => {
    await mouse("mousePressed",x,y,1);
    await mouse("mouseReleased",x,y);
  };
  const {targetInfos} = await call("Target.getTargets");
  ({sessionId} = await call("Target.attachToTarget",{targetId:targetInfos.find(t=>t.type==="page").targetId,flatten:true}));
  await call("Page.enable");
  for (const scenario of mode==="drag" ? ["dnd","canvas","click"] : ["canvas","frame"]) {
    for (const method of mode==="drag" ? (scenario==="dnd" ? ["cancel","cancelDragging","drop"] : ["cancel"]) :
      ["direct","move","wait","conditional","off","unknown"]) {
      for (let rep=1;rep<=3;rep++) {
        trial = `${scenario}-${method}-${rep}`;
        await navigate(scenario==="frame" ? "outer" : "local",scenario);
        if (scenario==="frame") {
          const {targetInfos} = await call("Target.getTargets",{},null);
          assert(targetInfos.some(t=>t.type==="iframe" && t.url.includes(`/frame?trial=${trial}&`)),
            `${trial}: missing out-of-process iframe target`);
        }
        if (mode==="drag") {
          drags.length=0;
          await input("Input.setInterceptDrags",{enabled:true});
          const origin = scenario==="dnd" ? [70,105] : [235,105], end = scenario==="click" ? origin : [285,120];
          await mouse("mouseMoved",...origin);
          await mouse("mousePressed",...origin,1);
          const down = await waitFor(() => seen("pointerdown"));
          assert(down,`${trial}: down not observed`);
          let captured;
          if (scenario!=="click") {
            await mouse("mouseMoved",...end,1);
            if (scenario==="dnd") {
              captured = await waitFor(() => drags.shift());
              assert(captured,`${trial}: no drag interception`);
              await input("Input.dispatchDragEvent",{type:"dragEnter",x:end[0],y:end[1],data:captured});
              await input("Input.dispatchDragEvent",{type:"dragOver",x:end[0],y:end[1],data:captured});
            } else assert(await waitFor(() => seen("ink-effect")));
          }
          const stop = events.length;
          log("stop",{trial,intercepted:!!captured});
          if (captured && method==="cancelDragging") await input("Input.cancelDragging",{});
          else if (captured) await input("Input.dispatchDragEvent",{type:method==="drop" ? "drop" : "dragCancel",
            x:end[0],y:end[1],data:captured});
          await mouse("mouseReleased",...end);
          await input("Input.setInterceptDrags",{enabled:false});
          await delay(250);
          const afterStop = events.slice(stop).filter(r=>r.trial===trial);
          await mouse("mouseMoved",65,200);
          await press(65,200);
          const next = !!await waitFor(() => seen("click-effect","next"));
          log("drag-result",{trial,next,afterStop:afterStop.map(r=>[r.event,r.id,r.buttons])});
        } else {
          const [x,y] = scenario==="frame" ? [360,145] : [210,100];
          const hovered = () => seen("pointermove","target") || seen("pointerover","target");
          let nudge = false;
          if (method!=="direct") {
            await mouse("mouseMoved",x,y);
            if (method==="wait") await waitFor(hovered,800);
            else if (method!=="move" && !await waitFor(hovered,400)) {
              nudge = true;
              await mouse("mouseMoved",x+1,y);
              await mouse("mouseMoved",x,y);
              await waitFor(hovered,400);
            }
          }
          const admit = ["direct","move"].includes(method) || hovered();
          const beforePress = events.length;
          if (admit) await press(x,y);
          if (method==="unknown") log("decision",{trial,outcome:"unknown",replayed:false});
          await delay(350);
          const scored = events.filter(r=>r.trial===trial);
          log("hover-result",{trial,admit,nudge,hoverBeforePress:events.slice(0,beforePress)
            .some(r=>r.trial===trial && r.id==="target" && ["pointermove","pointerover"].includes(r.event)),
            offHover:scored.filter(r=>r.id==="off" && ["pointermove","pointerover"].includes(r.event)).length,
            downs:scored.filter(r=>r.event==="pointerdown").map(r=>r.id),
            effects:scored.filter(r=>r.event==="click-effect").map(r=>r.id)});
        }
      }
    }
  }
} finally {
  clearTimeout(deadline);
  ws?.close();
  chrome.kill();
  server.close();
}
