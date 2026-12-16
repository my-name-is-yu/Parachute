const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {test} = require("node:test");
const vm = require("node:vm");

const worker = fs.readFileSync(path.resolve(__dirname, "../../../ChromeEngine/worker.js"), "utf8");
const transplant = fs.readFileSync(path.resolve(__dirname, "../../../ChromeEngine/transplant.js"), "utf8");

test("transplants the selected window's tabs in order and repairs every tab's scroll", async () => {
  const makeTab = (id, active) => ({id, active, status:"complete", url:"https://example.test/" + id});
  const tabs = [makeTab(10, false), makeTab(11, true), makeTab(12, false)];
  const source = {id:1, type:"normal", state:"normal", left:50, top:60, width:640, height:540, tabs};
  const destination = {...source, id:2, left:-1268, top:44, focused:false, tabs:[{id:99}]};
  const offsets = new Map([[10,[2,165]], [11,[0,243]], [12,[0,380]]]);
  const calls = [];
  let moved = false;
  const state = new Map(offsets);
  const chrome = {
    windows:{
      getAll:async () => [source],
      get:async id => id === 1 ? source : {...destination, tabs:moved ? tabs : destination.tabs},
      create:async options => { calls.push(["create", options.focused, options.url]); return destination; }
    },
    tabs:{
      move:async (ids, options) => {
        moved = true;
        calls.push(["move", [...ids], options.windowId, options.index]);
        for (const id of ids) state.set(id, [0,0]);
      },
      remove:async id => calls.push(["remove", id]),
      get:async () => ({active:false}),
      update:async id => calls.push(["active", id])
    },
    debugger:{
      attach:async () => {},
      detach:async ({tabId}) => calls.push(["detach", tabId]),
      sendCommand:async ({tabId}, method, {expression}) => {
        assert.equal(method, "Runtime.evaluate");
        if (expression !== "[scrollX, scrollY]") {
          const [, x, y] = expression.match(/left:(\d+),top:(\d+)/);
          state.set(tabId, [Number(x), Number(y)]);
        }
        return {result:{value:state.get(tabId)}};
      }
    }
  };
  const run = vm.runInNewContext(transplant + "\ntransplantTabs", {
    chrome, usableWindow:() => true, webURL:() => true
  });
  const job = {id:"job", source:[50,60,640,540], destination:[-1268,44,640,540]};
  assert.equal((await run({...job, chromeWindow:7}, () => true)).safe, true);
  assert.deepEqual(calls, []);
  const result = await run({...job, chromeWindow:1}, () => true);
  assert.equal(result.chromeWindow, 2);
  assert.equal(result.repaired, true);
  assert.deepEqual(state, offsets);
  assert.deepEqual(calls, [
    ["create",false,"about:blank"], ["move",[10,11,12],2,-1], ["remove",99],
    ["active",11], ["detach",10], ["detach",11], ["detach",12]
  ]);
});

test("after an intact-source move rejection removes only the unused placeholder", async () => {
  const original = {id:1, type:"normal", state:"normal", left:50, top:60, width:640, height:540,
    tabs:[{id:10, active:true, status:"complete", url:"https://example.test/"}]};
  const blank = {id:99, url:"about:blank"};
  const destination = {...original, id:2, focused:false, left:-1268, top:44, tabs:[blank]};
  const job = {id:"job", source:[50,60,640,540], destination:[-1268,44,640,540]};
  const removed = [];
  let source = original;
  let target = destination;
  let reject;
  const chrome = {
    windows:{getAll:async () => [original], get:async id => id === 1 ? source : target,
      create:async () => destination},
    tabs:{move:async () => { reject(); throw new Error("Move rejected"); },
      remove:async id => removed.push(id)},
    debugger:{attach:async () => {}, detach:async () => {},
      sendCommand:async () => ({result:{value:[0,165]}})}
  };
  const run = vm.runInNewContext(transplant + "\ntransplantTabs", {
    chrome, usableWindow:() => true, webURL:() => true
  });
  reject = () => {};
  assert.equal((await run(job, () => true)).safe, true);
  assert.deepEqual(removed, [99]);
  reject = () => { target = {...destination, tabs:[blank, {id:101, url:"https://new.example/"}]}; };
  assert.equal((await run(job, () => true)).safe, true);
  assert.deepEqual(removed, [99]);
  reject = () => { source = {...original, tabs:[]}; };
  assert.equal((await run(job, () => true)).safe, false);
  assert.deepEqual(removed, [99]);
});

