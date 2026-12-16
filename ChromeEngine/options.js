const pairing = document.querySelector("#pairing");
const status = document.querySelector("#status");
document.querySelector("form").addEventListener("submit", async event => {
  event.preventDefault();
  const value = pairing.value.trim();
  pairing.value = "";
  try {
    const {error} = await chrome.runtime.sendMessage({pairing:value});
    status.textContent = error || "Connected. Use Parachute to register a parked Chrome window.";
  } catch {
    status.textContent = "Could not connect.";
  }
});
document.querySelector("#disconnect").addEventListener("click", async () => {
  await chrome.runtime.sendMessage({stop:true});
  status.textContent = "Disconnected.";
});
