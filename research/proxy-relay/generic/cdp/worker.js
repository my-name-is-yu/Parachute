importScripts("relay.js");

chrome.runtime.onMessage.addListener((message, sender) => {
  if (message !== "run-fixture" || !sender.tab || sender.frameId !== 0 || !sender.url) return;
  const url = new URL(sender.url);
  if (url.hostname !== "127.0.0.1" || url.pathname !== "/trial" || url.search !== "?role=B") return;
  void run({tabId: sender.tab.id}, url);
});

async function run(target, url) {
  let attached = false;
  const command = (method, params = {}) => chrome.debugger.sendCommand(target, method, params);
  const log = (kind, fields = {}) => fetch(new URL("/trial/event", url), {
    method: "POST", body: JSON.stringify({role: "B", kind, ...fields})
  });
  const digest = async data => {
    const bytes = Uint8Array.fromBase64(data);
    const hash = await crypto.subtle.digest("SHA-256", bytes);
    return [...new Uint8Array(hash)].map(n => n.toString(16).padStart(2, "0")).join("");
  };
  const frame = (source, method, params) => {
    if (source.tabId !== target.tabId || method !== "Page.screencastFrame") return;
    void command("Page.screencastFrameAck", {sessionId: params.sessionId}).catch(() => {});
    void digest(params.data).then(hash => log("cdp-frame", {hash})).catch(() => {});
  };
  try {
    await log("cdp-start");
    await chrome.debugger.attach(target, "1.3");
    attached = true;
    chrome.debugger.onEvent.addListener(frame);
    await command("Page.startScreencast", {format: "png", maxWidth: 700, maxHeight: 650});
    const snap = async () => digest((await command("Page.captureScreenshot", {format: "png", fromSurface: true})).data);
    const evaluate = async expression => (await command("Runtime.evaluate", {expression, returnByValue: true})).result.value;
    const click = async selector => {
      const [x, y] = await evaluate(`(() => { const r = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect();
          return [r.x + r.width / 2, r.y + r.height / 2]; })()`);
      await command("Input.dispatchMouseEvent", {type: "mousePressed", x, y, button: "left", clickCount: 1});
      await command("Input.dispatchMouseEvent", {type: "mouseReleased", x, y, button: "left", clickCount: 1});
    };
    const before = await snap();
    const start = performance.now();
    await click("#cdp-edit");
    await command("Input.insertText", {text: "7"});
    const key = {key: "End", code: "End", windowsVirtualKeyCode: 35};
    await command("Input.dispatchKeyEvent", {type: "rawKeyDown", ...key});
    await command("Input.dispatchKeyEvent", {type: "keyUp", ...key});
    const editingValue = await evaluate("document.querySelector('#cdp-edit').value");
    if (editingValue === "7") await click("#cdp-submit");
    const state = await evaluate("document.querySelector('#cdp-result').textContent");
    const after = await snap();
    const latencyMs = Math.round(performance.now() - start);
    const opened = await chrome.tabs.create({windowId: (await chrome.tabs.get(target.tabId)).windowId,
      url: new URL("/trial?role=C", url).href, active: false});
    await log("cdp-result", {before, after, state, editingValue, latencyMs, newTabInactive: !opened.active});
    await new Promise(resolve => setTimeout(resolve, 500));
    await command("Page.stopScreencast");
  } catch (error) {
    await log("cdp-error", {error: String(error)}).catch(() => {});
  } finally {
    chrome.debugger.onEvent.removeListener(frame);
    if (attached) await chrome.debugger.detach(target).catch(() => {});
  }
}
