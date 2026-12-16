import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {createInterface} from "node:readline";
import {setTimeout as delay} from "node:timers/promises";

const [portFile, ...urls] = process.argv.slice(2);
const port = readFileSync(portFile, "utf8").split(/\r?\n/)[0];
assert(/^\d+$/.test(port));
const ws = new WebSocket("ws://127.0.0.1:" + port + "/devtools/browser");
const pending = new Map();
let next = 0;
const log = (kind, data = {}) => console.log(JSON.stringify({kind,t:Number(process.hrtime.bigint()),...data}));
ws.addEventListener("message", ({data}) => {
  const {id,error,result} = JSON.parse(data);
  const item = pending.get(id);
  if (!item) return;
  pending.delete(id);
  if (error) item.reject(Error(error.message));
  else item.resolve(result);
});
const command = (method, params = {}, sessionId) => new Promise((resolve,reject) => {
  const id = ++next;
  pending.set(id,{resolve,reject});
  ws.send(JSON.stringify({id,method,params,sessionId}));
});
try {
  await new Promise((resolve,reject) => {
    ws.addEventListener("open",resolve,{once:true});
    ws.addEventListener("error",reject,{once:true});
  });
  const {targetInfos} = await command("Target.getTargets");
  const sessions = [];
  for (const url of urls) {
    const targets = targetInfos.filter(t => t.type === "page" && t.url === url);
    assert.equal(targets.length,1,url);
    const {targetId} = targets[0];
    const {sessionId} = await command("Target.attachToTarget",{targetId,flatten:true});
    sessions.push(sessionId);
    log("mapped",{url,targetId,...await command("Browser.getWindowForTarget",{targetId})});
  }
  log("ready");
  for await (const line of createInterface({input:process.stdin})) {
    const {slot,x,y,generation} = JSON.parse(line);
    const session = sessions[slot];
    assert(session);
    const {result:{value:height}} = await command("Runtime.evaluate",
      {expression:"innerHeight",returnByValue:true},session);
    const point = {x,y:height-y};
    log("received",{slot,generation,point});
    const mouse = (type,button,buttons,point) => command("Input.dispatchMouseEvent",{
      type,button,buttons,modifiers:0,...point,...(type === "mouseMoved" ? {} : {clickCount:1}),
    },session);
    const end = {...point,x:point.x+60};
    await mouse("mouseMoved","none",0,point);
    await mouse("mousePressed","left",1,point);
    await delay(70);
    await mouse("mouseReleased","left",0,point);
    await delay(210);
    await mouse("mousePressed","left",1,point);
    await delay(120);
    await mouse("mouseMoved","left",1,end);
    await delay(120);
    await mouse("mouseReleased","left",0,end);
    log("sent",{slot,generation});
  }
} finally {
  ws.close();
}
