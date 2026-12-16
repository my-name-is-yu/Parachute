import assert from "node:assert/strict";
import {setTimeout as delay} from "node:timers/promises";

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
