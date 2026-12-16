async function transplantTabs(job, isCurrent) {
  const bounds = window => [window.left, window.top, window.width, window.height];
  const sameBounds = (window, expected) => bounds(window).every((point, i) => point === expected[i]);
  const normal = window => usableWindow(window) && window.type === "normal" && window.state === "normal";
  const attached = [];
  let destination;
  let moved = false;
  const evaluate = async (tabId, expression) => {
    if (!isCurrent()) throw new Error("Relay stopped");
    const {result, exceptionDetails} = await chrome.debugger.sendCommand({tabId}, "Runtime.evaluate",
      {expression, returnByValue:true});
    if (exceptionDetails) throw new Error("Tab state unavailable");
    return result.value;
  };
  try {
    const matching = (await chrome.windows.getAll({populate:true, windowTypes:["normal"]}))
      .filter(window => normal(window) && sameBounds(window, job.source));
    const [source] = matching;
    if (matching.length !== 1 || (job.chromeWindow !== undefined && source.id !== job.chromeWindow) ||
        !source.tabs.length || source.tabs.some(tab => !webURL(tab.url) || tab.pendingUrl ||
          tab.status !== "complete" || tab.groupId >= 0 || tab.pinned))
      throw new Error("Chrome window is ambiguous or has unsupported tabs");
    const ids = source.tabs.map(tab => tab.id);
    const active = source.tabs.find(tab => tab.active)?.id;
    if (active === undefined) throw new Error("No active tab");
    for (const tabId of ids) {
      if (!isCurrent()) throw new Error("Relay stopped");
      await chrome.debugger.attach({tabId}, "1.3");
      attached.push(tabId);
    }
    const offsets = await Promise.all(ids.map(tabId => evaluate(tabId, "[scrollX, scrollY]")));
    if (offsets.some(pair => !Array.isArray(pair) || pair.length !== 2 || !pair.every(Number.isFinite)))
      throw new Error("Tab scroll offsets unavailable");
    if (!isCurrent()) throw new Error("Relay stopped");
    const [left, top, width, height] = job.destination;
    destination = await chrome.windows.create({left, top, width, height, focused:false, url:"about:blank"});
    if (!normal(destination) || destination.focused || !sameBounds(destination, job.destination) ||
        destination.tabs.length !== 1)
      throw new Error("Chrome did not create the requested frame");
    const check = await chrome.windows.get(source.id, {populate:true});
    if (!isCurrent() || !normal(check) || !sameBounds(check, job.source) ||
        check.tabs.length !== ids.length || check.tabs.some((tab,i) =>
          tab.id !== ids[i] || tab.url !== source.tabs[i].url || tab.pendingUrl || tab.active !== source.tabs[i].active))
      throw new Error("Source window changed");
    moved = true;
    await chrome.tabs.move(ids, {windowId:destination.id, index:-1});
    await chrome.tabs.remove(destination.tabs[0].id);
    const activeTab = await chrome.tabs.get(active);
    if (!activeTab.active) await chrome.tabs.update(active, {active:true});
    let repaired = false;
    try {
      await Promise.all(ids.map((tabId,i) => evaluate(tabId,
        `scrollTo({left:${offsets[i][0]},top:${offsets[i][1]},behavior:"instant"}); true`)));
      const actual = await Promise.all(ids.map(tabId => evaluate(tabId, "[scrollX, scrollY]")));
      repaired = actual.every((pair,i) => pair?.length === 2 && pair.every((point,j) => point === offsets[i][j]));
    } catch {}
    return {id:job.id, chromeWindow:destination.id, repaired};
  } catch (error) {
    if (!moved && destination) await chrome.windows.remove(destination.id).catch(() => {});
    return {id:job.id, safe:!moved, error:String(error).slice(0,256)};
  } finally {
    await Promise.all(attached.map(tabId => chrome.debugger.detach({tabId}).catch(() => {})));
  }
}
