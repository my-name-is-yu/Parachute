export const lab = "http://127.0.0.1:49317";

function fixture(url) {
  try {
    const parsed = new URL(url);
    return parsed.origin === lab && parsed.pathname === "/auth/page" &&
      ["0", "1", "2"].includes(parsed.searchParams.get("tab"));
  } catch {
    return false;
  }
}

function snapshot(window) {
  return {windowId: window.id, frame: [window.left, window.top, window.width, window.height],
    tabs: window.tabs.map(({id, active}) => ({id, active}))};
}

function pageAction(url, operation, value) {
  if (location.href !== url) throw new Error("Fixture navigated");
  if (operation === "scroll") scrollTo({left: value[0], top: value[1], behavior: "instant"});
  if (operation === "edit") {
    const entry = document.querySelector("input#entry");
    if (!entry) throw new Error("Draft missing");
    entry.value = value;
    entry.dispatchEvent(new Event("input", {bubbles: true}));
  }
  return {offset: [scrollX, scrollY], document: performance.timeOrigin,
    draft: document.querySelector("input#entry")?.value};
}

export async function operate(api, command, report) {
  const {op, windowId, frame, draft, variant = "baseline"} = command;
  if (!["park", "restore", "edit"].includes(op) || !Number.isInteger(windowId) ||
      (variant !== "baseline" && !(op === "park" && variant === "keeper-close")))
    throw new Error("Invalid command");
  const source = await api.windows.get(windowId, {populate: true});
  const tabs = source.tabs;
  const active = tabs.find(tab => tab.active);
  if (source.type !== "normal" || source.state !== "normal" || source.focused || !active ||
      !tabs.every(tab => fixture(tab.url) && !tab.pendingUrl && tab.status === "complete" &&
        !tab.pinned && tab.groupId === -1))
    throw new Error("Source is not an inactive synthetic fixture");
  const run = async (tab, operation, value) => {
    const [injection] = await api.scripting.executeScript({target: {tabId: tab.id},
      func: pageAction, args: [tab.url, operation, value ?? null]});
    if (!injection?.documentId || !injection.result) throw new Error("Fixture readback missing");
    return {documentId: injection.documentId, ...injection.result};
  };
  const before = await Promise.all(tabs.map(tab => run(tab, "read")));
  await report({stage: "source", op, ...snapshot(source), documents: before});
  if (op === "edit") {
    if (typeof draft !== "string" || !/^draft on V [KD][12]$/.test(draft))
      throw new Error("Invalid fixture draft");
    const sent = performance.timeOrigin + performance.now();
    const changed = await run(active, "edit", draft);
    if (changed.draft !== draft || changed.documentId !== before[tabs.indexOf(active)].documentId)
      throw new Error("Edit readback mismatch");
    return {...snapshot(source), changed, editSentEpochMs: sent};
  }
  if (!Array.isArray(frame) || frame.length !== 4 || !frame.every(Number.isInteger) ||
      frame[2] !== source.width || frame[3] !== source.height)
    throw new Error("Invalid destination frame");
  const [left, top, width, height] = frame;
  const destination = await api.windows.create({left, top, width, height, focused: false, url: "about:blank"});
  if (destination.focused || destination.type !== "normal" || destination.state !== "normal" ||
      snapshot(destination).frame.some((value, i) => value !== frame[i]) || destination.tabs.length !== 1)
    throw new Error("Destination placement mismatch");
  await report({stage: "created", op, ...snapshot(destination)});
  const original = await api.windows.get(windowId, {populate: true});
  if (original.focused || original.tabs.length !== tabs.length || original.tabs.some((tab, i) =>
    tab.id !== tabs[i].id || tab.url !== tabs[i].url || tab.pendingUrl || tab.active !== tabs[i].active))
    throw new Error("Source changed before transfer");
  const ids = tabs.map(tab => tab.id);
  const move = ids => api.tabs.move(ids, {windowId: destination.id, index: -1});
  if (variant === "keeper-close") {
    const keeper = await api.tabs.create({windowId, url: "about:blank", active: false, index: tabs.length});
    const staged = await api.windows.get(windowId, {populate: true});
    if (staged.focused || staged.tabs.length !== tabs.length + 1 ||
        staged.tabs.at(-1)?.id !== keeper.id ||
        staged.tabs.slice(0, -1).some((tab, i) => tab.id !== ids[i] || tab.url !== tabs[i].url ||
          tab.pendingUrl || tab.active !== tabs[i].active))
      throw new Error("Source changed during keeper setup");
    if (ids.length > 1) await move(ids.slice(0, -1));
    await move(ids.slice(-1));
    const [remaining, moved] = await Promise.all([
      api.windows.get(windowId, {populate: true}),
      api.windows.get(destination.id, {populate: true})
    ]);
    if (remaining.focused || remaining.tabs.length !== 1 ||
        remaining.tabs[0].id !== keeper.id || remaining.tabs[0].url !== "about:blank" ||
        remaining.tabs[0].pendingUrl || moved.focused || moved.tabs.length !== ids.length + 1 ||
        moved.tabs[0].id !== destination.tabs[0].id ||
        moved.tabs.slice(1).some((tab, i) => tab.id !== ids[i] || tab.url !== tabs[i].url || tab.pendingUrl))
      throw new Error("Live transfer not confirmed; old window not closed");
    await api.windows.remove(windowId);
  } else {
    await move(ids);
  }
  await api.tabs.remove(destination.tabs[0].id);
  await api.tabs.update(active.id, {active: true});
  const after = await Promise.all(tabs.map((tab, i) => run(tab, "scroll", before[i].offset)));
  const live = await api.windows.get(destination.id, {populate: true});
  if (live.focused || live.tabs.length !== tabs.length || live.tabs.some((tab, i) =>
    tab.id !== tabs[i].id || tab.active !== tabs[i].active) || after.some((state, i) =>
    state.documentId !== before[i].documentId || state.document !== before[i].document ||
    state.draft !== before[i].draft || state.offset.some((offset, j) => offset !== before[i].offset[j])))
    throw new Error("Transfer readback mismatch");
  return {...snapshot(live), documents: after};
}
