importScripts("workspace-router.js");

let session;

function webURL(value) {
  const url = URL.parse(value);
  return !!url && ["http:", "https:"].includes(url.protocol) && !url.username && !url.password;
}

function matches(window, bounds) {
  return !["minimized", "fullscreen"].includes(window.state) &&
    [window.left, window.top, window.width, window.height].every((value, i) => Math.abs(value - bounds[i]) <= 2);
}

async function release(current) {
  if (current.windowId !== undefined) unregisterWorkspace(current.windowId);
  current.windowId = undefined;
  const tabId = current.tabId;
  current.tabId = undefined;
  if (tabId !== undefined) await chrome.debugger.detach({tabId}).catch(() => {});
  current.pressed = false;
}

async function relay(owner, current, box, event) {
  if (!current || owner !== session)
    throw new Error("No matching parked Chrome window");
  const window = await chrome.windows.get(current.windowId, {populate:true});
  const tab = window.tabs.find(tab => tab.active);
  if (!tab || !matches(window, box.bounds) || !webURL(tab.url) || owner !== session)
    throw new Error("Parked web tab unavailable");
  if (current.tabId !== tab.id) {
    const previous = current.tabId;
    current.tabId = undefined;
    if (previous !== undefined) await chrome.debugger.detach({tabId:previous}).catch(() => {});
    current.pressed = false;
    await chrome.debugger.attach({tabId:tab.id}, "1.3");
    if (owner !== session) {
      await chrome.debugger.detach({tabId:tab.id}).catch(() => {});
      throw new Error("Relay stopped");
    }
    current.tabId = tab.id;
  }
  const send = (method, params = {}) => {
    if (owner !== session) throw new Error("Relay stopped");
    return chrome.debugger.sendCommand({tabId:tab.id}, method, params);
  };
  switch (event.type) {
    case "inspect": {
      const {result} = await send("Runtime.evaluate", {
        expression:"({title:document.title.slice(0,512), w:innerWidth, h:innerHeight, y:scrollY})", returnByValue:true
      });
      return result.value;
    }
    case "navigate":
      if (!webURL(event.url)) throw new Error("Only HTTP(S) navigation is supported");
      return send("Page.navigate", {url:event.url}).then(({errorText}) => {
        if (errorText) throw new Error("Navigation failed");
      });
    case "back":
    case "forward": {
      const {entries, currentIndex} = await send("Page.getNavigationHistory");
      const entry = entries[currentIndex + (event.type === "back" ? -1 : 1)];
      if (!entry || !webURL(entry.url)) throw new Error("No web history entry");
      await send("Page.navigateToHistoryEntry", {entryId:entry.id});
      return;
    }
    case "text": await send("Input.insertText", {text:event.text}); return;
    case "enter": {
      const key = {key:"Enter", code:"Enter", windowsVirtualKeyCode:13};
      await send("Input.dispatchKeyEvent", {type:"keyDown", text:"\r", ...key});
      await send("Input.dispatchKeyEvent", {type:"keyUp", ...key});
      return;
    }
    case "scroll": {
      const {x, y, deltaX, deltaY} = event;
      await send("Input.dispatchMouseEvent", {type:"mouseWheel", x, y, deltaX, deltaY});
      return;
    }
    case "down":
    case "drag":
    case "up": {
      if (current.pressed === (event.type === "down")) throw new Error("Unbalanced pointer event");
      const {x, y} = event;
      const type = {down:"mousePressed", drag:"mouseMoved", up:"mouseReleased"}[event.type];
      const pressed = event.type !== "up";
      await send("Input.dispatchMouseEvent", {
        type, x, y, buttons:pressed ? 1 : 0, button:event.type === "drag" ? "none" : "left", clickCount:1
      });
      current.pressed = pressed;
      return;
    }
    default: throw new Error("Unsupported relay event");
  }
}

async function poll(current) {
  try {
    const response = await fetch(current.url + "/poll", {
      method:"POST", headers:{Authorization:"Bearer " + current.token},
      body:JSON.stringify({generation:current.generation, results:current.results}),
      signal:AbortSignal.timeout(1000), redirect:"error", cache:"no-store"
    });
    if (!response.ok) throw new Error("Pairing rejected");
    const {targets, generation, commands} = await response.json();
    if (current !== session) return;
    let windows = [];
    if (targets.length) {
      windows = await chrome.windows.getAll({populate:true});
    } else if (!current.lastIdleWake || Date.now() - current.lastIdleWake >= 20_000) {
      await chrome.runtime.getPlatformInfo();
      current.lastIdleWake = Date.now();
    }
    if (current !== session) return;
    const matchesByTarget = targets.map(box => windows.filter(window => matches(window, box.bounds)));
    const unique = new Map(targets.flatMap((box, i) => {
      const [window] = matchesByTarget[i];
      return matchesByTarget[i].length === 1 &&
        matchesByTarget.filter(items => items.includes(window)).length === 1 ? [[box.window, window]] : [];
    }));
    for (const [id, state] of current.windows) {
      if (unique.get(id)?.id === state.windowId) continue;
      current.windows.delete(id);
      await release(state);
    }
    if (current !== session) return;
    for (const [id, window] of unique) {
      if (current.windows.has(id)) continue;
      current.windows.set(id, {windowId:window.id, pressed:false});
      registerWorkspace(window.id, null, webURL);
      for (const tab of window.tabs) chrome.tabs.sendMessage(tab.id, "parachute-workspace:reconnect").catch(() => {});
    }
    const byId = new Map(targets.map(box => [box.window, box]));
    current.generation = generation;
    current.results = await Promise.all(commands.map(async ({id, event}) => {
      try {
        const value = await relay(current, current.windows.get(event.window), byId.get(event.window), event);
        return {id, ok:true, value:value ?? null};
      } catch (error) {
        return {id, ok:false, error:String(error).slice(0, 1024)};
      }
    }));
    if (current === session) current.timer = setTimeout(() => runPoll(current), targets.length ? 120 : 500);
  } catch (error) {
    if (current === session) session = undefined;
    await stop(current);
    throw error;
  }
}

function runPoll(current) {
  return poll(current).catch(() => {});
}

async function stop(current) {
  clearTimeout(current.timer);
  const windows = [...current.windows.values()];
  current.windows.clear();
  await Promise.all(windows.map(release));
}

async function configure(message) {
  const previous = session;
  session = undefined;
  if (previous) await stop(previous);
  if (message.stop) return {};
  const parsed = /^(http:\/\/127\.0\.0\.1:[1-9]\d{0,4}) ([A-Fa-f\d-]{72})$/.exec(message.pairing);
  if (!parsed || !URL.parse(parsed[1])) return {error:"Invalid Parachute pairing."};
  const current = {url:parsed[1], token:parsed[2], windows:new Map()};
  session = current;
  try { await poll(current); return {}; }
  catch { return {error:"Pairing failed or Parachute is stopped."}; }
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.url !== chrome.runtime.getURL("options.html")) return;
  configure(message).then(reply, () => reply({error:"Could not configure the relay."}));
  return true;
});
chrome.action.onClicked.addListener(() => chrome.runtime.openOptionsPage());
chrome.debugger.onDetach.addListener(({tabId}, reason) => {
  if (!session) return;
  const state = [...session.windows.values()].find(window => window.tabId === tabId);
  if (!state) return;
  state.tabId = undefined;
  state.pressed = false;
  if (reason !== "canceled_by_user") return;
  const current = session;
  session = undefined;
  stop(current).catch(() => {});
});
