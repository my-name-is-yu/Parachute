async function transplantTabs(job, isCurrent, change, browser) {
  const bounds = window => [window.left, window.top, window.width, window.height];
  const sameBounds = (window, expected) => bounds(window).every((point, i) => point === expected[i]);
  const normal = window => usableWindow(window) && window.type === "normal" && window.state === "normal";
  const attached = [];
  let source;
  let destination;
  let attemptedMove = false;
  const sameTabs = (window, original) => normal(window) && sameBounds(window, bounds(original)) &&
    window.tabs.length === original.tabs.length && window.tabs.every((tab,i) =>
      tab.id === original.tabs[i].id && tab.url === original.tabs[i].url && !tab.pendingUrl &&
      tab.active === original.tabs[i].active);
  const removeUnusedBlank = async () => {
    const blank = destination?.tabs?.[0];
    if (!blank) return;
    const current = await chrome.windows.get(destination.id, {populate:true}).catch(() => null);
    if (current && !current.focused && current.tabs.length === 1 && current.tabs[0].id === blank.id &&
        (current.tabs[0].pendingUrl ?? current.tabs[0].url) === "about:blank")
      await chrome.tabs.remove(blank.id).catch(() => {});
  };
  const evaluate = async (tabId, expression) => {
    if (!isCurrent()) throw new Error("Relay stopped");
    const {result, exceptionDetails} = await chrome.debugger.sendCommand({tabId}, "Runtime.evaluate",
      {expression, returnByValue:true});
    if (exceptionDetails) throw new Error("Tab state unavailable");
    return result.value;
  };
  const repair = async (ids, offsets) => {
    try {
      await Promise.all(ids.map((tabId,i) => evaluate(tabId,
        `scrollTo({left:${offsets[i][0]},top:${offsets[i][1]},behavior:"instant"}); true`)));
      const actual = await Promise.all(ids.map(tabId => evaluate(tabId, "[scrollX, scrollY]")));
      return actual.every((pair,i) => pair?.length === 2 && pair.every((point,j) => point === offsets[i][j]));
    } catch { return false; }
  };
  const inVirtualWindow = async (id, preflight = false) => {
    for (let attempt = 0; ; attempt++) {
      const current = await chrome.windows.get(id, {populate:true});
      if (!isCurrent() || !normal(current) || current.focused || !sameBounds(current, job.recovery))
        throw new Error("Recovery destination changed");
      try {
        await change({verify:true, preflight});
        const verified = await chrome.windows.get(id, {populate:true});
        if (!isCurrent() || !normal(verified) || verified.focused || !sameBounds(verified, job.recovery))
          throw new Error("Recovery destination changed");
        return verified;
      } catch (error) {
        if (attempt === 5 || !isCurrent()) throw error;
        await new Promise(resolve => setTimeout(resolve, 80));
      }
    }
  };
  const recover = async checkpoint => {
    const {epoch, tabs, active, offsets, placeholder} = checkpoint;
    const sameBrowser = epoch === await browser();
    const windows = await chrome.windows.getAll({populate:true, windowTypes:["normal"]});
    const inventory = windows.flatMap(window => window.tabs);
    if (!sameBrowser && new Set(tabs.map(tab => tab.url)).size !== tabs.length)
      throw new Error("Restarted Chrome tabs are ambiguous");
    const candidates = tabs.map(tab => {
      const matching = inventory.filter(item => sameBrowser ? item.id === tab.id :
        (item.pendingUrl || item.url) === tab.url);
      if (matching.length > 1 || (matching[0] && ((matching[0].pendingUrl || matching[0].url) !== tab.url ||
          matching[0].groupId >= 0 || matching[0].pinned)))
        throw new Error("A recovery tab changed identity");
      return matching[0];
    });
    const ids = new Set(candidates.filter(Boolean).map(tab => tab.id));
    const owned = tab => ids.has(tab.id) || (sameBrowser && tab.id === placeholder &&
      (tab.pendingUrl || tab.url) === "about:blank");
    if (windows.some(window => window.tabs.some(tab => ids.has(tab.id)) &&
        (!(sameBounds(window, job.source) || sameBounds(window, job.destination)) ||
            window.tabs.some(tab => !owned(tab)))))
      throw new Error("Restored window cannot be identified safely");
    const frames = windows.filter(window => sameBounds(window, job.recovery));
    let target = frames[0];
    if (frames.length > 1 || (target && (!normal(target) || target.focused || !target.tabs.every(owned))))
      throw new Error("Recovery frame is unavailable");
    let blank = target?.tabs.find(tab => tab.id === placeholder && sameBrowser);
    if (!target) {
      const [left, top, width, height] = job.recovery;
      if (!isCurrent()) throw new Error("Relay stopped");
      target = await chrome.windows.create({left, top, width, height, focused:false, url:"about:blank"});
      if (target.tabs?.length !== 1) throw new Error("Recovery placeholder is not unique");
      blank = target.tabs[0];
    }
    const verifyTarget = async () => {
      const live = await inVirtualWindow(target.id);
      if (!live.tabs.every(tab => owned(tab) || (tab.id === blank?.id && (tab.pendingUrl || tab.url) === "about:blank")))
        throw new Error("Recovery destination changed");
    };
    const ordered = [];
    let degraded = false;
    for (const [index, candidate] of candidates.entries()) {
      await verifyTarget();
      const saved = tabs[index];
      if (candidate) {
        const tab = await chrome.tabs.get(candidate.id);
        if (!tab || (tab.pendingUrl || tab.url) !== saved.url) throw new Error("A recovery tab navigated");
        await chrome.tabs.move(tab.id, {windowId:target.id, index:-1});
        ordered.push(tab.id);
      } else {
        if (!webURL(saved.url)) throw new Error("Recovery URL is not HTTP(S)");
        const tab = await chrome.tabs.create({windowId:target.id, url:saved.url, active:false});
        ordered.push(tab.id);
        ids.add(tab.id);
        degraded = true;
      }
    }
    await verifyTarget();
    await chrome.tabs.update(ordered[active], {active:true});
    if (blank) await chrome.tabs.remove(blank.id);
    let repaired = false;
    try {
      for (const [i, id] of ordered.entries()) {
        for (let attempt = 0; attempt < 30; attempt++) {
          const tab = await chrome.tabs.get(id);
          if (tab.status === "complete" && !tab.pendingUrl && tab.url === tabs[i].url) break;
          if (attempt === 29) throw new Error("Recovered tab has not loaded");
          await new Promise(resolve => setTimeout(resolve, 100));
        }
        if (!attached.includes(id)) {
          if (!isCurrent()) throw new Error("Relay stopped");
          await chrome.debugger.attach({tabId:id}, "1.3");
          attached.push(id);
        }
      }
      repaired = await repair(ordered, offsets);
    } catch {}
    await verifyTarget();
    const final = await chrome.windows.get(target.id, {populate:true});
    if (final.tabs.length !== ordered.length || final.tabs.some((tab,i) =>
        tab.id !== ordered[i] || tab.active !== (i === active)))
      throw new Error("Recovered tab order changed");
    return {id:job.id, chromeWindow:target.id, recovered:true, degraded, repaired};
  };
  let checkpoint = job.checkpoint;
  try {
    if (checkpoint) return await recover(checkpoint);
    const matching = (await chrome.windows.getAll({populate:true, windowTypes:["normal"]}))
      .filter(window => normal(window) && sameBounds(window, job.source));
    [source] = matching;
    if (matching.length !== 1 || (job.chromeWindow !== undefined && source.id !== job.chromeWindow) ||
        !source.tabs.length || source.tabs.some(tab => !webURL(tab.url) || tab.pendingUrl ||
          tab.status !== "complete" || tab.groupId >= 0 || tab.pinned))
      throw new Error("Chrome window is ambiguous or has unsupported tabs");
    if (job.urls && (job.urls.length !== source.tabs.length ||
        source.tabs.some((tab,i) => tab.url !== job.urls[i])))
      throw new Error("Restored Chrome tabs changed");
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
    if (!isCurrent() || !sameTabs(check, source))
      throw new Error("Source window changed");
    if (job.recovery) {
      checkpoint = {epoch:await browser(), tabs:source.tabs.map(({id,url}) => ({id,url})),
        active:ids.indexOf(active), placeholder:destination.tabs[0].id, offsets};
      await change({checkpoint});
      if (sameBounds(destination, job.recovery)) {
        const blankWindow = await inVirtualWindow(destination.id, true);
        if (blankWindow.tabs.length !== 1 || blankWindow.tabs[0].id !== checkpoint.placeholder ||
            (blankWindow.tabs[0].pendingUrl || blankWindow.tabs[0].url) !== "about:blank")
          throw new Error("Placement placeholder changed");
      }
      if (!isCurrent() || !sameTabs(await chrome.windows.get(source.id, {populate:true}), source))
        throw new Error("Source window changed");
    }
    attemptedMove = true;
    await chrome.tabs.move(ids, {windowId:destination.id, index:-1});
    await chrome.tabs.remove(destination.tabs[0].id);
    const activeTab = await chrome.tabs.get(active);
    if (!activeTab.active) await chrome.tabs.update(active, {active:true});
    const repaired = await repair(ids, offsets);
    const live = await chrome.windows.get(destination.id, {populate:true});
    if (!normal(live) || !sameBounds(live, job.destination) || live.tabs.length !== ids.length ||
        live.tabs.some((tab,i) => tab.id !== ids[i] || tab.active !== (tab.id === active)))
      throw new Error("Moved tab set changed");
    return {id:job.id, chromeWindow:destination.id, repaired};
  } catch (error) {
    const existing = attemptedMove ? await chrome.windows.get(source.id, {populate:true}).catch(() => null) : null;
    const safe = !job.checkpoint && (!attemptedMove || sameTabs(existing, source));
    if (safe) await removeUnusedBlank();
    if (!safe && !job.checkpoint && checkpoint && isCurrent()) {
      try { return await recover(checkpoint); } catch {}
    }
    return {id:job.id, safe, error:String(error).slice(0,256)};
  } finally {
    await Promise.all(attached.map(tabId => chrome.debugger.detach({tabId}).catch(() => {})));
  }
}
