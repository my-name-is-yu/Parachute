import assert from "node:assert/strict";
import {execFileSync,spawn} from "node:child_process";
import {closeSync,mkdirSync,openSync,readFileSync,unlinkSync,writeFileSync} from "node:fs";
import {dirname,join} from "node:path";
import {setTimeout as delay} from "node:timers/promises";
import {StrokeGate} from "./stop_probe.mjs";

const [portFile, fixture, native, pid, extension, ...args] = process.argv.slice(2);
const position=args.slice(0,4).map(Number);
const [fixtureA,bin,display,fullChain,diagnostic]=args.slice(4);
const measured=diagnostic==="1";
const out=dirname(dirname(portFile));
const [port,endpoint] = readFileSync(portFile,"utf8").trim().split(/\r?\n/);
const ws = new WebSocket(`ws://127.0.0.1:${port}${endpoint}`);
const pending=new Map();
let seq=0;
const log=(kind,fields={})=>console.log(JSON.stringify({kind,t:Number(process.hrtime.bigint()),...fields}));
ws.addEventListener("message",({data})=>{
  const row=JSON.parse(data);
  if (row.method==="Target.detachedFromTarget") log("page-detached",row.params);
  const request=pending.get(row.id);
  if (!request) return;
  pending.delete(row.id);
  clearTimeout(request.timer);
  if (row.error) request.reject(Error(row.error.message));
  else request.resolve(row.result);
});
function send(method,params={},sessionId) {
  const id=++seq;
  return new Promise((resolve,reject)=>{
    const timer=setTimeout(()=>{
      pending.delete(id);
      reject(Error(method+": no reply"));
    },10000);
    pending.set(id,{resolve,reject,timer});
    ws.send(JSON.stringify({id,method,params,sessionId}));
  });
}
async function evaluate(session,expression) {
  const {result,exceptionDetails}=await send("Runtime.evaluate",{
    expression,returnByValue:true,awaitPromise:true,
  },session);
  if (exceptionDetails) throw Error(result.description ?? exceptionDetails.text);
  return result.value;
}
async function until(check,message) {
  for (let i=0; i<40; i++) {
    const value=await check();
    if (value) return value;
    await delay(50);
  }
  throw Error(message);
}
const helpers=new Set();
function helper(binary,trace,...args) {
  const fd=openSync(trace,"w");
  try {
    const proc=spawn(binary,args,{stdio:["ignore",fd,fd]});
    helpers.add(proc);
    return ()=>{ proc.kill(); helpers.delete(proc); };
  } finally {
    closeSync(fd);
  }
}
const rows=path=>readFileSync(path,"utf8").split("\n").slice(0,-1).map(row=>JSON.parse(row));
const now=()=>Number(process.hrtime.bigint())/1e6;
const wall=()=>performance.timeOrigin+performance.now();
function snapshot() {
  return JSON.parse(execFileSync(native,["windows"],{encoding:"utf8"}));
}
const deadline=setTimeout(()=>{
  for (const proc of helpers) proc.kill();
  process.exit(2);
},240_000);
try {
  await new Promise((resolve,reject)=>{
    ws.addEventListener("open",resolve,{once:true});
    ws.addEventListener("error",()=>reject(Error("attested socket could not open")),{once:true});
  });
  const targets=async()=> (await send("Target.getTargets")).targetInfos;
  const worker=await until(async()=> (await targets()).find(
    t=>t.type==="service_worker" && t.url===`chrome-extension://${extension}/worker.js`),"attested extension worker missing");
  const pages=(await targets()).filter(t=>t.type==="page" && t.url===fixture);
  assert.equal(pages.length,1,"B target not unique");
  const targetId=pages[0].targetId;
  const attach=async id=>(await send("Target.attachToTarget",{targetId:id,flatten:true})).sessionId;
  const workerSession=await attach(worker.targetId);
  const ext=expr=>evaluate(workerSession,expr);
  assert.deepEqual(await ext("[chrome.runtime.id,chrome.runtime.getManifest().name,typeof transplantTabs]"),
    [extension,"Parachute Chrome Relay (Experimental)","function"]);
  const tabs=await ext(`chrome.tabs.query({url:${JSON.stringify(fixture)}})`);
  assert.equal(tabs.length,1,"B tab not unique");
  const tabId=tabs[0].id;
  const session=await attach(targetId);
  const page=expression=>evaluate(session,expression);
  const tabCall=(method,params)=>ext(`chrome.debugger.${method}(${JSON.stringify({tabId})}${
    params===undefined ? "" : ","+params})`);
  const extRead=async()=> (await tabCall("sendCommand",'"Runtime.evaluate",{expression:"performance.timeOrigin",returnByValue:true}')).result.value;
  const binding=async()=>{
    const tab=await ext(`chrome.tabs.get(${tabId})`);
    const {windowId,bounds}=await send("Browser.getWindowForTarget",{targetId});
    assert.equal(windowId,tab.windowId);
    assert.equal(tab.url,fixture);
    const {rows}=JSON.parse(execFileSync(native,["windows"],{encoding:"utf8"}));
    const matching=rows.filter(w=>w.kCGWindowOwnerPID===Number(pid) && w.kCGWindowLayer===0 &&
      w.kCGWindowName==="Parachute Takeover B" && w.kCGWindowIsOnscreen &&
      ["X","Y","Width","Height"].every((k,i)=>Math.abs(w.kCGWindowBounds[k]-
        [bounds.left,bounds.top,bounds.width,bounds.height][i])<=2));
    if (matching.length!==1) return null;
    const {frameTree:{frame}}=await send("Page.getFrameTree",{},session);
    return {windowId,wid:matching[0].kCGWindowNumber,targetId,session,tabId,frameId:frame.id,
      loaderId:frame.loaderId,doc:await page("performance.timeOrigin"),
      viewport:await page("[innerWidth,innerHeight,devicePixelRatio]"),
      bounds:[bounds.left,bounds.top,bounds.width,bounds.height]};
  };
  let prior=await until(binding,"B native window and CDP mapping disagree");
  const original=prior.bounds;
  const order=()=>snapshot().rows.filter(w=>w.kCGWindowOwnerPID===Number(pid) &&
    w.kCGWindowLayer===0 && w.kCGWindowIsOnscreen).map(w=>({
      wid:w.kCGWindowNumber,name:w.kCGWindowName,bounds:w.kCGWindowBounds,
    }));
  log("bound",prior);
  const job=(id,source,destination)=>({id,chromeWindow:source.windowId,source:source.bounds,destination});
  const invoke=(placement,change="async()=>{}")=>ext(
    `transplantTabs(${JSON.stringify(placement)},()=>true,${change},async()=>"phase3-probe")`);
  const destination=position;
  await tabCall("attach",'"1.3"');
  assert.equal(await extRead(),prior.doc);
  assert.equal(await page("performance.timeOrigin"),prior.doc);
  log("dual-attachment",{windowId:prior.windowId,tabId,session});
  const collision=await invoke(job("collision-control",prior,destination));
  assert.equal(collision.safe,true);
  assert.match(collision.error,/already attached/i);
  assert.equal((await binding()).wid,prior.wid);
  assert.equal(await extRead(),prior.doc);
  log("duplicate-extension-control",{rejectedBeforeMove:true,extensionRead:true,pageRead:true});
  await tabCall("detach");

  async function transplant(phase,frame) {
    const work=job(phase,prior,frame);
    work.recovery=frame;
    await ext("globalThis.phase3Ready=false; globalThis.phase3Continue=null");
    const change=`async row=>{
      if (!row.checkpoint) return;
      await new Promise(resolve=>{ globalThis.phase3Continue=resolve; globalThis.phase3Ready=true; });
    }`;
    let settled;
    const move=invoke(work,change).then(value=>{settled={value};},error=>{settled={error};});
    const trace=measured && phase!=="restore" && phase.endsWith("restore");
    let observed=0;
    async function checkpoint() {
      return until(async()=>{
        if (settled) return settled;
        const step=trace && await ext("phase3Trace.at(-1)");
        if (step && await ext("phase3Trace.length")>observed) {
          const nativeOrder=order();
          const browserOrder=await ext("chrome.windows.getAll({windowTypes:['normal']})");
          log("order-step",{phase,step,nativeOrder,focused:browserOrder.filter(w=>w.focused).map(w=>w.id)});
          observed++;
          await ext("phase3Resume()");
        }
        return await ext("phase3Ready && !!phase3Continue");
      },"placement checkpoint absent");
    }
    const state=await checkpoint();
    if (state!==true) {
      log("placement-rejected",{phase,result:state.value,error:state.error?.message});
      throw Error(phase+": placement did not reach the attachment checkpoint");
    }
    try {
      assert.equal(await extRead(),prior.doc);
      assert.equal(await page("performance.timeOrigin"),prior.doc);
      log("during-transplant",{phase,extensionRead:true,originalPageSessionRead:true});
    } finally {
      await ext("phase3Continue()");
      if (trace) await ext("globalThis.phase3Continue=null");
    }
    if (trace) await checkpoint();
    await move;
    if (settled.error) throw settled.error;
    assert(settled.value.chromeWindow!==undefined,JSON.stringify(settled.value));
    const next=await until(binding,`${phase}: replacement native mapping missing`);
    assert.equal(next.windowId,settled.value.chromeWindow);
    assert.notEqual(next.windowId,prior.windowId);
    assert.notEqual(next.wid,prior.wid);
    for (const key of ["doc","tabId","session","targetId","frameId","loaderId"])
      assert.equal(next[key],prior[key],`${phase}: ${key} changed`);
    await assert.rejects(extRead,/not attached/i);
    log("after-transplant",{phase,extensionDetached:true,originalPageSessionRead:true,
      previousWid:prior.wid,repair: settled.value.repaired,...next});
    prior=next;
  }
  await transplant("park",destination);
  await transplant("restore",original);
  if (fullChain==="1") {
    const physicalTrace=join(out,"physical.jsonl");
    const completePhysical=()=>rows(physicalTrace).filter(r=>r.kind==="physical-frame" &&
      r.status===0 && r.captureNs>0);
    const exposed=r=>Math.min(...r.colors.slice(0,2))>=40;
    if (measured) {
      helper(native,physicalTrace,"physical-frames");
      await until(()=>rows(physicalTrace).some(r=>r.kind==="physical-ready" && !r.error) &&
        completePhysical().length,
      "main display capture not ready");
    }
    const pagesA=(await targets()).filter(t=>t.type==="page" && t.url===fixtureA);
    assert.equal(pagesA.length,1,"A target not unique");
    const aSession=await attach(pagesA[0].targetId);
    const inA=expr=>evaluate(aSession,expr);
    const post=(id,type,x,y,buttons)=>send("Input.dispatchMouseEvent",{
      type,x,y,buttons,button:type==="mouseMoved" && !buttons?"none":"left",
      ...(type==="mouseMoved"?{}:{clickCount:1}),
    },id);
    let source,lastPoint;
    const modeList=measured ? ["press-inflight","move-inflight","receipt-control"] : ["cdp-ime","cdp-drag"];
    for (const condition of modeList) for (let i=0;i<3;i++) {
        const trial=condition+"-"+i;
        const trialDir=join(out,trial);
        mkdirSync(trialDir);
        await inA("events.length=0; document.querySelector('input').focus(); true");
        const aBaseline=snapshot();
        const aWindow=aBaseline.rows.find(w=>w.kCGWindowOwnerPID===Number(pid) &&
          w.kCGWindowLayer===0 && w.kCGWindowName==="Parachute Takeover A");
        assert(aWindow,"A native mapping missing");
        const aState=()=>inA("read()");
        const interference=()=>{
          const state=snapshot();
          const a=state.rows.find(w=>w.kCGWindowNumber===aWindow.kCGWindowNumber);
          return {front:state.front, bounds:a?.kCGWindowBounds, onScreen:a?.kCGWindowIsOnscreen,
            aPrecedesB:state.rows.findIndex(w=>w.kCGWindowNumber===aWindow.kCGWindowNumber)<
              state.rows.findIndex(w=>w.kCGWindowNumber===prior.wid)};
        };
        let ticks=0;
        const tickA=async()=>{
          if (condition!=="cdp-drag") {
            const text="にほんご".slice(0,1+ticks%4);
            await send("Input.imeSetComposition",{text,selectionStart:text.length,
              selectionEnd:text.length},aSession);
          } else {
            await post(aSession,"mouseMoved",101+ticks*5,122+ticks%3,1);
          }
          ticks++;
        };
        if (condition==="cdp-drag") await post(aSession,"mousePressed",100,122,1);
        await tickA();
        if (measured) {
          await page("physicalMarker=true; paint(); true");
          log("physical-begin",{trial,display:Number(display)});
        }
        const beforeA=await aState();
        log("trial-start",{trial,a:beforeA,native:interference()});
        const oldWid=prior.wid;
        if (measured) log("park-dispatch",{trial,oldWid});
        await transplant(trial+"-park",destination);
        if (measured) {
          let gone, oldWindow;
          try {
            gone=await until(()=>{
              oldWindow=snapshot().rows.find(w=>w.kCGWindowNumber===oldWid);
              if (!oldWindow) return Number(process.hrtime.bigint());
            },"old window still listed");
            const frame=await until(()=>completePhysical().find(r=>r.captureNs>gone && r.t>gone && !exposed(r)),
              "post-disappearance complete marker-negative frame missing");
            log("park-exposure-gate",{trial,oldWid,newWid:prior.wid,oldGoneObserved:gone,frame});
          } catch (error) {
            log("park-exposure-undetermined",{trial,oldWid,newWid:prior.wid,oldGoneObserved:gone,
              oldWindow,reason:error.message});
            throw error;
          }
        }
        await tickA();
        const parked=prior;
        const trace=join(out,trial+"-proxy.jsonl");
        const oldSource=source;
        source={wid:prior.wid,generation:trial};
        const stopProxy=helper(bin,trace,"generic",String(prior.wid),`--reuse-display=${display}`,"--video-freshness");
        let restoreSample,finishedPark=false;
        const previewTrace=join(trialDir,"preview.jsonl");
        const closePreview=helper(native,previewTrace,"preview-samples",trialDir);
        let pressed=null;
        const gate=new StrokeGate(async(type,point)=>{
          const command={down:"mousePressed",drag:"mouseMoved",up:"mouseReleased",cleanup:"mouseReleased"}[type];
          if (type==="down") pressed=point;
          if (measured) log("input-send",{trial,type,point,wall:wall()});
          await post(session,command,point.x,point.y,type==="up" || type==="cleanup"?0:1);
          pressed=type==="up" || type==="cleanup"?null:point;
          log("ack",{trial,type,point});
        },now,10_000);
        try {
          const frameReady=await until(()=>{
            const traceRows=rows(trace);
            const host=traceRows.find(r=>r.kind==="lab-ready");
            if (host && traceRows.some(r=>r.kind==="video-frame" && r.queued && r.origin===source.wid))
              return host;
          },"proxy not ready");
          assert.equal(frameReady.display,Number(display));
          const pixels=(name,token)=>{
            if (token!==source || token.wid!==prior.wid) return false;
            const path=join(trialDir,"proxy-"+name+".png");
            execFileSync("/usr/sbin/screencapture",["-x","-o","-l",String(frameReady.wid),path]);
            const [image,point]=execFileSync(native,["stack-pixels",path],{encoding:"utf8"}).trim().split("\n").map(JSON.parse);
            const [,height]=prior.viewport;
            return {ink:image.colors[5],point:point.x<0 ? null :
              {x:Math.round(point.x*prior.bounds[2]),y:Math.round(height+(point.y-1)*prior.bounds[3])}};
          };
          const readB=()=>page("read()");
          const rearm=async name=>{
            await page("disarm()");
            await until(()=>pixels(name+"-blank",source)?.point===null,"previous task pixels did not clear");
            await page("arm()");
            const fresh=await until(()=>{
              const point=pixels(name,source)?.point;
              return point && (!lastPoint || Math.abs(point.x-lastPoint.x)>45) && point;
            },"new random target not distinguishable on proxy");
            lastPoint=fresh;
            return fresh;
          };
          assert.equal(pixels("stale",oldSource ?? {wid:source.wid}),false);
          const point=await rearm("01-target");
          const inspect=async(start,type,predicate=()=>true)=>until(async()=>
            (await readB()).events.slice(start).find(e=>e.type===type && predicate(e)),trial+": "+type+" missing");
          const click=async pt=>{
            const start=(await readB()).events.length;
            await post(session,"mouseMoved",pt.x,pt.y,0);
            log("ack",{trial,type:"hover",point:pt});
            await inspect(start,"pointermove",e=>e.hit);
            await post(session,"mousePressed",pt.x,pt.y,1);
            await inspect(start,"pointerdown",e=>e.hit);
            await post(session,"mouseReleased",pt.x,pt.y,0);
            return inspect(start,"click",e=>e.hit);
          };
          await click(point);
          const draft="draft-"+trial;
          await page("document.querySelector('input').select()");
          await send("Input.insertText",{text:draft},session);
          assert.equal((await readB()).value,draft);
          await tickA();
          writeFileSync(join(trialDir,"preview"),"");
          const previewOn=await until(()=>rows(previewTrace).findLast(
            e=>e.kind==="preview" && e.visible),"preview not shown");
          const previewImage=join(trialDir,"preview.png");
          await until(()=>{
            execFileSync("/usr/sbin/screencapture",["-x","-o","-l",String(previewOn.wid),previewImage]);
            const [image]=execFileSync(native,["stack-pixels",previewImage],{encoding:"utf8"}).trim().split("\n").map(JSON.parse);
            return image.colors[4]>0;
          },"current task not visible in preview");
          unlinkSync(join(trialDir,"preview"));
          await until(()=>rows(previewTrace).findLast(
            e=>e.kind==="preview" && !e.visible && e.t>previewOn.t),"preview not closed");
          assert.equal(previewOn.key,false);
          if (measured) {
            let lower=-Infinity,upper=Infinity;
            for (let n=0;n<8;n++) {
              const sent=wall();
              const browser=await page("performance.timeOrigin+performance.now()");
              const received=wall();
              lower=Math.max(lower,browser-received-.1);
              upper=Math.min(upper,browser-sent+.1);
            }
            log("renderer-clock",{trial,lower,upper});
          }
          const start=(await readB()).events.length;
          const ticket=gate.resume({t:now()});
          const leg1={x:point.x+28,y:point.y};
          const leg2={x:leg1.x,y:leg1.y+35};
          let flight;
          if (condition==="press-inflight") {
            flight=gate.dispatch(ticket,"down",point);
          } else {
            assert(await gate.dispatch(ticket,"down",point));
            await inspect(start,"pointerdown",e=>e.hit);
            assert(await gate.dispatch(ticket,"drag",leg1));
            await inspect(start,"pointermove",e=>e.ink && e.x===leg1.x);
            await tickA();
            log("route-change",{trial,from:leg1,to:leg2});
            flight=gate.dispatch(ticket,"drag",leg2);
            if (condition!=="move-inflight") {
              assert(await flight);
              await inspect(start,"pointermove",e=>e.ink && e.y===leg2.y);
            }
          }
          if (measured) log("stop-request",{trial,wall:wall()});
          const stopping=gate.stop();
          assert.equal(await gate.dispatch(ticket,"drag",point),false);
          assert((await Promise.all([flight,stopping]))[0]);
          await inspect(start,"pointerup");
          await inspect(start,"lostpointercapture");
          if (condition!=="press-inflight")
            await until(()=>pixels("ink",source)?.ink>0,"drag ink not visible on proxy");
          const afterStop=(await readB()).events.slice(start);
          assert(afterStop.some(e=>e.type==="pointerdown" && e.hit));
          if (condition==="move-inflight")
            assert(afterStop.some(e=>e.type==="pointermove" && e.ink && e.y===leg2.y));
          const next=await rearm("02-resume");
          gate.resume({t:now()});
          assert.equal(await gate.dispatch(ticket,"down",point),false);
          await click(next);
          assert.equal((await readB()).value,draft);
          log("parked-effects",{trial,point,next,staleCommandRejected:true,staleSourceRejected:true,
            afterStop,previewOn,native:interference(),draft,
            bPhysicallyExposed:parked.bounds[0]+parked.bounds[2]>0});
          if (measured) restoreSample=rows(trace).findLast(r=>r.kind==="video-freshness" &&
            r.queued && r.origin===source.wid && r.sourceMachTime>0);
          finishedPark=true;
        } catch (error) {
          log("trial-failure",{trial,message:error.message,pressed,b:await page("read()"),
            a:await aState(),native:interference()});
          throw error;
        } finally {
          closePreview();
          if (!measured || !finishedPark) stopProxy();
        }
        if (measured) await ext("globalThis.phase3Trace=[]; globalThis.phase3Pause=true");
        const restoreStarted=Number(process.hrtime.bigint());
        try {
          await transplant(trial+"-restore",original);
          if (measured) {
            const oldBinding=source;
            source={wid:prior.wid,generation:trial+"-restored"};
            const newTrace=join(trialDir,"restored-proxy.jsonl");
            const closeNew=helper(bin,newTrace,"generic",String(prior.wid),`--reuse-display=${display}`,"--video-freshness");
            try {
              const accept=(token,sample)=>token===source && sample?.origin===source.wid &&
                sample.sourceMachTime>0 && sample.queued;
              const current=await until(()=>rows(newTrace).find(r=>r.kind==="video-freshness" &&
                accept(source,r)),"restored native sample absent");
              assert(restoreSample);
              assert(!accept(oldBinding,restoreSample));
              assert(!accept(source,restoreSample));
              const afterBind=rows(trace).filter(r=>r.kind==="video-freshness" && r.t>current.t);
              assert(afterBind.every(r=>!accept(oldBinding,r)));
              log("generation-control",{trial,restoreStarted,injected:restoreSample,current,
                oldCallbacksAfterFirstCurrent:afterBind,
                acceptedCurrent:true,rejectedOld:true});
            } finally {
              closeNew();
            }
          }
        } finally {
          if (measured) {
            stopProxy();
            await ext("globalThis.phase3Trace=null; globalThis.phase3Pause=false");
          }
        }
        if (measured) log("physical-end",{trial});
        assert.equal((await page("read()")).value,"draft-"+trial);
        const beforeNext=(await aState()).events.length;
        if (condition==="cdp-drag") await post(aSession,"mouseReleased",101+ticks*5,122,0);
        else await send("Input.insertText",{text:"次"},aSession);
        const a=await aState();
        assert(a.events.slice(beforeNext).some(e=>e.type===(condition==="cdp-drag"?"pointerup":"input")));
        log("trial-complete",{trial,a,native:interference(),draftPreserved:true});
    }
  }
  log("complete",{ownershipRoundTrip:true});
} finally {
  clearTimeout(deadline);
  for (const proc of helpers) proc.kill();
  ws.close();
}
