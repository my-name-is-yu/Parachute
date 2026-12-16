import assert from "node:assert/strict";
import {setTimeout as delay} from "node:timers/promises";

export async function runPressCleanup({send, evaluate, reset, log}) {
  const origin = {x:140, y:145}, next = {x:280, y:155};
  const mouse = (type, point, buttons) => send("Input.dispatchMouseEvent", {
    type, ...point, buttons, modifiers:0, button: type === "mouseMoved" ? (buttons ? "left" : "none") : "left",
    ...(type === "mouseMoved" ? {} : {clickCount:1}),
  });
  const events = () => evaluate("window.stopEvents");
  const waitForDown = async () => {
    let observed = [];
    for (let attempt = 0; attempt < 20; attempt++) {
      observed = await events();
      if (observed.some(r => r.type === "pointerdown" && r.trusted)) break;
      await delay(25);
    }
    return observed;
  };
  const complete = {release:0, cancelDragging:0, leave:0, touchCancel:0};
  for (const action of Object.keys(complete)) {
    for (let rep = 1; rep <= 3; rep++) {
      await reset(action, rep);
      await evaluate(`(() => {
        window.stopEvents = [];
        for (const type of ["pointerdown","pointerup","pointercancel","gotpointercapture",
            "lostpointercapture","pointermove","click"]) {
          document.addEventListener(type, e => {
            if (e.target.tagName === "CANVAS") stopEvents.push({type, x:e.clientX,y:e.clientY,
              buttons:e.buttons, pointer:e.pointerType, trusted:e.isTrusted});
          }, true);
        }
      })()`);
      const touch = action === "touchCancel";
      await delay(350);
      await mouse("mouseMoved", next, 0);
      await mouse("mousePressed", next, 1);
      await waitForDown();
      await mouse("mouseReleased", next, 0);
      await delay(250);
      const priming = await events();
      await evaluate("stopEvents.length = 0");
      if (touch) await send("Input.dispatchTouchEvent", {type:"touchStart",touchPoints:[origin]});
      else {
        await mouse("mouseMoved", origin, 0);
        await mouse("mousePressed", origin, 1);
      }
      const pressed = await waitForDown();
      if (!pressed.some(r => r.type === "pointerdown" && r.trusted)) {
        log("press-unobserved", {action, rep, priming, pressed});
        if (touch) await send("Input.dispatchTouchEvent", {type:"touchCancel",touchPoints:[]});
        else await mouse("mouseReleased", origin, 0);
        continue;
      }
      complete[action]++;
      if (action === "release") await mouse("mouseReleased", origin, 0);
      if (action === "cancelDragging") await send("Input.cancelDragging", {});
      if (touch) await send("Input.dispatchTouchEvent", {type:"touchCancel",touchPoints:[]});
      await delay(100);
      const stopped = (await events()).slice(pressed.length);
      await mouse("mouseMoved", next, 0);
      const preNext = (await events()).slice(pressed.length + stopped.length);
      await mouse("mousePressed", next, 1);
      await mouse("mouseReleased", next, 0);
      await delay(100);
      const nextClick = (await events()).slice(pressed.length + stopped.length + preNext.length);
      log("press-cleanup", {action, rep, priming, pressed, stopped, preNext, nextClick});
      if (!touch && action !== "release") await mouse("mouseReleased", origin, 0);
    }
  }
  log("press-complete", complete);
}

export class StrokeGate {
  constructor(deliver, now, maxAge) {
    Object.assign(this, {deliver, now, maxAge, epoch:0, frame:null, pressed:null, running:false});
  }

  resume(frame) {
    assert(!this.running && !this.pressed);
    this.frame = frame;
    this.running = true;
    return {epoch:this.epoch, frame};
  }

  admit(ticket) {
    return this.running && ticket.epoch === this.epoch && ticket.frame === this.frame &&
      this.now() - this.frame.t <= this.maxAge;
  }

  async dispatch(ticket, type, point) {
    if (!this.admit(ticket)) return false;
    if (type === "down") this.pressed = point;
    if (type === "drag") this.pressed = point;
    await this.deliver(type, point);
    if (type === "up" && ticket.epoch === this.epoch) this.pressed = null;
    return true;
  }

  async stop() {
    this.running = false;
    ++this.epoch;
    this.frame = null;
    if (!this.pressed) return;
    await this.deliver("cleanup", this.pressed);
    this.pressed = null;
  }
}

