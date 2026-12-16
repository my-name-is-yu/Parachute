import assert from "node:assert/strict";
import {execFileSync, spawn} from "node:child_process";
import {closeSync, existsSync, mkdirSync, openSync, readFileSync} from "node:fs";
import {createServer} from "node:http";
import {join,resolve} from "node:path";
import {createInterface} from "node:readline";
import {setTimeout as delay} from "node:timers/promises";

const [directory,browser] = process.argv.slice(2);
const out = resolve(directory);
mkdirSync(out);
const root = new URL("../.work/",import.meta.url).pathname;
const native = join(root,"video-probe");
const relay = join(root,"Parachute Live Relay.app/Contents/MacOS/RelayLab");
const now = () => Number(process.hrtime.bigint());
const log = (kind,row={}) => console.log(JSON.stringify({kind,t:now(),...row}));
const fixture = (frame,outer,port) => `<!doctype html><title>Capture Input B</title>
<style>body{margin:0}canvas,iframe{position:absolute;left:${frame?0:140}px;top:${frame?0:70}px;border:0}
canvas{background:#6827b8;touch-action:none}</style>${outer ?
  `<iframe src="http://localhost:${port}/child" width="380" height="220"></iframe>` :
  '<canvas width="380" height="220"></canvas>'}
<script>
const canvas=document.querySelector("canvas"), ctx=canvas?.getContext("2d");
let held=false;
window.observed=[];
for (const type of ["pointermove","pointerdown","pointerup","pointercancel","gotpointercapture","lostpointercapture","click"])
  addEventListener(type,e=>{
    const x=e.clientX+${frame?140:0},y=e.clientY+${frame?70:0};
    if (canvas && e.target===canvas && type==="pointerdown") {
      held=true; canvas.setPointerCapture(e.pointerId);
    }
    const ink=!!(held && e.buttons===1 && type==="pointermove");
    if (ink) {
      ctx.fillStyle="#18aeb2"; ctx.fillRect(e.offsetX-2,e.offsetY-2,5,5);
    }
    if (type==="pointerup" || type==="pointercancel") held=false;
    if (e.isTrusted) observed.push({type,x,y,buttons:e.buttons,ink});
  });
</script>`;
const server = createServer((req,res) => {
  res.setHeader("Content-Type","text/html");
  res.end(req.url==="/a" ? "<title>Capture Input A</title><input autofocus>" :
    fixture(req.url==="/child",req.url==="/outer",server.address().port));
});
await new Promise(resolve=>server.listen(0,"127.0.0.1",resolve));
const base = "http://127.0.0.1:"+server.address().port;
const opened=new Set();
server.on("request",req=>opened.add(req.url));
const endpoint = join(out,"profile","DevToolsActivePort");
const children = [];
function child(name,command,args,pipe=false) {
  const fd = openSync(join(out,name),"w");
  const process = spawn(command,args,{stdio:[pipe?"pipe":"ignore",pipe?"pipe":fd,fd]});
  closeSync(fd);
  children.push(process);
  return process;
}
const read = name => {
  try { return readFileSync(join(out,name),"utf8").trim().split("\n").filter(s=>s.startsWith("{")).map(JSON.parse); }
  catch { return []; }
};
async function until(check,message,ms=5000) {
  const end = Date.now()+ms;
  do {
    const value = await check();
    if (value) return value;
    await delay(20);
  } while (Date.now()<end);
  throw Error(message);
}
let ws;
const timeout = setTimeout(()=>{ for (const p of children) p.kill(); process.exit(2); },600_000);
try {
  const screen = child("display.jsonl",relay,["hold-display"]);
  const display = await until(()=>read("display.jsonl").find(r=>r.kind==="display-ready"),"virtual display missing");
  const {bounds} = display.screens.find(s=>s.id===display.display);
  const chrome = child("chrome.log",browser,["--no-first-run","--no-default-browser-check",
    "--site-per-process",`--user-data-dir=${join(out,"profile")}`,base+"/canvas"]);
  await until(()=>opened.has("/canvas"),"B fixture did not load");
  child("a-launch.log",browser,[`--user-data-dir=${join(out,"profile")}`,"--new-window",base+"/a"]);
  await until(()=>opened.has("/a"),"A fixture did not load");
  log("approve",{url:base+"/a"});
  const port = await until(()=>{try{return readFileSync(endpoint,"utf8").split(/\r?\n/)[0];}catch{}},
    "manual debugging endpoint missing",120000);
  ws = new WebSocket(`ws://127.0.0.1:${port}/devtools/browser`);
  let seq=0;
  const pending = new Map();
  ws.addEventListener("message",({data})=>{
    const row=JSON.parse(data), request=pending.get(row.id);
    if (!request) return;
    pending.delete(row.id);
    if (row.error) request.reject(Error(row.error.message));
    else request.resolve(row.result);
  });
  await new Promise((resolve,reject)=>{
    ws.addEventListener("open",resolve,{once:true}); ws.addEventListener("error",reject,{once:true});
  });
  const send=(method,params={},sessionId)=>new Promise((resolve,reject)=>{
    const id=++seq;
    pending.set(id,{resolve,reject});
    ws.send(JSON.stringify({id,method,params,sessionId}));
  });
  const targets=async ()=> (await send("Target.getTargets")).targetInfos;
  const page=(await targets()).find(t=>t.type==="page" && t.url===base+"/canvas");
  assert(page,"B page missing");
  const attach=async targetId=>(await send("Target.attachToTarget",{targetId,flatten:true})).sessionId;
  const top=await attach(page.targetId);
  const call=(method,params)=>send(method,params,top);
  const evaluate=async (expression,session=top)=>
    (await send("Runtime.evaluate",{expression,returnByValue:true},session)).result.value;
  log("dismiss-bar",{url:base+"/a"});
  await until(()=>existsSync(join(out,"operator-ready")),"dismiss-bar checkpoint missing",120000);
  execFileSync(native,["place",String(chrome.pid),"Capture Input B",...[
    bounds[0]+32,bounds[1]+36,610,500].map(String)]);
  const windows=()=>JSON.parse(execFileSync(native,["windows"],{encoding:"utf8"})).rows;
  const win=await until(()=>windows().find(w=>w.kCGWindowOwnerPID===chrome.pid &&
    w.kCGWindowName==="Capture Input B" && w.kCGWindowLayer===0 &&
    w.kCGWindowBounds.X===bounds[0]+32),"parked B missing");
  const wid=win.kCGWindowNumber;
  const ready=await until(async ()=> {
    const size=await evaluate("[innerWidth, innerHeight, devicePixelRatio, document.visibilityState]");
    return size?.[0]>=520 && size?.[1]>=290 && size?.[3]==="visible" && size;
  },"expected parked viewport");
  assert.equal(ready[2],1,"measurement requires 1x CSS viewport");
  log("parked",{wid,display:display.display,bounds:win.kCGWindowBounds,viewport:ready});
  const capture=child("capture-helper.log",native,["capture-requests",String(wid)],true);
  const replies=createInterface({input:capture.stdout})[Symbol.asyncIterator]();
  assert.equal(JSON.parse((await replies.next()).value).kind,"capture-ready");
  async function region(mode,rect,data) {
    capture.stdin.write(JSON.stringify({mode,rect,data})+"\n");
    const reply=await replies.next();
    assert(!reply.done,`capture helper exited (mode=${mode}, status=${capture.exitCode})`);
    const row=JSON.parse(reply.value);
    assert.equal(row.kind,"capture-region");
    return row;
  }
  const clip={x:166,y:91,width:102,height:77,scale:1};
  const crop=[clip.x,clip.y,clip.width,clip.height];
  const expectedSize=crop.slice(2);
  const mouse=async (type,x,y,buttons)=>call("Input.dispatchMouseEvent",{
    type,x,y,buttons,button:type==="mouseMoved" && !buttons ? "none" : "left",
    ...(type==="mouseMoved"?{}:{clickCount:1}),pointerType:"mouse",modifiers:0
  });
  const positions=[[200,109],[209,114],[218,119],[227,124],[236,129],[245,134]];
  const same=(row,point)=>Math.abs(row.x-point[0])<.6 && Math.abs(row.y-point[1])<.6;
  const results=[];
  for (const surface of ["canvas","oopif"]) {
    const url=base+(surface==="canvas"?"/canvas":"/outer");
    await call("Page.navigate",{url});
    await until(async()=>await evaluate("location.href")===url &&
      await evaluate("document.readyState")==="complete","surface not ready");
    let target=top;
    if (surface==="oopif") {
      const remote=await until(async()=> (await targets()).find(t=>t.type==="iframe" &&
        t.url===`http://localhost:${server.address().port}/child`),"no cross-site child CDP target");
      target=await attach(remote.targetId);
      log("oopif",{targetId:remote.targetId,url:remote.url});
    }
    await until(()=>evaluate("Array.isArray(window.observed)",target),"child not ready");
    let proxy;
    let streamLog;
    const nativeCrop=[clip.x,win.kCGWindowBounds.Height-await evaluate("innerHeight")+clip.y,...expectedSize];
    const {data:verification}=await call("Page.captureScreenshot",{format:"png",fromSurface:true,clip});
    const checked=await region("png",[0,0,...expectedSize],verification);
    assert.deepEqual(checked.size,expectedSize);
    assert(checked.colors[4],"CDP clip missed Canvas");
    const modes=["none","stream","native-full","native-partial","cdp-full","cdp-clip"];
    const unavailable = new Set();
    for (let rep=0; rep<24; rep++) {
      for (const mode of [...modes.slice(rep%modes.length),...modes.slice(0,rep%modes.length)]) {
        if (unavailable.has(mode)) continue;
        if (mode==="none" && proxy) {
          const closed = new Promise(resolve=>proxy.once("exit",resolve));
          proxy.kill();
          await closed;
          proxy=null;
        } else if (mode!=="none" && !proxy) {
          streamLog=surface+"-"+rep+"-"+mode+"-proxy.jsonl";
          proxy=child(streamLog,relay,["generic",String(wid),`--reuse-display=${display.display}`,"--video-freshness"]);
          await until(()=>read(streamLog).some(r=>r.kind==="video-frame" && r.queued && r.origin===wid),
            "proxy did not receive native frames");
        }
        const rows = ()=>evaluate("window.observed",target);
        const clear = async ()=> {
          await evaluate("observed.length=0",top);
          if (target!==top) await evaluate("observed.length=0",target);
        };
        if (rep===0 && mode.startsWith("native-")) {
          const nativeMode=mode.split("-")[1];
          const trial=await region(nativeMode,nativeCrop);
          log("native-region-check",{surface,mode,error:trial.error,colors:trial.colors,size:trial.size});
          if (trial.error || !trial.colors?.[4] || trial.size?.some((v,i)=>v!==expectedSize[i])) {
            unavailable.add(mode);
            continue;
          }
        }
        const origin=[188,101];
        await clear();
        await mouse("mouseMoved",...origin,0);
        const hovered=async()=> (await rows()).some(r=>r.type==="pointermove" && same(r,origin));
        if (!await hovered()) {
          await mouse("mouseMoved",origin[0]+1,origin[1],0);
          await mouse("mouseMoved",...origin,0);
        }
        await until(hovered,"intended hover before press missing",1000);
        await mouse("mousePressed",...origin,1);
        await until(async()=> (await rows()).some(r=>r.type==="pointerdown" && same(r,origin)),"down missing",1000);
        const samples=[];
        for (let i=0; i<positions.length; i++) {
          const point=positions[i], gap=[0,4,9][(i+rep)%3];
          const from=now();
          let captured=from;
          if (mode.startsWith("cdp-")) {
            const {data}=await call("Page.captureScreenshot",{format:"png",fromSurface:true,
              ...(mode==="cdp-clip" ? {clip} : {})});
            captured=now();
            if (mode==="cdp-full") {
              const result=await region("png",crop,data);
              assert.deepEqual(result.size,expectedSize);
              assert(result.colors[4],"full CDP crop missed Canvas");
            }
          } else if (mode.startsWith("native-")) {
            const result=await region(mode.split("-")[1],nativeCrop);
            captured=result.t;
            assert.deepEqual(result.size,expectedSize);
            assert(result.colors[4],"native region missed Canvas");
          } else if (mode==="stream") {
            const latest=read(streamLog).filter(r=>r.kind==="video-frame" && r.queued && r.origin===wid).at(-1);
            assert(latest,"no native proxy frame");
            captured=latest.t;
          }
          const ready=now();
          if (gap) await delay(gap);
          const sent=now();
          await mouse("mouseMoved",...point,1);
          samples.push({point,gap,captured,ready,sent,ack:now(),durationMs:(ready-from)/1e6});
          await delay(25);
        }
        const next=[280,142];
        await mouse("mouseMoved",...next,1);
        await mouse("mouseReleased",...next,0);
        const before=await rows();
        const click=[305,155];
        await mouse("mouseMoved",...click,0);
        await mouse("mousePressed",...click,1);
        await mouse("mouseReleased",...click,0);
        const seen=await rows();
        const parent=target===top ? [] : await evaluate("window.observed");
        for (const s of samples) {
          const matching=seen.filter(r=>r.type==="pointermove" && same(r,s.point) && r.buttons===1);
          const result={surface,mode,rep,...s,receipt:matching.length,ink:matching.filter(r=>r.ink).length,
            parent:parent.filter(r=>r.type==="pointermove" && same(r,s.point)).length};
          results.push(result);
          log("move",result);
        }
        log("gesture",{surface,mode,rep,next:before.some(r=>r.type==="pointermove" && r.ink && same(r,next)),
          gained:before.some(r=>r.type==="gotpointercapture"),
          released:before.some(r=>r.type==="lostpointercapture"),
          click:seen.slice(before.length).filter(r=>r.type==="click" && same(r,click)).length});
      }
    }
    if (proxy) proxy.kill();
    if (target!==top) await send("Target.detachFromTarget",{sessionId:target});
  }
  log("complete",{moves:results.length,nativeDisplay:display.display});
  assert(!screen.killed);
} finally {
  clearTimeout(timeout);
  ws?.close();
  for (const p of children) p.kill();
  server.close();
}
