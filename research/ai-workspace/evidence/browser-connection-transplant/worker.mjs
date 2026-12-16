import {lab, operate} from "./transplant.mjs";

const report = row => fetch(lab + "/debugger-result", {method: "POST", body: JSON.stringify(row)});

async function poll() {
  try {
    while (true) {
      const response = await fetch(lab + "/debugger-next", {signal: AbortSignal.timeout(8000)});
      if (!response.ok) return;
      const body = await response.text();
      if (body === "wait") continue;
      const command = JSON.parse(body);
      const trace = row => report({...row, seq: command.seq, workerMs: Date.now()});
      try {
        const result = await operate(chrome, command, trace);
        await trace({stage: "done", op: command.op, ...result});
      } catch (error) {
        await trace({stage: "error", op: command.op, error: String(error)});
      }
    }
  } catch {}
}

let running;
function start() {
  running ??= poll().finally(() => { running = undefined; });
}
chrome.alarms.onAlarm.addListener(start);
chrome.alarms.create("fixture", {periodInMinutes: 0.5});
start();