export async function runParkingStop({stage, sample, arm, send, post, score, log, dragData}) {
  const now = () => Number(process.hrtime.bigint()) / 1e6;
  const waitFor = async (check, message) => {
    for (let i=0; i<30; i++) {
      const value = await check(i);
      if (value) return value;
      await delay(100);
    }
    throw Error(message);
  };
  await arm(stage);
  const old = await waitFor(i => sample("stop-"+i), "no fresh stop target");
  const origin = old.point;
  const end = {x:origin.x+75,y:origin.y};
  const dnd = stage==="dnd";
  let captured, cleanupAt, cleanupEnd;
  const gate = new StrokeGate(async (type, {x,y}) => {
    if (type==="cleanup") {
      cleanupAt = now();
      if (captured)
        await send("Input.dispatchDragEvent",{type:"dragCancel",x,y,data:captured});
      await post("mouseReleased",x,y,0);
      if (dnd) await send("Input.setInterceptDrags",{enabled:false});
      cleanupEnd = now();
    } else if (type==="down") await post("mousePressed",x,y,1);
    else if (type==="drag") await post("mouseMoved",x,y,1);
    else await post("mouseReleased",x,y,0);
  }, now, 3000);
  const matching = (since,type,point) => score(since).some(r =>
    r.type===type && (r.kind==="chain-dnd" || Math.abs(r.x-point.x)<2 && Math.abs(r.y-point.y)<2));
  const start = now();
  const ticket = gate.resume(old);
  let pending;
  if (stage!=="decision") {
    if (dnd) await send("Input.setInterceptDrags",{enabled:true});
    await post("mouseMoved",origin.x,origin.y,0,"none");
    await waitFor(() => matching(start,"pointermove",origin),"no stop-target hover");
    assert(await gate.dispatch(ticket,"down",origin),"stop-target press expired");
    await waitFor(() => matching(start,"pointerdown",origin),"no stop-target down");
    if (stage==="delivered" || dnd) {
      pending = gate.dispatch(ticket,"drag",end);
      if (dnd) {
        assert(await pending);
        captured = await waitFor(dragData,"HTML5 DnD was not intercepted");
        await send("Input.dispatchDragEvent",{type:"dragEnter",...end,data:captured});
        await send("Input.dispatchDragEvent",{type:"dragOver",...end,data:captured});
      }
    }
  }
  const stop = now();
  log("chain-stop",{stage,oldImage:old.path,held:!!gate.pressed,intercepted:!!captured});
  await gate.stop();
  if (pending) assert(await pending,"held move never dispatched");
  const rejectedWhileStopped = !await gate.dispatch(ticket,"down",origin);
  if (stage!=="decision")
    await waitFor(() => score(start).some(r => r.type==="pointerup") &&
      (dnd ? score(start).some(r => r.type==="dragend") :
        score(start).some(r => r.type==="lostpointercapture")), "stop did not terminate capture");
  else await delay(150);
  const stopped = score(start);
  const nextSummary = events => ({
    pointer:events.filter(r=>r.kind==="pointer" || r.kind==="chain-dnd").map(r=>[r.type,r.buttons]),
    clicks:events.filter(r=>r.kind==="canvas-click" || r.type==="click").length,
    targetClicks:events.filter(r=>r.kind==="chain-click").map(r=>r.stage),
    drops:events.filter(r=>r.kind==="chain-drop").length,
  });
  const cleanup = nextSummary(stopped);
  log("chain-cleanup",{stage,stop,cleanupAt,cleanupEnd,rejectedWhileStopped,...cleanup});
  assert(rejectedWhileStopped);
  if (stage==="decision") assert.deepEqual(cleanup.pointer,[]);
  if (dnd) assert(!cleanup.drops && !cleanup.clicks,"DnD cleanup committed an effect");
  await arm("resume");
  const fresh = await waitFor(async i => {
    const read = await sample("resume-"+i);
    if (read && read.point.y-origin.y>40) return read;
  },"no newly positioned resume target");
  const resumed = gate.resume(fresh);
  const rejectedAfterResume = !await gate.dispatch(ticket,"down",origin);
  assert(rejectedAfterResume);
  const nextStart = now();
  const {x,y} = fresh.point;
  await post("mouseMoved",x,y,0,"none");
  await waitFor(() => matching(nextStart,"pointermove",fresh.point),"no resume-target hover");
  assert(await gate.dispatch(resumed,"down",fresh.point),"resume press expired");
  await waitFor(() => matching(nextStart,"pointerdown",fresh.point),"no resume-target down");
  assert(await gate.dispatch(resumed,"up",fresh.point),"resume release expired");
  await waitFor(() => score(nextStart).some(r => r.kind==="chain-click" && r.stage==="resume"),"no next-click effect");
  const reflected = await waitFor(i => sample("next-"+i,true),"no next-click proxy reflection");
  const next = nextSummary(score(nextStart));
  assert.equal(next.clicks,1);
  assert.deepEqual(next.targetClicks,["resume"]);
  log("chain-result",{stage,rejectedAfterResume,resumeImage:fresh.path,nextImage:reflected.path,next});
}

