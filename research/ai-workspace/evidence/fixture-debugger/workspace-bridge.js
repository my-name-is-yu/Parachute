(() => {
  const name = "parachute-workspace";
  const port = chrome.runtime.connect({name});
  const emit = (kind, detail) => window.dispatchEvent(new CustomEvent(name + ":" + kind, {detail}));
  let enabled = false;
  const request = event => {
    try { port.postMessage(event.detail); } catch {}
  };
  window.addEventListener(name + ":ready", () => { if (enabled) emit("enable"); });
  port.onMessage.addListener(message => {
    if (message.op === "enable") {
      enabled = true;
      window.addEventListener(name + ":request", request);
      emit("enable");
    } else if (message.op === "closed") {
      emit("closed", message.id);
    } else if (message.op === "deliver" &&
        (message.targetOrigin === "*" || message.targetOrigin === window.origin)) {
      window.dispatchEvent(new MessageEvent("message", {data:message.data, origin:message.origin}));
    }
  });
  port.onDisconnect.addListener(() => {
    enabled = false;
    window.removeEventListener(name + ":request", request);
    emit("disable");
  });
})();
