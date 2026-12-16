const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {test} = require("node:test");
const vm = require("node:vm");

const worker = fs.readFileSync(path.resolve(__dirname, "../../../ChromeEngine/worker.js"), "utf8");

test("dispatches separately to parked windows and detaches only the removed target", async () => {
  const targets = [1, 2, 3].map(window => ({
    window, registration:"registration-" + window, canBind:true, bounds:[-1280 + window * 32, 44, 640, 540]
  }));
  const windows = targets.map(({window, bounds:[left, top, width, height]}) => ({
    id:window + 10, state:"normal", left, top, width, height,
    tabs:[{id:window + 20, active:true, url:"https://example.test/"}]
  }));
  const detached = [];
  const registered = new Set();
  const requests = [];
  const dispatches = [];
  const operations = [];
  let nextPoll;
  let configure;
  let pollError;
  let releaseFirst;
  const firstCommand = new Promise(resolve => { releaseFirst = resolve; });
  let reply = {targets, generation:"fixture", commands:targets.map(({window}) => ({
    id:"down-" + window, event:{window, type:"down", x:30, y:45}
  }))};
  vm.runInNewContext(worker, {
    URL, AbortSignal:{timeout:() => ({reason:pollError})},
    importScripts() {},
    registerWorkspace(id) { registered.add(id); },
    unregisterWorkspace(id) { registered.delete(id); },
    fetch:async (_, options) => {
      requests.push(JSON.parse(options.body));
      if (pollError) throw pollError;
      return {ok:true, json:async () => reply};
    },
    setTimeout(callback) { nextPoll = callback; },
    clearTimeout() {},
    chrome:{
      runtime:{
        getURL:resource => resource,
        onMessage:{addListener(callback) { configure = callback; }}
      },
      action:{onClicked:{addListener() {}}},
      windows:{getAll:async () => windows, get:async id => windows.find(window => window.id === id)},
      tabs:{sendMessage:async () => {}},
      debugger:{
        onDetach:{addListener() {}},
        attach:async ({tabId}) => operations.push(tabId),
        detach:async ({tabId}) => detached.push(tabId),
        sendCommand:async ({tabId}, method, params) => {
          dispatches.push([tabId, method, params.type, params.buttons]);
          if (tabId === 21 && params.type === "mousePressed") await firstCommand;
        }
      }
    }
  });
  const configureRelay = message => new Promise(resolve => configure(message, {url:"options.html"}, resolve));
  const paired = configureRelay({pairing:"http://127.0.0.1:1234 " + "0".repeat(72)});
  await new Promise(setImmediate);
  assert.deepEqual(operations, [21, 22, 23]);
  assert.deepEqual(dispatches, [21, 22, 23].map(id => [id, "Input.dispatchMouseEvent", "mousePressed", 1]));
  releaseFirst();
  assert.deepEqual(Object.keys(await paired), []);
  const drifted = {...targets[1], canBind:false, bounds:[windows[1].left + 16, windows[1].top + 72, 640, 540]};
  const lookalike = {...windows[1], id:99, left:drifted.bounds[0], top:drifted.bounds[1],
    tabs:[{id:100, active:true, url:"https://example.test/"}]};
  windows.push(lookalike);
  reply = {targets:[drifted, targets[2]], generation:"fixture", commands:[
    {id:"up-2", event:{window:2, type:"up", x:35, y:45}},
    {id:"wrong", event:{window:1, type:"text", text:"wrong recipient"}}
  ]};
  const recover = nextPoll;
  nextPoll = undefined;
  pollError = new DOMException("signal timed out", "TimeoutError");
  await recover();
  assert.deepEqual(detached, []);
  assert.deepEqual([...registered], [11, 12, 13]);
  assert.equal(typeof nextPoll, "function");
  pollError = undefined;
  await nextPoll();
  assert.deepEqual(detached, [21]);
  assert.deepEqual([...registered], [12, 13]);
  assert.deepEqual(dispatches.at(-1), [22, "Input.dispatchMouseEvent", "mouseReleased", 0]);
  assert.deepEqual(requests.at(-1).results.map(result => result.id), ["down-1", "down-2", "down-3"]);
  reply.commands = [];
  await nextPoll();
  assert.deepEqual(requests.at(-1).results.map(result => [result.id, result.ok]), [["up-2", true], ["wrong", false]]);
  windows.splice(1, 1);
  reply.targets = [{...drifted, canBind:true}, targets[2]];
  reply.commands = [{id:"closed", event:{window:2, type:"text", text:"wrong recipient"}}];
  await nextPoll();
  assert.deepEqual(operations, [21, 22, 23]);
  assert.deepEqual(detached, [21, 22]);
  reply.commands = [];
  await nextPoll();
  assert.deepEqual(requests.at(-1).results.map(result => [result.id, result.ok]), [["closed", false]]);
  await configureRelay({stop:true});
  assert.deepEqual(detached, [21, 22, 23]);
  assert.equal(registered.size, 0);
});
