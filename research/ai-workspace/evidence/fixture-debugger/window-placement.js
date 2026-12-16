(() => {
  const origin = "http://127.0.0.1:49317";
  const fixture = origin + "/trial?role=F&placement=1";
  const physical = {left:850, top:110, width:640, height:540};
  const virtual = {left:-1170, top:135};
  const place = {...virtual, focused:false};
  const operations = {
    inspect: [],
    move: [place],
    resize: [{...place, width:660, height:530}],
    minimize: [{state:"minimized", focused:false}],
    restoreBounded: [{...place, state:"normal"}],
    moveMinimized: [place],
    restoreNormal: [{state:"normal", focused:false}],
    restoreOriginal: [{...physical, focused:false}]
  };
  const shape = ({id, state, focused, left, top, width, height}) =>
    ({id, state, focused, left, top, width, height});
  const report = row => fetch(origin + "/debugger-result", {
    method:"POST", body:JSON.stringify({...row, at:Date.now()})
  });
  async function fixtureWindow(url = fixture, wait = false) {
    const deadline = Date.now() + (wait ? 5000 : 0);
    do {
      const windows = await chrome.windows.getAll({populate:true, windowTypes:["normal"]});
      const matches = windows.filter(window => window.tabs.length === 1 &&
        window.tabs[0].active && (window.tabs[0].url === url || window.tabs[0].pendingUrl === url));
      if (matches.length === 1) return matches[0];
      if (matches.length > 1) break;
      await new Promise(resolve => setTimeout(resolve, 25));
    } while (Date.now() < deadline);
    throw new Error("Synthetic B not uniquely identifiable");
  }
  async function operate(op) {
    try {
      const before = await fixtureWindow();
      const update = operations[op][0];
      if (["restoreBounded", "moveMinimized", "restoreNormal"].includes(op) && before.state !== "minimized")
        throw new Error("Expected minimized B before command");
      await report({op, stage:"matched", before:shape(before), update});
      const issuedAt = Date.now();
      const next = update ? await chrome.windows.update(before.id, update) : before;
      await report({op, stage:"done", issuedAt, value:shape(next)});
    } catch (error) {
      await report({op, stage:"error", error:String(error)});
    }
  }
  const relaunchURLs = [fixture, origin + "/trial?role=F&placement=2"];
  async function snapshot() {
    const windows = await Promise.all(relaunchURLs.map(async url => ({url, ...shape(await fixtureWindow(url))})));
    await report({op:"snapshot", stage:"done", value:windows});
  }
  async function repark(windows) {
    if (!Array.isArray(windows) || windows.length !== 2 ||
        !relaunchURLs.every(url => windows.filter(window => window.url === url).length === 1))
      throw new Error("Expected two distinct fixture snapshots");
    await Promise.all(windows.map(async ({url, left, top, width, height}) => {
      if (![left, top, width, height].every(Number.isSafeInteger) ||
          left < -1280 || top < 0 || left + width > 0 || top + height > 720 || width < 1 || height < 1)
        throw new Error("Snapshot not contained on the test display");
      const before = await fixtureWindow(url, true);
      const issuedAt = Date.now();
      const next = await chrome.windows.update(before.id, {left, top, width, height, focused:false});
      await report({op:"repark", stage:"done", url, before:shape(before), value:shape(next), issuedAt});
    }));
  }
  let polling = false;
  async function pollPlacement() {
    if (polling) return;
    polling = true;
    try {
      while (true) {
        const response = await fetch(origin + "/debugger-next", {signal:AbortSignal.timeout(8000)});
        if (!response.ok) break;
        const op = await response.text();
        if (Object.hasOwn(operations, op)) await operate(op);
        else if (op === "snapshot")
          await snapshot().catch(error => report({op, stage:"error", error:String(error)}));
        else if (op.startsWith("repark "))
          await Promise.resolve().then(() => repark(JSON.parse(op.slice(7))))
            .catch(error => report({op:"repark", stage:"error", error:String(error)}));
      }
    } catch {}
    finally {
      polling = false;
      setTimeout(pollPlacement, 1000);
    }
  }
  chrome.runtime.onStartup.addListener(pollPlacement);
  pollPlacement();
})();
