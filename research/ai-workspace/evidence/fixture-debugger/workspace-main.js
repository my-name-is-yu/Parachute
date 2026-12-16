(() => {
  const portName = "parachute-workspace";
  const nativeOpen = window.open;
  const emit = (kind, detail = {}) => window.dispatchEvent(new CustomEvent(portName + ":" + kind, {detail}));
  const proxies = new Map();
  let nextId = 0;
  const requestedURL = value => {
    const url = URL.parse(value || "about:blank", document.baseURI);
    return url && (url.href === "about:blank" || ["https:", "http:"].includes(url.protocol))
      ? url.href : null;
  };
  function openTab(url, noopener) {
    const id = ++nextId;
    const send = (op, fields = {}) => emit("request", {op, id, ...fields});
    let closed = false;
    const setLocation = value => {
      const href = requestedURL(value);
      if (!closed && href) send("navigate", {url:href});
    };
    const location = {assign:setLocation, replace:setLocation, set href(value) { setLocation(value); }};
    const proxy = {
      get closed() { return closed; },
      get location() { return location; },
      set location(value) { setLocation(value); },
      close() { if (!closed) send("close"); closed = true; proxies.delete(id); },
      postMessage(data, targetOrigin = "/") {
        if (typeof targetOrigin === "object") targetOrigin = targetOrigin.targetOrigin ?? "/";
        const origin = targetOrigin === "/" ? window.origin
          : targetOrigin === "*" ? "*" : new URL(targetOrigin).origin;
        if (!closed) send("message", {data:structuredClone(data), targetOrigin:origin});
      }
    };
    proxies.set(id, () => { closed = true; });
    send("open", {url});
    return noopener ? null : proxy;
  }
  function activate(event) {
    const anchor = event.composedPath().find(node => node instanceof HTMLAnchorElement);
    if (event.defaultPrevented || anchor?.target.toLowerCase() !== "_blank" || anchor.hasAttribute("download")) return;
    const url = requestedURL(anchor.href);
    if (url && event.cancelable) {
      event.preventDefault();
      openTab(url, true);
    }
  }
  function routedOpen(destination, target = "_blank", features = "") {
    const url = requestedURL(destination);
    if (!url || /^_(self|parent|top)$/i.test(target)) return Reflect.apply(nativeOpen, this, arguments);
    return openTab(url, /(?:^|[,\s])(noopener|noreferrer)(?:$|[,\s]|=(yes|1|true)(?:$|[,\s]))/i.test(features));
  }
  const enable = () => {
    if (window.open === nativeOpen) window.open = routedOpen;
    window.addEventListener("click", activate, true);
    window.addEventListener("auxclick", activate, true);
  };
  window.addEventListener(portName + ":enable", enable);
  window.addEventListener(portName + ":disable", () => {
    if (window.open === routedOpen) window.open = nativeOpen;
    window.removeEventListener("click", activate, true);
    window.removeEventListener("auxclick", activate, true);
    for (const close of proxies.values()) close();
    proxies.clear();
  });
  window.addEventListener(portName + ":closed", event => {
    proxies.get(event.detail)?.();
    proxies.delete(event.detail);
  });
  emit("ready");
})();