for (const fault of ["partial", "closed", "worker", "quit", "unsafe"]) {
  test(`recovers ${fault} only into an authorized unfocused virtual frame`, async () => {
    const tabs = [0, 1, 2].map(i => ({id:10+i, url:`https://example.test/${i}`,
      status:"complete", active:i === 1}));
    const source = {id:1, type:"normal", state:"normal", left:50, top:60, width:640, height:540,
      focused:true, tabs:tabs.map(tab => ({...tab}))};
    const placeholder = {id:99, url:"about:blank", active:true};
    const destination = {...source, id:2, left:-1268, top:44, focused:false, tabs:[placeholder]};
    const windows = new Map([[1,source], [2,destination]]);
    const scroll = new Map(tabs.map((tab,i) => [tab.id, [0,165+i]]));
    const job = {id:"job", source:[50,60,640,540], destination:[-1268,44,640,540],
      recovery:[-1268,44,640,540]};
    const find = id => [...windows.values()].find(window => window.tabs.some(tab => tab.id === id));
    const snapshot = window => window && {...window, tabs:window.tabs.map(tab => ({...tab}))};
    let nextId = 100;
    let authorized = false;
    let epoch = "original";
    let checkpoint;
    const detach = [];
    const mutations = [];
    const chrome = {
      windows:{
        getAll:async () => [...windows.values()].map(snapshot),
        get:async id => snapshot(windows.get(id)),
        create:async () => {
          windows.set(2, destination);
          destination.tabs = [placeholder];
          return snapshot(destination);
        }
      },
      tabs:{
        get:async id => find(id)?.tabs.find(tab => tab.id === id),
        move:async (value, {windowId}) => {
          assert.equal(authorized, true);
          assert.equal(windowId, 2);
          for (const id of Array.isArray(value) ? value.slice(0,1) : [value]) {
            const owner = find(id);
            const [tab] = owner.tabs.splice(owner.tabs.findIndex(tab => tab.id === id), 1);
            destination.tabs.push(tab);
            mutations.push(["move", id]);
            if (!owner.tabs.length) windows.delete(owner.id);
          }
          if (Array.isArray(value)) {
            authorized = false;
            if (fault === "closed") windows.delete(2);
            if (fault === "unsafe") destination.focused = true;
            throw new Error("Injected after first move");
          }
        },
        create:async ({windowId, url, active}) => {
          assert.equal(authorized, true);
          assert.equal(windowId, 2);
          assert.equal(active, false);
          mutations.push(["create", url]);
          const tab = {id:nextId++, url, active, status:"complete"};
          destination.tabs.push(tab);
          return tab;
        },
        update:async id => { for (const tab of destination.tabs) tab.active = tab.id === id; },
        remove:async id => { destination.tabs = destination.tabs.filter(tab => tab.id !== id); }
      },
      debugger:{
        attach:async () => {},
        detach:async ({tabId}) => detach.push(tabId),
        sendCommand:async ({tabId}, method, {expression}) => {
          assert.equal(method, "Runtime.evaluate");
          if (expression !== "[scrollX, scrollY]") {
            const [,x,y] = expression.match(/left:(\d+),top:(\d+)/);
            scroll.set(tabId, [Number(x),Number(y)]);
          }
          return {result:{value:scroll.get(tabId)}};
        }
      }
    };
    const run = vm.runInNewContext(transplant + "\ntransplantTabs", {
      chrome, usableWindow:window => !!window, webURL:() => true, setTimeout:(fn) => fn()
    });
    const change = async request => {
      if (request.checkpoint) {
        checkpoint = request.checkpoint;
        assert.equal(mutations.length, 0);
      } else if (request.verify && !destination.focused) authorized = true;
      else throw new Error("Recovery not authorized");
    };
    if (["worker","quit"].includes(fault)) {
      checkpoint = {epoch, tabs, active:1, offsets:[...scroll.values()], placeholder:99};
      destination.tabs.push(source.tabs.shift());
      if (fault === "quit") { windows.clear(); epoch = "restarted"; }
      job.checkpoint = checkpoint;
    } else windows.delete(2);
    const result = await run(job, () => true, change, async () => epoch);
    if (fault === "unsafe") {
      assert.equal(result.safe, false);
      assert.deepEqual(mutations, [["move",10]]);
      return;
    }
    assert.equal(result.recovered, true, result.error);
    assert.equal(result.degraded, ["closed","quit"].includes(fault));
    assert.equal(result.repaired, true);
    assert.deepEqual(destination.tabs.map(tab => tab.url), tabs.map(tab => tab.url));
    assert.deepEqual(destination.tabs.map(tab => tab.active), [false,true,false]);
    assert.deepEqual(destination.tabs.map(tab => scroll.get(tab.id)), [[0,165],[0,166],[0,167]]);
    if (fault !== "quit") assert.deepEqual(destination.tabs.slice(1).map(tab => tab.id), [11,12]);
    assert.equal(mutations.filter(([kind]) => kind === "create").length,
      fault === "closed" ? 1 : fault === "quit" ? 3 : 0);
  });
}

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
    crypto:require("node:crypto").webcrypto,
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
