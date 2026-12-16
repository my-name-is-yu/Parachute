let relaySession;

chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (sender.url !== chrome.runtime.getURL("pair.html")) return;
  if (message.disconnect) {
    if (relaySession) relaySession.stopped = true;
    respond({});
    return;
  }
  if (!message.connect || relaySession) return;
  const {url, token} = message.connect;
  if (!/^http:\/\/127\.0\.0\.1:\d+\/$/.test(url) || !/^[a-f0-9]{64}$/.test(token)) {
    respond({error: "Invalid pairing file"});
    return;
  }
  const session = {url, token, target: {tabId: message.tabId}};
  relaySession = session;
  relayRun(session, respond);
  return true;
});

async function relayRun(session, respond) {
  const {target, token, url} = session;
  const request = async (path, options = {}) => {
    const response = await fetch(new URL(path, url), {
      ...options, headers: {Authorization: `Bearer ${token}`}, signal: AbortSignal.timeout(2000),
    });
    if (!response.ok) throw new Error(`Bridge ${response.status}`);
    return response;
  };
  const stage = (id, stage, details = {}) => request("stage", {
    method: "POST", body: JSON.stringify({id, stage, ...details}),
  });
  const send = (method, params = {}) => chrome.debugger.sendCommand(target, method, params);
  const mark = async bytes => [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))]
    .map(value => value.toString(16).padStart(2, "0")).join("");
  const read = async expression => (await send("Runtime.evaluate", {expression, returnByValue: true})).result.value;
  const state = () => read(`JSON.stringify([
    location.href, document.activeElement?.outerHTML?.split(">")[0],
    document.activeElement?.selectionStart, document.activeElement?.selectionEnd, scrollX, scrollY,
    document.body?.innerText,
    Array.from(document.querySelectorAll("input,select,textarea"), x => [x.type === "password" ? null : x.value, x.checked])
  ])`);
  let dialog, latest, frameId, mouseHeld = false, tabAt, attached = false;
  let lastImage, lastScreenshot, nextCapture = 0;
  const onEvent = (source, method, params) => {
    if (source.tabId !== target.tabId) return;
    if (method === "Page.javascriptDialogOpening") {
      dialog = params;
      if (session.dialogOpened) session.dialogOpened();
    }
    if (method === "Page.javascriptDialogClosed") dialog = null;
    if (method === "Page.screencastFrame") {
      void send("Page.screencastFrameAck", {sessionId: params.sessionId}).catch(() => {});
      latest = params.data;
    }
  };
  const detached = source => { if (source.tabId === target.tabId) session.stopped = true; };
  const keyCodes = {
    0: ["a", "KeyA", 65], 8: ["c", "KeyC", 67], 9: ["v", "KeyV", 86], 6: ["z", "KeyZ", 90],
    36: ["Enter", "Enter", 13], 48: ["Tab", "Tab", 9], 51: ["Backspace", "Backspace", 8],
    53: ["Escape", "Escape", 27], 123: ["ArrowLeft", "ArrowLeft", 37], 124: ["ArrowRight", "ArrowRight", 39],
    125: ["ArrowDown", "ArrowDown", 40], 126: ["ArrowUp", "ArrowUp", 38],
  };
  const mouse = (type, x, y, details) => send("Input.dispatchMouseEvent", {type, x, y, ...details});
  async function input(intent) {
    const {kind, modifiers, keyCode, text} = intent;
    if (dialog) {
      if (kind === "keyDown" && [36, 53].includes(keyCode))
        await send("Page.handleJavaScriptDialog", {accept: keyCode === 36});
      return;
    }
    if (kind === "keyDown" || kind === "keyUp") {
      if (kind === "keyDown" && text && !(modifiers & 7) && /^[^\u0000-\u001f\u007f]+$/.test(text)) {
        if (text.length === 1 && await read('document.activeElement?.tagName === "SELECT"'))
          await send("Input.dispatchKeyEvent", {type: "keyDown", key: text, text, unmodifiedText: text,
            nativeVirtualKeyCode: keyCode, modifiers});
        else
          await send("Input.insertText", {text});
      }
      else if (keyCodes[keyCode]) {
        const [key, code, windowsVirtualKeyCode] = keyCodes[keyCode];
        const enter = kind === "keyDown" && keyCode === 36;
        const editing = kind === "keyDown" && modifiers === 4
          ? {0: "SelectAll", 8: "Copy", 9: "Paste", 6: "Undo"}[keyCode] : null;
        await send("Input.dispatchKeyEvent", {type: enter ? "keyDown" : kind === "keyDown" ? "rawKeyDown" : "keyUp",
          key, code, windowsVirtualKeyCode, nativeVirtualKeyCode: keyCode, modifiers,
          ...(enter ? {text: "\r", unmodifiedText: "\r"} : {}), ...(editing ? {commands: [editing]} : {})});
      }
      return;
    }
    const {cssVisualViewport: viewport} = await send("Page.getLayoutMetrics");
    const point = ([x, y]) => [x * viewport.clientWidth, y * viewport.clientHeight];
    const [x, y] = point(intent.point);
    if (kind === "wheel") {
      await mouse("mouseWheel", x, y, {deltaX: intent.dx, deltaY: intent.dy, modifiers});
    } else if (kind === "down") {
      if (modifiers === 4) {
        const href = await read(`document.elementFromPoint(${x},${y})?.closest("a[href]")?.href`);
        if (typeof href === "string" && /^https?:\/\//.test(href)) {
          tabAt = href;
          return;
        }
      }
      await mouse("mousePressed", x, y, {button: "left", buttons: 1, modifiers, clickCount: intent.clicks});
      mouseHeld = true;
    } else if (kind === "up") {
      if (tabAt) {
        const href = tabAt;
        tabAt = null;
        await chrome.tabs.create({windowId: (await chrome.tabs.get(target.tabId)).windowId, active: false, url: href});
        return;
      }
      if (!mouseHeld) return;
      mouseHeld = false;
      for (const p of intent.path.slice(1, -1))
        await mouse("mouseMoved", ...point(p), {button: "left", buttons: 1, modifiers});
      await mouse("mouseReleased", x, y, {button: "left", buttons: 0, modifiers, clickCount: intent.clicks});
    }
  }

  async function runInput(intent) {
    if (dialog) return input(intent);
    const opened = new Promise(resolve => { session.dialogOpened = resolve; });
    try {
      await Promise.race([input(intent), opened]);
    } finally {
      session.dialogOpened = null;
    }
  }

  try {
    const tab = await chrome.tabs.get(target.tabId);
    if (!tab.active || !/^https?:\/\//.test(tab.url)) throw new Error("Choose the active web tab in window B");
    const bounds = await (await request("target")).json();
    const win = await chrome.windows.get(tab.windowId);
    if (!bounds || ![win.left, win.top, win.width, win.height].every((x, i) => Math.abs(x - bounds[i]) <= 3))
      throw new Error("The selected tab is not in the configured B window");
    await chrome.debugger.attach(target, "1.3");
    attached = true;
    chrome.debugger.onEvent.addListener(onEvent);
    chrome.debugger.onDetach.addListener(detached);
    await send("Page.enable");
    await send("Page.startScreencast", {format: "png", maxWidth: 1200, maxHeight: 900});
    await stage(null, "attached");
    respond({});
    while (!session.stopped) {
      const response = await request("next");
      if (response.status === 200) {
        const intent = await response.json();
        frameId = intent.id;
        try {
          if (Date.now() - intent.sent > 2000) throw new Error("expired");
          const current = await chrome.tabs.get(target.tabId);
          if (!current.active || current.windowId !== win.id || (await chrome.windows.get(win.id)).focused)
            throw new Error("B changed or became the foreground window");
          await stage(frameId, "target-resolved");
          const before = dialog ? "dialog" : await state();
          await runInput(intent);
          await stage(frameId, "executor-ran");
          if ((dialog ? "dialog" : await state()) !== before) await stage(frameId, "app-state-changed");
        } catch (error) {
          await stage(frameId, "unknown", {error: String(error), replayed: false});
        }
      }
      if (latest && latest !== lastImage) {
        const image = latest;
        lastImage = image;
        const bytes = Uint8Array.fromBase64(image);
        await stage(frameId, "cdp-frame", {hash: await mark(bytes)});
        await request("frame", {method: "POST", body: bytes});
        nextCapture = Date.now() + 350;
      } else if (!dialog && Date.now() >= nextCapture) {
        nextCapture = Date.now() + 350;
        const {data} = await send("Page.captureScreenshot", {format: "png", fromSurface: true});
        if (data !== lastImage && data !== lastScreenshot) {
          const bytes = Uint8Array.fromBase64(data);
          await stage(frameId, "cdp-screenshot", {hash: await mark(bytes)});
          await request("frame", {method: "POST", body: bytes});
        }
        lastScreenshot = data;
      }
      await new Promise(resolve => setTimeout(resolve, 35));
    }
  } catch (error) {
    await stage(null, "stopped", {error: String(error)}).catch(() => {});
    respond({error: String(error)});
  } finally {
    chrome.debugger.onEvent.removeListener(onEvent);
    chrome.debugger.onDetach.removeListener(detached);
    if (attached) await chrome.debugger.detach(target).catch(() => {});
    relaySession = null;
  }
}
