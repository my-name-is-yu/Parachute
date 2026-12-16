const [port, action, role, ...args] = process.argv.slice(2);
if (!/^\d+$/.test(port)) throw Error("Invalid loopback port");
const http = "http://127.0.0.1:" + port;
const targets = await (await fetch(http + "/json/list")).json();
const target = targets.find(t => URL.canParse(t.url) && new URL(t.url).searchParams.get("role") === role);
if (!target && !["new", "trace"].includes(action)) throw Error("Fixture target not found: " + role);
const ws = new WebSocket(target?.webSocketDebuggerUrl ??
  (await (await fetch(http + "/json/version")).json()).webSocketDebuggerUrl);
const pending = new Map();
let nextID = 0;
ws.addEventListener("message", ({data}) => {
  const {id, result, error} = JSON.parse(data);
  pending.get(id)?.(error ?? result);
  pending.delete(id);
});
const timeout = setTimeout(() => process.exit(2), 5000);
await new Promise((resolve, reject) => {
  ws.addEventListener("open", resolve, {once:true});
  ws.addEventListener("error", reject, {once:true});
});
function command(method, params) {
  return new Promise(resolve => {
    const id = ++nextID;
    pending.set(id, resolve);
    ws.send(JSON.stringify({id, method, params}));
  }).then(result => {
    if (result.code !== undefined) throw Error(method + ": " + result.message);
    return result;
  });
}
try {
  if (action === "new") {
    await command("Target.createTarget", {url:args[0], newWindow:true});
  } else if (action === "bounds") {
    const {windowId} = await command("Browser.getWindowForTarget");
    const bounds = args.length === 1 ? {windowState:args[0]}
      : Object.fromEntries(["left","top","width","height"].map((k,i) => [k, Number(args[i])]));
    await command("Browser.setWindowBounds", {windowId, bounds});
    console.log(JSON.stringify(await command("Browser.getWindowForTarget")));
  } else if (action === "snap") {
    const {writeFile} = await import("node:fs/promises");
    for (const path of args) {
      const {data} = await command("Page.captureScreenshot", {format:"png"});
      await writeFile(path, Buffer.from(data, "base64"));
      await new Promise(resolve => setTimeout(resolve, 240));
    }
  } else if (action === "viewport") {
    const {result} = await command("Runtime.evaluate", {
      expression:"({width:innerWidth,height:innerHeight})", returnByValue:true
    });
    console.log(JSON.stringify(result.value));
  } else if (action === "trace") {
    const {writeFile} = await import("node:fs/promises");
    const events = [];
    const finished = new Promise(resolve => {
      ws.addEventListener("message", ({data}) => {
        const {method, params} = JSON.parse(data);
        if (method === "Tracing.dataCollected") events.push(...params.value);
        if (method === "Tracing.tracingComplete") resolve();
      });
    });
    const deadline = setTimeout(() => process.exit(2), 12000);
    clearTimeout(timeout);
    try {
      await command("Tracing.start", {categories:"blink.user_timing,cc,viz", transferMode:"ReportEvents"});
      console.log("trace-ready");
      await new Promise(resolve => setTimeout(resolve, Number(args[1])));
      await command("Tracing.end");
      await finished;
      await writeFile(args[0], JSON.stringify(events));
    } finally {
      clearTimeout(deadline);
    }
  }
} finally {
  clearTimeout(timeout);
  ws.close();
}
