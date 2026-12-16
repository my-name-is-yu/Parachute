const workspaces = new Map();

function isWorkspaceURL(value, origin) {
  const url = URL.parse(value);
  return !!url && (url.origin === origin ||
    (url.protocol === "https:" &&
      (/(^|\.)(wikipedia|wiktionary)\.org$/.test(url.hostname) || url.hostname === "donate.wikimedia.org")));
}

function isWorkspaceWindow(id) {
  return workspaces.has(id);
}

function registerWorkspace(id, origin) {
  if (!workspaces.has(id)) workspaces.set(id, {origin, ports:new Set(), children:new Map()});
  return id;
}

function unregisterWorkspace(id) {
  const workspace = workspaces.get(id);
  if (!workspace) return;
  workspaces.delete(id);
  for (const port of workspace.ports) port.disconnect();
}

chrome.runtime.onConnect.addListener(port => {
  if (port.name !== "parachute-workspace") return;
  const sender = port.sender;
  const source = sender.tab;
  const workspace = workspaces.get(source?.windowId);
  if (!workspace ||
      !(isWorkspaceURL(sender.url, workspace.origin) || isWorkspaceURL(sender.origin, workspace.origin))) {
    port.disconnect();
    return;
  }
  const {origin, ports, children} = workspace;
  const owned = new Map();
  let connected = true;
  let queue = Promise.resolve();
  ports.add(port);
  port.onDisconnect.addListener(() => {
    connected = false;
    ports.delete(port);
    for (const child of owned.values()) children.delete(child);
  });
  port.onMessage.addListener(message => {
    queue = queue.then(async () => {
      const {op, id, url} = message;
      if (!connected || !Number.isSafeInteger(id) || id < 1 ||
          workspaces.get(source.windowId) !== workspace ||
          (await chrome.tabs.get(source.id)).windowId !== source.windowId) return;
      if (op === "open") {
        if (owned.has(id) || children.size >= 20 ||
            !(url === "about:blank" || isWorkspaceURL(url, origin))) {
          port.postMessage({op:"closed", id});
          return;
        }
        const child = await chrome.tabs.create({windowId:source.windowId, url, active:false});
        if (!connected) return;
        owned.set(id, child.id);
        children.set(child.id, () => {
          owned.delete(id);
          if (connected) port.postMessage({op:"closed", id});
        });
        return;
      }
      if (!owned.has(id)) return;
      const child = await chrome.tabs.get(owned.get(id));
      if (child.windowId !== source.windowId) return;
      if (op === "close") return chrome.tabs.remove(child.id);
      if (op === "navigate" && isWorkspaceURL(url, origin)) return chrome.tabs.update(child.id, {url});
      if (op === "message") {
        const {targetOrigin, data} = message;
        for (const target of ports) {
          if (target.sender.tab?.id === child.id && target.sender.frameId === 0 &&
              (targetOrigin === "*" || targetOrigin === target.sender.origin)) {
            target.postMessage({op:"deliver", data, targetOrigin, origin:sender.origin});
          }
        }
      }
    }).catch(error => console.warn("Workspace routing", String(error)));
  });
  port.postMessage({op:"enable"});
});

chrome.tabs.onRemoved.addListener(id => {
  for (const {children} of workspaces.values()) {
    children.get(id)?.();
    children.delete(id);
  }
});
