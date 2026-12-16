(() => {
  const name = "parachute-workspace";
  const emit = (kind, detail) => window.dispatchEvent(new CustomEvent(name + ":" + kind, {detail}));
  let enabled = false;
  let port;
  const request = event => {
    try { port?.postMessage(event.detail); } catch {}
  };
  window.addEventListener(name + ":ready", () => { if (enabled) emit("enable"); });
  function connect() {
    if (port) return;
    port = chrome.runtime.connect({name});
    port.onMessage.addListener(onMessage);
    port.onDisconnect.addListener(() => {
      port = null;
      enabled = false;
      window.removeEventListener(name + ":request", request);
      emit("disable");
    });
  }
  function onMessage(message) {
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
  }
  chrome.runtime.onMessage.addListener(message => {
    if (message === "parachute-workspace:reconnect") connect();
  });
  connect();
})();
