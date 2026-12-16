const canvasProbeURL = "http://127.0.0.1:49317/trial?role=F&canvas-probe=1";
let canvasProbeTab;

chrome.tabs.onUpdated.addListener((id, change, tab) => {
  if (tab.url !== canvasProbeURL || change.status !== "complete" || canvasProbeTab === id) return;
  canvasProbeTab = id;
  runCanvasProbe(id).catch(console.error).finally(() => {
    if (canvasProbeTab === id) canvasProbeTab = undefined;
  });
});

async function runCanvasProbe(id) {
  const target = {tabId:id};
  const endpoint = new URL("/canvas-command", canvasProbeURL);
  const report = (result) => fetch(new URL("/debugger-result", endpoint), {
    method:"POST", body:JSON.stringify(result)
  });
  await report({kind:"canvas-ready"});
  while ((await chrome.tabs.get(id)).url === canvasProbeURL) {
    const response = await fetch(endpoint, {signal:AbortSignal.timeout(4000)});
    const phase = await response.text();
    if (phase === "stop") return;
    if (!["before","parked","restored"].includes(phase)) continue;
    let error;
    let attached = false;
    try {
      await chrome.debugger.attach(target, "1.3");
      attached = true;
      const mouse = (type, x, y, buttons) => chrome.debugger.sendCommand(target, "Input.dispatchMouseEvent", {
        type, x, y, buttons, button:type === "mouseMoved" ? "none" : "left", clickCount:1
      });
      const pause = () => new Promise(resolve => setTimeout(resolve, 30));
      for (let i = 0; i < 5; i++) { await mouse("mouseMoved", 32 + 12 * i, 142, 0); await pause(); }
      await mouse("mousePressed", 36, 165, 1);
      await pause();
      for (let i = 1; i <= 18; i++) { await mouse("mouseMoved", 36 + 7 * i, 165 + 2 * i, 1); await pause(); }
      await mouse("mouseReleased", 162, 201, 0);
    } catch (failure) {
      error = String(failure);
    } finally {
      if (attached) await chrome.debugger.detach(target).catch(() => {});
    }
    await report({kind:"canvas-dispatched", phase, error});
  }
}
