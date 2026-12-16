if (location.pathname === "/trial" && location.search === "?role=B" &&
    document.querySelector('meta[name="parachute-cdp-live-test"]')) {
  const tick = setInterval(async () => {
    const state = await fetch("/relay-cdp").then(response => response.text()).catch(() => "");
    if (state !== "go") return;
    clearInterval(tick);
    await chrome.runtime.sendMessage("test-fixture-pair").catch(() => {});
  }, 200);
}
if (location.pathname === "/trial" && location.search === "?role=B" &&
    document.querySelector('meta[name="parachute-cdp-fixture"]')) {
  const poll = setInterval(async () => {
    const state = await fetch("/relay-cdp").then(response => response.text()).catch(() => "");
    if (state !== "go") return;
    clearInterval(poll);
    chrome.runtime.sendMessage("run-fixture");
  }, 200);
  fetch("/trial/event", {method: "POST", body: JSON.stringify({role: "B", kind: "cdp-installed"})}).catch(() => {});
}
