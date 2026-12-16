const canvasProbeURL = "http://127.0.0.1:49317/trial?role=F&canvas-probe=1";
const isCanvasProbe = url => url === canvasProbeURL || url === canvasProbeURL + "&boundary=1";
let canvasProbeTab;

chrome.tabs.onUpdated.addListener((id, change, tab) => {
  if (!isCanvasProbe(tab.url) || change.status !== "complete" || canvasProbeTab === id) return;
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
  while (isCanvasProbe((await chrome.tabs.get(id)).url)) {
    const response = await fetch(endpoint, {signal:AbortSignal.timeout(4000)});
    const phase = await response.text();
    if (phase === "stop") return;
    const boundaryButton = {"boundary-none":"none","boundary-left":"left"}[phase];
    if (!boundaryButton && !["before","parked","restored"].includes(phase)) continue;
    let error;
    let attached = false;
    try {
      await chrome.debugger.attach(target, "1.3");
      attached = true;
      const mouse = (type, x, y, buttons) => chrome.debugger.sendCommand(target, "Input.dispatchMouseEvent", {
        type, x, y, buttons, button:type === "mouseMoved" ? (buttons && boundaryButton || "none") : "left", clickCount:1
      });
      const pause = () => new Promise(resolve => setTimeout(resolve, 30));
      if (boundaryButton) {
        await mouse("mousePressed", 60, 165, 1);
        await pause();
        for (const [x,y] of [[120,170],[220,175],[525,180],[550,185],[530,190],[170,195],[100,201]]) {
          await mouse("mouseMoved", x, y, 1);
          await pause();
        }
        await mouse("mouseReleased", 100, 201, 0);
      } else {
        for (let i = 0; i < 5; i++) { await mouse("mouseMoved", 32 + 12 * i, 142, 0); await pause(); }
        await mouse("mousePressed", 36, 165, 1);
        await pause();
        for (let i = 1; i <= 18; i++) { await mouse("mouseMoved", 36 + 7 * i, 165 + 2 * i, 1); await pause(); }
        await mouse("mouseReleased", 162, 201, 0);
      }
    } catch (failure) {
      error = String(failure);
    } finally {
      if (attached) await chrome.debugger.detach(target).catch(() => {});
    }
    await report({kind:"canvas-dispatched", phase, error});
  }
}
