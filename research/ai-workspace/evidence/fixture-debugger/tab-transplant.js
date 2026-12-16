(() => {
  const origin = "http://127.0.0.1:49317";
  const fixture = origin + "/trial?role=F&transplant=";
  const physical = {left:850, top:110, width:640, height:540};
  const virtual = {...physical, left:-1170, top:135};
  const shape = ({id, focused, left, top, width, height, tabs}) => ({
    id, focused, frame:[left, top, width, height],
    tabs:tabs.map(({id, index, active}) => ({id,index,active}))
  });
  const report = row => fetch(origin + "/debugger-result", {
    method:"POST", body:JSON.stringify({...row, at:Date.now()})
  });
  const readTab = tabId => ({tabId});
  async function evaluate(tabId, expression) {
    const result = await chrome.debugger.sendCommand(readTab(tabId), "Runtime.evaluate",
      {expression, returnByValue:true, awaitPromise:true});
    if (result.exceptionDetails) throw new Error(result.exceptionDetails.text);
    return result.result.value;
  }
  async function source() {
    const windows = await chrome.windows.getAll({populate:true, windowTypes:["normal"]});
    const matches = windows.filter(w => w.tabs.length && w.tabs.every(tab => tab.url?.startsWith(fixture)));
    if (matches.length !== 1) throw new Error("Expected one synthetic source window");
    return matches[0];
  }
  const snapshot = `({form:entry.value, scroll:scrollY, js:window.transplantState,
    session:sessionStorage.getItem("transplant"), cookie:document.cookie.includes("transplant=synthetic"),
    history:history.state?.step, length:history.length, hash:location.hash})`;
  async function states(tabs) {
    return Promise.all(tabs.map(async ({id}) => ({id, ...await evaluate(id, snapshot)})));
  }
  let attached = [];
  async function seed(w) {
    for (const id of attached) await chrome.debugger.detach(readTab(id)).catch(() => {});
    attached = [];
    for (const tab of w.tabs) {
      await chrome.debugger.attach(readTab(tab.id), "1.3");
      attached.push(tab.id);
      await evaluate(tab.id, `entry.value="form-${tab.id}"; scrollTo(0,165);
        window.transplantState={token:"live-${tab.id}"};
        sessionStorage.setItem("transplant","login-${tab.id}"); document.cookie="transplant=synthetic; SameSite=Lax";
        history.replaceState({step:0},"","#zero"); history.pushState({step:1},"","#one");
        history.pushState({step:2},"","#two"); true`);
    }
    return {window:shape(w), states:await states(w.tabs)};
  }
  async function historyCheck(tabs) {
    const travel = `(async()=>{const step=direction=>new Promise((resolve,reject)=>{
      const timeout=setTimeout(()=>reject(new Error("history timed out")),1400);
      addEventListener("popstate",event=>{clearTimeout(timeout);resolve(event.state?.step)},{once:true});
      history[direction]();
    }); return [await step("back"),await step("forward")];})()`;
    return Promise.all(tabs.map(async ({id}) => ({id, steps:await evaluate(id, travel)})));
  }
  async function move(w, op) {
    const bounds = op.startsWith("restore") ? physical : virtual;
    const active = w.tabs.find(tab => tab.active);
    const ids = w.tabs.map(tab => tab.id);
    const preserve = op.endsWith("Preserve") || op.endsWith("Conceal");
    const offsets = preserve ? await Promise.all(ids.map(id => evaluate(id, "[scrollX, scrollY]"))) : [];
    const sourceBlank = op.endsWith("Conceal")
      ? await chrome.tabs.create({windowId:w.id, active:true, url:"about:blank"}) : null;
    if (sourceBlank) await report({op, stage:"source-blank-selected"});
    const to = await chrome.windows.create({...bounds, focused:false, url:"about:blank"});
    const blank = to.tabs[0].id;
    await report({op, stage:"created", value:shape(to)});
    if (op.endsWith("ActiveFirst")) {
      await chrome.tabs.move(active.id, {windowId:to.id, index:active.index+1});
      for (const tab of w.tabs) if (tab.id !== active.id)
        await chrome.tabs.move(tab.id, {windowId:to.id, index:tab.index+1});
    } else {
      await chrome.tabs.move(ids, {windowId:to.id, index:-1});
    }
    if (sourceBlank) await chrome.tabs.remove(sourceBlank.id);
    await chrome.tabs.remove(blank);
    const beforeActivation = shape(await chrome.windows.get(to.id,{populate:true}));
    if (!beforeActivation.tabs.find(tab => tab.id === active.id)?.active)
      await chrome.tabs.update(active.id,{active:true});
    let offsetsBeforeRepair, offsetsAfterRepair;
    if (preserve) {
      const readOffsets = () => Promise.all(ids.map(id => evaluate(id, "[scrollX, scrollY]")));
      offsetsBeforeRepair = await readOffsets();
      await Promise.all(ids.map((id,i) => evaluate(id,
        `scrollTo({left:${offsets[i][0]},top:${offsets[i][1]},behavior:"instant"}); true`)));
      offsetsAfterRepair = await readOffsets();
    }
    const window = shape(await chrome.windows.get(to.id,{populate:true}));
    const sourceClosed = await chrome.windows.get(w.id).then(() => false, () => true);
    return {window, beforeActivation, sourceClosed, offsets, offsetsBeforeRepair, offsetsAfterRepair};
  }
  async function operate(op) {
    try {
      const w = await source();
      await report({op, stage:"matched", before:shape(w)});
      const issuedAt = Date.now();
      const value = op === "seed" ? await seed(w) :
        op === "read" ? {window:shape(w), states:await states(w.tabs), history:await historyCheck(w.tabs)} :
        await move(w,op);
      await report({op, stage:"done", issuedAt, value});
    } catch (error) {
      await report({op, stage:"error", error:String(error)});
    }
  }
  async function poll() {
    try {
      while (true) {
        const response = await fetch(origin + "/debugger-next", {signal:AbortSignal.timeout(8000)});
        const op = await response.text();
        if (["seed","read","parkAll","parkActiveFirst","restoreAll","restoreActiveFirst",
             "parkPreserve","restorePreserve","parkConceal"].includes(op))
          await operate(op);
      }
    } catch {} finally { setTimeout(poll, 1000); }
  }
  poll();
})();