export async function runStopTrials({send, capture, reset, score, log}) {
  const now = () => Number(process.hrtime.bigint()) / 1e6;
  const down = {x:140, y:145};
  const move = {x:226, y:162};
  for (const mode of ["stalled", "decision", "delivered", "pressed"]) {
    for (let rep = 1; rep <= 3; rep++) {
      await reset(mode, rep);
      await send("Input.dispatchMouseEvent", {type:"mouseMoved", button:"none", buttons:0,
        modifiers:0, ...down});
      await delay(100);
      const initial = await capture(mode, rep, "before");
      const start = now();
      const delivered = [];
      let deferredAck;
      const deliver = (type, point) => {
        const press = type === "down";
        const drag = type === "drag";
        delivered.push({type, t:now()});
        log("input-sent", {mode, rep, type});
        const receipt = send("Input.dispatchMouseEvent", {
          type: press ? "mousePressed" : drag ? "mouseMoved" : "mouseReleased",
          button: "left", buttons: press || drag ? 1 : 0, modifiers:0,
          ...(drag ? {} : {clickCount:1}), ...point,
        }).then(() => log("wire-ack", {mode, rep, type}));
        if (mode !== "delivered" || !drag) return receipt;
        return receipt.then(() => new Promise(resolve => { deferredAck = resolve; }));
      };
      const gate = new StrokeGate(deliver, now, 300);
      const ticket = gate.resume(initial);
      let pending, pressObserved;
      if (mode === "stalled") {
        await delay(325);
        assert.equal(gate.admit(ticket), false);
        assert.equal(await gate.dispatch(ticket, "down", down), false);
      } else if (mode === "pressed" || mode === "delivered") {
        assert(await gate.dispatch(ticket, "down", down));
        if (mode === "delivered") pending = gate.dispatch(ticket, "drag", move);
        else {
          for (let i = 0; i < 15 && !score(start, now()).some(r => r.type === "pointerdown"); i++)
            await delay(20);
          pressObserved = score(start, now()).some(r => r.type === "pointerdown");
        }
      }
      const stop = now();
      log("stop", {mode, rep, held: !!gate.pressed});
      await gate.stop();
      if (pending) {
        assert(deferredAck, "held acknowledgement did not reach the application boundary");
        deferredAck();
        await pending;
      }
      assert.equal(gate.admit(ticket), false);
      const fresh = await capture(mode, rep, "resume");
      const resumed = gate.resume(fresh);
      assert(gate.admit(resumed));
      assert.equal(await gate.dispatch(ticket, "down", down), false);
      await delay(150);
      const observed = score(start, now());
      const path = observed.filter(r => r.kind === "pointer").map(r => [r.type,r.buttons]);
      const click = observed.some(r => r.kind === "canvas-click");
      const after = delivered.filter(r => r.t >= stop).map(r => r.type);
      const expected = mode === "delivered" ? ["down","drag","cleanup"] : mode === "pressed" ? ["down","cleanup"] : [];
      log("stop-result", {mode, rep, after, path, click, pressObserved, oldBlocked:true});
      if (mode === "pressed") assert(pressObserved, "press not independently observed before stop");
      assert.deepEqual(delivered.map(r => r.type), expected);
      assert.equal(path.filter(([type]) => type === "pointerdown").length, expected.length ? 1 : 0);
      assert.equal(path.filter(([type]) => type === "pointerup").length, expected.length ? 1 : 0);
    }
  }
}
