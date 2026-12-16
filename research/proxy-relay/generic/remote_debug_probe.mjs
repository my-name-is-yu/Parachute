import {readFileSync} from "node:fs";
import {join} from "node:path";
import {setTimeout as delay} from "node:timers/promises";

const [profile, fixture, mode = "approval", suppliedPort, hold = "5"] = process.argv.slice(2);
const holdSeconds = Number(hold);
if (!profile || !/^http:\/\/127\.0\.0\.1:\d+\//.test(fixture ?? "") ||
    !["approval", "launch-control"].includes(mode) || !Number.isInteger(holdSeconds) ||
    holdSeconds < 0 || holdSeconds > 120)
  throw new Error("usage: node remote_debug_probe.mjs PROFILE FIXTURE_URL [approval|launch-control] [PORT] [HOLD_SECONDS]");

let filePort, filePath;
try {
  [filePort, filePath] = readFileSync(join(profile, "DevToolsActivePort"), "utf8").trim().split(/\r?\n/);
} catch (error) {
  if (error.code !== "ENOENT" || !suppliedPort) throw error;
}
const port = Number(suppliedPort ?? filePort);
const path = mode === "launch-control" ? filePath : "/devtools/browser";
if (!Number.isInteger(port) || port < 1 || port > 65535 ||
    !/^\/devtools\/browser(?:\/[0-9a-f-]+)?$/.test(path ?? ""))
  throw new Error("Invalid browser endpoint");
console.log(JSON.stringify({mode, port, portFile: Boolean(filePort), awaitingConnection: true}));
const ws = new WebSocket(`ws://127.0.0.1:${port}${path}`);
const deadline = setTimeout(() => {
  console.error("Timed out waiting for the browser or approval");
  process.exit(2);
}, 45_000 + holdSeconds * 1000);
let sequence = 0;
function command(method, params = {}, sessionId) {
  const id = ++sequence;
  return new Promise((resolve, reject) => {
    function onMessage({data}) {
      const message = JSON.parse(data);
      if (message.id !== id) return;
      ws.removeEventListener("message", onMessage);
      if (message.error) reject(new Error(`${method}: ${message.error.message}`));
      else resolve(message.result);
    }
    ws.addEventListener("message", onMessage);
    ws.send(JSON.stringify({id, method, params, sessionId}));
  });
}
try {
  await new Promise((resolve, reject) => {
    ws.addEventListener("open", resolve, {once: true});
    ws.addEventListener("error", () => reject(new Error("Browser WebSocket did not open")), {once: true});
  });
  console.log(JSON.stringify({connected: true}));
  const {targetInfos} = await command("Target.getTargets");
  const pages = targetInfos.filter(target => target.type === "page" && target.url === fixture);
  if (pages.length !== 1) throw new Error("Expected exactly one matching fixture tab");
  const {sessionId} = await command("Target.attachToTarget", {targetId: pages[0].targetId, flatten: true});
  const {result} = await command("Runtime.evaluate", {expression: "({title: document.title, height: innerHeight})",
    returnByValue: true}, sessionId);
  console.log(JSON.stringify({attached: true, fixture: result.value}));
  await delay(holdSeconds * 1000);
  await command("Target.detachFromTarget", {sessionId});
  console.log(JSON.stringify({detached: true}));
} finally {
  clearTimeout(deadline);
  ws.close();
}
