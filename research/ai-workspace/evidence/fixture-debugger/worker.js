importScripts("document-hooks.js");
importScripts("workspace-router.js");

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
  let dialogMode;
  let spawnMode;
  let hookScript;
  let interceptedTab;
  let routeMode;
  let downloadUiDisabled = false;
  let fixtureDownload;
  let chooserNode;
  const aiDownloads = new Set();
  const pendingDownloads = new Map();
  let downloadUpdates = Promise.resolve();
  const updateDownloads = work => {
    const update = downloadUpdates.then(work);
    downloadUpdates = update.catch(console.error);
    return update;
  };
  const spawnURL = origin + "/trial?role=N";
  const downloadURL = origin + "/fixture-download";
  const windowBounds = {left:-1170, top:135, width:640, height:540};
  const routeHook = async ({payload, executionContextId}) => {
    if (signal.aborted) return;
    if (payload === "beforeunload-blocked") {
      await report(origin, {event:payload});
      return;
    }
    const mode = routeMode;
    if (!mode || !["blank", "open"].includes(payload)) return;
    const {result} = await send("Runtime.evaluate", {
      expression:"location.href", contextId:executionContextId, returnByValue:true
    });
    if (result.value !== tab.url || signal.aborted) return;
    const home = await chrome.tabs.get(tab.id);
    if (home.windowId !== tab.windowId || signal.aborted) return;
    const created = mode === "window"
      ? await createWindow({focused:false, ...windowBounds}, "N")
      : await chrome.tabs.create({windowId:tab.windowId, active:false, url:spawnURL});
    if (mode === "tab") interceptedTab = created.id;
    await report(origin, {event:"preRouted", source:payload, route:mode,
      id:created.id, windowId:created.windowId ?? created.id, active:created.active ?? created.focused});
  };
  const onEvent = (source, method, params) => {
    if (source.tabId !== tab.id) return;
    if (method === "Runtime.bindingCalled" && params.name === "fixtureRoute") {
      routeHook(params).catch(error => report(origin, {event:"hookError", error:String(error)}));
    } else if (method === "Page.screencastFrame") {
      send("Page.screencastFrameAck", {sessionId:params.sessionId}).catch(() => {});
      if (frames.length < 120) frames.push(params.data);
    } else if (["Page.javascriptDialogOpening", "Page.javascriptDialogClosed", "Page.fileChooserOpened"].includes(method)) {
      if (method === "Page.fileChooserOpened") chooserNode = params.backendNodeId;
      report(origin, {event:method, params}).catch(console.error);
      if (method === "Page.javascriptDialogOpening" && dialogMode === "managed") {
        handleDialog().catch(console.error);
      }
    }
  };
  const handleDialog = async () => {
    await send("Page.handleJavaScriptDialog", {accept:false});
    await report(origin, {event:"handledDialog"});
  };
  const onWindow = w => {
    if (spawnMode) report(origin, {event:"windowCreated", id:w.id, type:w.type}).catch(console.error);
  };
  const onTab = async t => {
    const mode = spawnMode;
    if (!mode || (t.pendingUrl !== spawnURL && t.url !== spawnURL && t.openerTabId !== tab.id)) return;
    const reported = report(origin, {event:"tabCreated", id:t.id, windowId:t.windowId, active:t.active, mode});
    try {
      if (mode === "blank" && t.windowId !== tab.windowId) {
        await chrome.tabs.move(t.id, {windowId:tab.windowId, index:-1});
      } else if (mode === "popup" && t.windowId !== tab.windowId) {
        await chrome.windows.update(t.windowId, {left:windowBounds.left, top:windowBounds.top});
      }
      const [routed] = await Promise.all([chrome.tabs.get(t.id), reported]);
      await report(origin, {event:"tabRouted", id:t.id, windowId:routed.windowId, active:routed.active});
    } catch (error) {
      await report(origin, {event:"routeError", error:String(error)});
    }
  };
  chrome.debugger.onEvent.addListener(onEvent);
  chrome.tabs.onCreated.addListener(onTab);
  chrome.windows.onCreated.addListener(onWindow);
  const removeHooks = async () => {
    routeMode = null;
    if (!hookScript) return;
    await send("Page.removeScriptToEvaluateOnNewDocument", {identifier:hookScript});
    hookScript = null;
    await send("Runtime.evaluate", {expression:"window.fixtureRestoreHooks?.()"});
    await send("Runtime.removeBinding", {name:"fixtureRoute"});
  };
  const operations = {
    attach: async () => { await chrome.debugger.attach(target, "1.3"); attached = true; },
    registerWorkspace: () => registerWorkspace(tab.windowId, origin),
    workspaceTabs: async () => (await chrome.tabs.query({windowId:tab.windowId})).map(
      ({id, active, url, title}) => ({id, active, url, title})),
    workspaceState: async () => {
      const {result} = await send("Runtime.evaluate", {
        expression:"({url:location.href,title:document.title,y:scrollY,w:innerWidth,h:innerHeight, entry:document.activeElement?.value})",
        returnByValue:true
      });
      return result.value;
    },
    detach: async () => {
      unregisterWorkspace(tab.windowId);
      try { await removeHooks(); }
      finally { await chrome.debugger.detach(target); attached = false; }
    },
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
    boundedWindow: () => createWindow({focused:false, ...windowBounds}, "F"),
    anchorWindow: () => createWindow({focused:false, ...windowBounds}, "H"),
    spawnBlank: () => spawn("blank"),
    spawnPopup: () => spawn("popup"),
    installHooks: async () => {
      if (hookScript) throw new Error("Hooks already installed");
      await send("Page.enable");
      await send("Runtime.enable");
      await send("Runtime.addBinding", {name:"fixtureRoute"});
      const {identifier} = await send("Page.addScriptToEvaluateOnNewDocument", {
        source:`(${fixtureHooks})(${JSON.stringify(tab.url)}, ${JSON.stringify(spawnURL)})`
      });
      hookScript = identifier;
      return send("Page.navigate", {url:tab.url});
    },
    inspectHooks: async () => {
      const {result} = await send("Runtime.evaluate", {
        expression:"[location.href, typeof window.fixtureDocumentPolicy, typeof window.fixtureRoute]",
        returnByValue:true
      });
      return {armed:tab.url, page:result.value};
    },
    hookTab: () => { routeMode = "tab"; },
    hookWindow: () => { routeMode = "window"; },
    hookBlank: () => clickElement("blank"),
    hookOpen: () => clickElement("popup"),
    activateRouted: async () => {
      const child = await chrome.tabs.get(interceptedTab);
      if (child.windowId !== tab.windowId || child.url !== spawnURL) throw new Error("No routed fixture tab");
      const {id, windowId, active} = await chrome.tabs.update(child.id, {active:true});
      return {id, windowId, active};
    },
    activateB: async () => {
      const {id, windowId, active} = await chrome.tabs.update(tab.id, {active:true});
      return {id, windowId, active};
    },
    neutralizeUnload: () => send("Runtime.evaluate", {expression:"window.fixtureDocumentPolicy(true)"}),
    cleanupSpawn: async () => {
      spawnMode = null;
      const tabs = await chrome.tabs.query({url:[spawnURL, origin + "/trial?role=F"]});
      if (tabs.length) await chrome.tabs.remove(tabs.map(t => t.id));
    },
    dialogNative: async () => {
      dialogMode = "native";
      await send("Page.disable");
    },
    dialogManaged: async () => {
      dialogMode = "managed";
      await send("Page.enable");
    },
    handleDialog,
    alert: () => startDialog("alertButton"),
    confirm: () => startDialog("confirmButton"),
    beforeunload: () => startDialog("leave"),
    openFile: () => startDialog("openFile"),
    savePanel: () => startDialog("save"),
    download: () => clickElement("download"),
    interceptChooser: () => {
      chooserNode = undefined;
      return send("Page.setInterceptFileChooserDialog", {enabled:true});
    },
    nativeChooser: () => send("Page.setInterceptFileChooserDialog", {enabled:false}),
    denyDownload: () => send("Browser.setDownloadBehavior", {behavior:"deny"}),
    apiDownload: async () => {
      fixtureDownload = await chrome.downloads.download({url:downloadURL,
        filename:"parachute-fixture/extension-download.txt", conflictAction:"uniquify", saveAs:false});
      return fixtureDownload;
    },
    setFixtureFile: async () => {
      const backendNodeId = chooserNode;
      if (!backendNodeId || fixtureDownload === undefined) throw new Error("No intercepted chooser or fixture download");
      const [item] = await chrome.downloads.search({id:fixtureDownload, state:"complete", exists:true});
      if (item?.url !== downloadURL) throw new Error("Fixture download is not available");
      const {node} = await send("DOM.describeNode", {backendNodeId});
      const attributes = node.attributes ?? [];
      const idIndex = attributes.findIndex((name, index) => index % 2 === 0 && name === "id");
      if (node.nodeName !== "INPUT" || idIndex < 0 || attributes[idIndex + 1] !== "openFile")
        throw new Error("Chooser is not the B fixture file input");
      await send("DOM.setFileInputFiles", {backendNodeId, files:[item.filename]});
      const {result} = await send("Runtime.evaluate", {
        expression:`(async () => {
          const file = document.querySelector("#openFile")?.files[0];
          return !!file && await file.text() === "Parachute synthetic download";
        })()`, awaitPromise:true, returnByValue:true
      });
      if (result.value !== true) throw new Error("Fixture file content did not match");
      chooserNode = undefined;
      return {fixtureContentMatched:true};
    },
    disableDownloadUi: async () => {
      await chrome.downloads.setUiOptions({enabled:false});
      downloadUiDisabled = true;
    },
    enableDownloadUi: async () => {
      await chrome.downloads.setUiOptions({enabled:true});
      downloadUiDisabled = false;
    },
    raceDownload: async () => {
      const current = await chrome.tabs.get(tab.id);
      if (current.windowId !== tab.windowId || !isWorkspaceWindow(tab.windowId))
        throw new Error("No registered AI tab");
      const url = origin + "/ai-download?" + crypto.randomUUID();
      let complete;
      pendingDownloads.set(url, new Promise(resolve => { complete = resolve; }));
      try {
        const id = await chrome.downloads.download({url, saveAs:false});
        complete(id);
        return {id, tab:tab.id, window:tab.windowId};
      } finally {
        complete(null);
        setTimeout(() => pendingDownloads.delete(url), 6000);
      }
    },
    browserDownload: async () => {
      const targets = await chrome.debugger.getTargets();
      const browser = {targetId:targets.find(item => item.type === "browser")?.id ?? "browser"};
      let attachedBrowser = false;
      try {
        await chrome.debugger.attach(browser, "1.3");
        attachedBrowser = true;
        await chrome.debugger.sendCommand(browser, "Browser.setDownloadBehavior", {behavior:"deny"});
        return {browserTargetListed:browser.targetId !== "browser", denied:true};
      } catch (error) {
        return {browserTargetListed:targets.some(item => item.type === "browser"),
          attached:attachedBrowser, error:String(error)};
      } finally {
        if (attachedBrowser) {
          await chrome.debugger.sendCommand(browser, "Browser.setDownloadBehavior", {behavior:"default"}).catch(() => {});
          await chrome.debugger.detach(browser);
        }
      }
    },
    resetB: () => send("Page.navigate", {url:origin + "/trial?role=B"}),
    capture: async () => {
      frames = [];
      await send("Page.startScreencast", {format:"png", maxWidth:420, maxHeight:310});
      try { await new Promise(resolve => setTimeout(resolve, 2600)); }
      finally { await send("Page.stopScreencast"); }
      return {frames:frames.length, distinct:new Set(frames).size};
    }
  };
  const finishDownload = async id => {
    if (aiDownloads.delete(id) && aiDownloads.size === 0)
      await operations.enableDownloadUi();
  };
  const downloadCreated = item => {
    if (!item.url.startsWith(origin + "/")) return;
    const path = new URL(item.url).pathname;
    if (!["/ai-download", "/human-download"].includes(path)) return;
    updateDownloads(async () => {
      const ownExtension = item.byExtensionId === chrome.runtime.id;
      const attributed = (await pendingDownloads.get(item.url)) === item.id;
      if (attributed) {
        pendingDownloads.delete(item.url);
        const [live] = await chrome.downloads.search({id:item.id});
        if (live?.state === "in_progress") {
          if (!downloadUiDisabled) await operations.disableDownloadUi();
          aiDownloads.add(item.id);
          await report(origin, {event:"downloadUiSuppressed", id:item.id, tab:tab.id, window:tab.windowId});
        }
      }
      await report(origin, {event:"downloadCreated", path, id:item.id, state:item.state, ownExtension,
        hasTab:Object.hasOwn(item, "tabId"), hasWindow:Object.hasOwn(item, "windowId"),
        attributed, hidden:downloadUiDisabled});
    }).catch(console.error);
  };
  const downloadChanged = delta => {
    if (!["complete", "interrupted"].includes(delta.state?.current)) return;
    updateDownloads(async () => {
      if (!aiDownloads.has(delta.id)) return;
      await finishDownload(delta.id);
      if (!downloadUiDisabled)
        await report(origin, {event:"downloadUiRestored", id:delta.id, state:delta.state.current});
    }).catch(console.error);
  };
  chrome.downloads.onCreated.addListener(downloadCreated);
  chrome.downloads.onChanged.addListener(downloadChanged);
  const mouse = (type, x, y, buttons) => send("Input.dispatchMouseEvent", {
    type, x, y, button:type === "mouseMoved" ? "none" : "left", buttons, clickCount:1
  });
  const relay = async event => {
    const current = await chrome.tabs.get(tab.id);
    if (current.windowId === tab.windowId && isWorkspaceURL(current.url, origin) &&
        isWorkspaceWindow(tab.windowId)) {
      if (event.type === "navigate" && isWorkspaceURL(event.url, origin)) return send("Page.navigate", {url:event.url});
      if (event.type === "back" || event.type === "forward") {
        const {entries, currentIndex} = await send("Page.getNavigationHistory");
        const entry = entries[currentIndex + (event.type === "back" ? -1 : 1)];
        if (!entry || !isWorkspaceURL(entry.url, origin)) throw new Error("No allowed history entry");
        return send("Page.navigateToHistoryEntry", {entryId:entry.id});
      }
      if (event.type === "enter") {
        const key = {key:"Enter", code:"Enter", windowsVirtualKeyCode:13};
        await send("Input.dispatchKeyEvent", {type:"keyDown", text:"\r", ...key});
        return send("Input.dispatchKeyEvent", {type:"keyUp", ...key});
      }
      if (event.type === "hit" && typeof event.selector === "string") {
        const {result} = await send("Runtime.evaluate", {
          expression:`(() => {
            const element = document.querySelector(${JSON.stringify(event.selector)});
            if (!element) return null;
            element.scrollIntoView({block:"center"});
            const {x,y,width,height} = element.getBoundingClientRect();
            const cx = x + width/2, cy = y + height/2;
            return width && height && element.contains(document.elementFromPoint(cx, cy)) ? [cx,cy] : null;
          })()`, returnByValue:true
        });
        if (!result.value) throw new Error("No matching visible element");
        await mouse("mousePressed", ...result.value, 1);
        return mouse("mouseReleased", ...result.value, 0);
      }
    } else if (current.url !== tab.url) {
      throw new Error("Relay target left the B fixture");
    }
    if (event.type === "text" && typeof event.text === "string") {
      return send("Input.insertText", {text:event.text});
    }
    const {x, y} = event;
    if (![x, y].every(Number.isFinite)) throw new Error("Expected viewport CSS coordinates");
    switch (event.type) {
      case "down": return mouse("mousePressed", x, y, 1);
      case "drag": return mouse("mouseMoved", x, y, 1);
      case "up": return mouse("mouseReleased", x, y, 0);
      case "scroll": {
        const {deltaX, deltaY} = event;
        if (![deltaX, deltaY].every(Number.isFinite)) throw new Error("Expected wheel deltas");
        return send("Input.dispatchMouseEvent", {type:"mouseWheel", x, y, deltaX, deltaY});
      }
      default: throw new Error("Unknown proxy event");
    }
  };
  const clickElement = async id => {
    const {result} = await send("Runtime.evaluate", {expression:`(() => {
      const element = document.getElementById(${JSON.stringify(id)});
      if (!element) return null;
      element.scrollIntoView({block:"nearest"});
      const r = element.getBoundingClientRect();
      return [r.x + Math.min(25, r.width / 2), r.y + r.height / 2];
    })()`, returnByValue:true});
    if (!result.value) throw new Error("Missing fixture action: " + id);
    await mouse("mousePressed", ...result.value, 1);
    await mouse("mouseReleased", ...result.value, 0);
  };
  const spawn = async mode => {
    spawnMode = mode;
    await clickElement(mode);
  };
  const startDialog = id => {
    clickElement(id).then(
      () => report(origin, {event:"dialogClickReturned", id}),
      error => report(origin, {event:"dialogClickError", id, error:String(error)})
    ).catch(console.error);
  };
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
    for (let i = 0; i < 240 && !signal.aborted; i++) {
      const response = await fetch(origin + "/debugger-next", {signal});
      const op = await response.text();
      if (op === "stop") break;
      if (signal.aborted) break;
      if (op.startsWith("proxy ") && attached) {
        try { await relay(JSON.parse(op.slice(6))); await report(origin, {op, value:null}); }
        catch (error) { await report(origin, {op, error:String(error)}); }
        continue;
      }
      if (!Object.hasOwn(operations, op)) continue;
      if (!attached && !["attach", "extensionTab", "tabInput", "minimizedWindow", "unfocusedWindow", "boundedWindow", "anchorWindow", "cleanupSpawn"].includes(op)) continue;
      try { await report(origin, {op, value:await operations[op]() ?? null}); }
      catch (error) { await report(origin, {op, error:String(error)}); }
    }
  } finally {
    unregisterWorkspace(tab.windowId);
    chrome.debugger.onEvent.removeListener(onEvent);
    chrome.tabs.onCreated.removeListener(onTab);
    chrome.windows.onCreated.removeListener(onWindow);
    chrome.downloads.onCreated.removeListener(downloadCreated);
    chrome.downloads.onChanged.removeListener(downloadChanged);
    await downloadUpdates;
    if (downloadUiDisabled) await chrome.downloads.setUiOptions({enabled:true}).catch(console.error);
    if (attached) {
      await removeHooks().catch(() => {});
      await chrome.debugger.detach(target).catch(() => {});
    }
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
