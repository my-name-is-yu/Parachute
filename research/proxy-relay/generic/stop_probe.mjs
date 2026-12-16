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

class StrokeGate {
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
