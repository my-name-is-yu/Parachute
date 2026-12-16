function fixtureHooks(url, popupURL) {
  if (location.href !== url || window.top !== window) return;
  const open = window.open;
  const click = event => {
    const anchor = event.target.closest?.("a");
    if (anchor?.target?.toLowerCase() !== "_blank" || anchor.href !== popupURL) return;
    event.preventDefault();
    window.fixtureRoute("blank");
  };
  window.addEventListener("click", click, true);
  window.open = function (destination, ...args) {
    if (URL.parse(destination, location.href)?.href !== popupURL) {
      return Reflect.apply(open, this, [destination, ...args]);
    }
    window.fixtureRoute("open");
    return null;
  };
  let neutralize = false;
  const beforeunload = event => {
    if (neutralize) {
      event.stopImmediatePropagation();
      window.fixtureRoute("beforeunload-blocked");
    }
  };
  window.addEventListener("beforeunload", beforeunload, true);
  window.fixtureDocumentPolicy = enabled => { neutralize = enabled; };
  window.fixtureRestoreHooks = () => {
    window.open = open;
    window.removeEventListener("click", click, true);
    window.removeEventListener("beforeunload", beforeunload, true);
    delete window.fixtureDocumentPolicy;
    delete window.fixtureRestoreHooks;
  };
}
