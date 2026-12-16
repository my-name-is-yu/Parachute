import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import test from "node:test";
import {runInNewContext} from "node:vm";
import {StrokeGate} from "./stop_probe.mjs";

const source = execFileSync("git", ["show", "ff6790f:ChromeEngine/transplant.js"], {
  cwd: new URL(".", import.meta.url), encoding:"utf8",
});

function fixture(extensionAlreadyAttached) {
  const tabs = [{id:7, url:"https://fixture.invalid/work", active:true, status:"complete", groupId:-1}];
  const original = [850,110,640,540], parked = [-1250,40,640,540];
  const makeWindow = (id,[left,top,width,height],tabs) =>
    ({id,left,top,width,height,tabs,type:"normal",state:"normal",focused:false});
  const windows = new Map([[1,makeWindow(1,original,tabs)]]);
  const held = new Set(extensionAlreadyAttached ? [7] : []);
  const moves = [];
  const chrome = {
    debugger: {
      attach: async ({tabId}) => {
        if (held.has(tabId)) throw Error("mock duplicate extension attachment");
        held.add(tabId);
      },
      detach: async ({tabId}) => { assert(held.delete(tabId)); },
      sendCommand: async ({tabId},method,{expression}) => {
        assert(held.has(tabId) && method==="Runtime.evaluate");
        return {result:{value:expression==="[scrollX, scrollY]" ? [0,22] : true}};
      },
    },
    windows:{
      getAll:async()=>structuredClone([...windows.values()]),
      get:async id=>structuredClone(windows.get(id)),
      create:async()=> {
        windows.set(2,makeWindow(2,parked,[{id:9,url:"about:blank"}]));
        return structuredClone(windows.get(2));
      },
    },
    tabs:{
      move:async (ids,{windowId})=>{
        assert.deepEqual([...ids],[7]);
        windows.get(windowId).tabs.push(...windows.get(1).tabs);
        windows.delete(1);
        moves.push(windowId);
      },
      remove:async id=>{ windows.get(2).tabs=windows.get(2).tabs.filter(tab=>tab.id!==id); },
      get:async id=>structuredClone(windows.get(2).tabs.find(tab=>tab.id===id)),
    },
  };
  const transplant = runInNewContext(source+"\ntransplantTabs", {
    chrome, usableWindow:w=>!!w, webURL:url=>url.startsWith("https://fixture.invalid/"),
  });
  const run = () => transplant({id:"B",source:original,destination:parked},()=>true);
  return {run,held,windows,moves};
}

test("ff6790f transplant proceeds when no extension relay attachment is held", async () => {
  const {run,held,windows,moves}=fixture(false);
  const result=await run();
  assert.equal(result.chromeWindow,2);
  assert.equal(result.repaired,true);
  assert.deepEqual(moves,[2]);
  assert.deepEqual(windows.get(2).tabs.map(tab=>tab.id),[7]);
  assert.equal(held.size,0);
});

test("ff6790f transplant stops before mutation on a simulated duplicate extension attach", async () => {
  const {run,held,windows,moves}=fixture(true);
  const result=await run();
  assert.equal(result.safe,true);
  assert.match(result.error,/mock duplicate extension attachment/);
  assert.deepEqual([...windows.keys()],[1]);
  assert.deepEqual(moves,[]);
  assert.deepEqual([...held],[7]);
});

class ImageAdmission {
  bind(window,stream,t) {
    this.binding={window,stream,t};
    this.frame=null;
  }

  accept(binding,sample) {
    if (binding!==this.binding || sample.window!==binding.window || sample.stream!==binding.stream ||
        sample.sourceTime<=Math.max(binding.t,this.frame?.sourceTime ?? 0) ||
        sample.width!==610 || sample.height!==500) return false;
    this.frame=sample;
    return true;
  }
}

test("late same-size pixels are rejected across park, preview, and restore even if they arrive last", async () => {
  const inbox=new ImageAdmission();
  const calls=[];
  const gate=new StrokeGate(async (type,point)=>{ calls.push({type,point}); },()=>50,20);
  const frame=(window,stream,sourceTime)=>({window,stream,sourceTime,t:50,width:610,height:500});
  inbox.bind(10,"physical",30);
  const original=inbox.binding;
  const oldImage=frame(10,"physical",32);
  assert(inbox.accept(original,oldImage));
  const oldTicket=gate.resume(inbox.frame);
  await gate.stop();

  inbox.bind(20,"parked",34);
  const parked=inbox.binding;
  assert(!inbox.accept(parked,frame(20,"parked",34)));
  const parkedImage=frame(20,"parked",36);
  assert(inbox.accept(parked,parkedImage));
  assert(!inbox.accept(original,{...oldImage,t:51}));
  assert(!inbox.accept(parked,frame(20,"parked",35)));
  assert(!inbox.accept(parked,frame(20,"preview",37)));
  assert.equal(inbox.frame,parkedImage);
  const first=gate.resume(inbox.frame);
  assert(!await gate.dispatch(oldTicket,"down","old physical target"));
  assert(await gate.dispatch(first,"down","parked target"));
  assert(await gate.dispatch(first,"drag","replanned point"));
  await gate.stop();
  assert(!await gate.dispatch(first,"drag","late queued move"));

  inbox.bind(30,"restored",41);
  const restored=inbox.binding;
  assert(inbox.accept(restored,frame(30,"restored",45)));
  assert(!inbox.accept(parked,frame(20,"parked",46)));
  assert.equal(inbox.frame.sourceTime,45);
  const next=gate.resume(inbox.frame);
  assert(!await gate.dispatch(first,"down","old parked target"));
  assert(await gate.dispatch(next,"down","restored target"));
  assert(await gate.dispatch(next,"up","restored target"));
  assert.deepEqual(calls,[
    {type:"down",point:"parked target"},
    {type:"drag",point:"replanned point"},
    {type:"cleanup",point:"replanned point"},
    {type:"down",point:"restored target"},
    {type:"up",point:"restored target"},
  ]);
});

test("stop does not retract a dispatched move; failed cleanup blocks resume", async () => {
  const dispatched=[];
  let finishMove;
  const inFlight=new Promise(resolve=>{ finishMove=resolve; });
  const gate=new StrokeGate(async type=>{
    dispatched.push(type);
    if (type==="drag") await inFlight;
    if (type==="cleanup") throw Error("unknown cleanup outcome");
  },()=>50,20);
  const ticket=gate.resume({t:49});
  assert(await gate.dispatch(ticket,"down",1));
  const move=gate.dispatch(ticket,"drag",2);
  await assert.rejects(gate.stop(),/unknown cleanup outcome/);
  assert(!await gate.dispatch(ticket,"down",1));
  assert.throws(()=>gate.resume({t:50}));
  finishMove();
  assert(await move);
  assert.deepEqual(dispatched,["down","drag","cleanup"]);
});
