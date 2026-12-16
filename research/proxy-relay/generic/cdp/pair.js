const status = document.getElementById("status");
document.getElementById("pair").addEventListener("change", async event => {
  try {
    const config = JSON.parse(await event.target.files[0].text());
    const [tab] = await chrome.tabs.query({active: true, currentWindow: true});
    const result = await chrome.runtime.sendMessage({connect: config, tabId: tab.id});
    status.value = result.error || "Paired";
  } catch (error) {
    status.value = String(error);
  }
});
document.getElementById("disconnect").addEventListener("click", async () => {
  await chrome.runtime.sendMessage({disconnect: true});
  status.value = "Disconnected";
});
