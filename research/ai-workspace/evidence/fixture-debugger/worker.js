let run;

async function report(origin, row) {
  await fetch(origin + "/debugger-result", {method: "POST", body: JSON.stringify(row)});
}

async function operate(tab, origin, signal) {
  const target = {tabId: tab.id};
  const send = (method, params = {}) => chrome.debugger.sendCommand(target, method, params);
  let attached = false;
  let backgroundTab;
  let frames = [];
  const onEvent = (source, method, params) => {
    if (source.tabId !== tab.id || method !== "Page.screencastFrame") return;
    send("Page.screencastFrameAck", {sessionId: params.sessionId}).catch(() => {});
    if (frames.length < 120) frames.push(params.data);
  };
  chrome.debugger.onEvent.addListener(onEvent);
  const operations = {
    attach: async () => { await chrome.debugger.attach(target, "1.3"); attached = true; },
    detach: async () => { await chrome.debugger.detach(target); attached = false; },
    click: async () => {
      await mouse("mousePressed", 65, 46, 1);
      await mouse("mouseReleased", 65, 46, 0);
    },
    canvas: async () => {
      await mouse("mousePressed", 30, 140, 1);
      await mouse("mouseMoved", 70, 145, 1);
      await mouse("mouseMoved", 90, 160, 1);
      await mouse("mouseReleased", 90, 160, 0);
    },
    keys: async () => {
      await mouse("mousePressed", 70, 86, 1);
      await mouse("mouseReleased", 70, 86, 0);
      await send("Input.dispatchKeyEvent", {type:"keyDown", key:"x", code:"KeyX", text:"x", windowsVirtualKeyCode:88});
      await send("Input.dispatchKeyEvent", {type:"keyUp", key:"x", code:"KeyX", windowsVirtualKeyCode:88});
      await send("Input.insertText", {text:"日本語"});
    },
    focus: () => send("Emulation.setFocusEmulationEnabled", {enabled:true}),
    resetFocus: () => send("Emulation.setFocusEmulationEnabled", {enabled:false}),
    navigate: () => send("Page.navigate", {url:origin + "/trial?role=B&navigated=1"}),
    tab: () => create(false),
    window: () => create(true),
    extensionTab: async () => {
      backgroundTab = await chrome.tabs.create({windowId:tab.windowId, active:false, url:origin + "/trial?role=T"});
      const windows = await chrome.windows.getAll({populate:true});
      return {requested:tab.windowId, created:backgroundTab.id,
        windows:windows.map(w => ({id:w.id, focused:w.focused,
          tabs:w.tabs.map(t=>({id:t.id, active:t.active}))}))};
    },
    tabInput: async () => {
      if (!backgroundTab) throw new Error("No fixture tab created");
      const child = {tabId:backgroundTab.id};
      await chrome.debugger.attach(child, "1.3");
      try {
        const result = await chrome.debugger.sendCommand(child, "Runtime.evaluate", {
          expression:`(() => {
            if (location.href !== ${JSON.stringify(origin + "/trial?role=T")}) return false;
            const input = document.querySelector("#entry");
            if (!input) return false;
            input.focus();
            return document.activeElement === input;
          })()`, returnByValue:true
        });
        if (!result.result.value) throw new Error("Fixture tab not ready");
        await chrome.debugger.sendCommand(child, "Input.insertText", {text:"日本語"});
      } finally {
        await chrome.debugger.detach(child);
      }
    },
    minimizedWindow: () => createWindow({state:"minimized"}, "M"),
    unfocusedWindow: () => createWindow({focused:false}, "F"),
    capture: async () => {
      frames = [];
      await send("Page.startScreencast", {format:"png", maxWidth:420, maxHeight:310});
      try { await new Promise(resolve => setTimeout(resolve, 2600)); }
      finally { await send("Page.stopScreencast"); }
      return {frames:frames.length, distinct:new Set(frames).size};
    }
  };
  const mouse = (type, x, y, buttons) => send("Input.dispatchMouseEvent", {
    type, x, y, button:type === "mouseMoved" ? "none" : "left", buttons, clickCount:1
  });
  const create = newWindow => send("Target.createTarget", {
    url:origin + "/trial?role=C", newWindow, background:true
  });
  const createWindow = async (options, role) => {
    const {id, state, focused, left, top, width, height} = await chrome.windows.create({
      ...options, url:origin + "/trial?role=" + role
    });
    return {id, state, focused, left, top, width, height};
  };
  try {
    await report(origin, {stage:"ready"});
    for (let i = 0; i < 45 && !signal.aborted; i++) {
      const response = await fetch(origin + "/debugger-next", {signal});
      const op = await response.text();
      if (op === "stop") break;
      if (!Object.hasOwn(operations, op)) continue;
      if (!attached && !["attach", "extensionTab", "tabInput", "minimizedWindow", "unfocusedWindow"].includes(op)) continue;
      try { await report(origin, {op, value:await operations[op]() ?? null}); }
      catch (error) { await report(origin, {op, error:String(error)}); }
    }
  } finally {
    chrome.debugger.onEvent.removeListener(onEvent);
    if (attached) await chrome.debugger.detach(target).catch(() => {});
  }
}

chrome.action.onClicked.addListener(tab => {
  if (run) { run.abort(); return; }
  const url = new URL(tab.url ?? "about:blank");
  if (url.protocol !== "http:" || url.hostname !== "127.0.0.1" ||
      url.pathname !== "/trial" || url.searchParams.get("role") !== "B") return;
  run = new AbortController();
  operate(tab, url.origin, run.signal).catch(console.error).finally(() => { run = null; });
});
