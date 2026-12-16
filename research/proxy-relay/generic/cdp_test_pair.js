chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (message !== "test-fixture-pair" || sender.url !== testConfig.fixtureURL ||
      !sender.tab?.active || sender.frameId !== 0 || relaySession) return;
  const session = {...testConfig.bridge, target: {tabId: sender.tab.id}};
  relaySession = session;
  void relayRun(session, respond);
  return true;
});
