const assert = require("node:assert/strict");
const fs = require("node:fs");
const {test} = require("node:test");
const vm = require("node:vm");

const worker = fs.readFileSync(__dirname + "/fixture-debugger/worker.js", "utf8");
const origin = "http://127.0.0.1:49316";
const fileURL = origin + "/fixture-download";

for (const inputID of ["openFile", "differentInput"]) {
  test("intercepted file selection is confined to the fixture: " + inputID, async () => {
    const records = [];
    const cdp = [];
    const commands = ["attach", "apiDownload", "interceptChooser", "setFixtureFile", "stop"];
    const event = () => ({addListener(fn) { this.listener = fn; }, removeListener() {}});
    const onEvent = event();
    const chrome = {
      action:{onClicked:event()},
      tabs:{onCreated:event()},
      windows:{onCreated:event()},
      downloads:{
        onCreated:event(), onChanged:event(),
        async download(options) {
          assert.equal(options.url, fileURL);
          assert.equal(options.saveAs, false);
          return 7;
        },
        async search(query) {
          assert.equal(query.id, 7);
          assert.equal(query.state, "complete");
          assert.equal(query.exists, true);
          return [{url:fileURL, filename:"/fixture/extension-download.txt"}];
        }
      },
      debugger:{
        onEvent, async attach() {}, async detach() {},
        async sendCommand(target, method, args) {
          assert.equal(target.tabId, 3);
          cdp.push([method, args]);
          if (method === "Page.setInterceptFileChooserDialog")
            onEvent.listener(target, "Page.fileChooserOpened", {backendNodeId:42});
          if (method === "DOM.describeNode")
            return {node:{nodeName:"INPUT", attributes:["id", inputID]}};
          if (method === "Runtime.evaluate") return {result:{value:true}};
        }
      }
    };
    const operate = vm.runInNewContext(worker + "\noperate", {
      chrome, importScripts() {}, unregisterWorkspace() {}, console,
      async fetch(url, options) {
        if (url.endsWith("/debugger-next")) return {text:async () => commands.shift()};
        records.push(JSON.parse(options.body));
      }
    });
    await operate({id:3, windowId:9}, origin, {aborted:false});
    const sets = cdp.filter(([method]) => method === "DOM.setFileInputFiles");
    const row = records.find(({op}) => op === "setFixtureFile");
    if (inputID === "openFile") {
      assert.deepEqual(JSON.parse(JSON.stringify(sets)), [
        ["DOM.setFileInputFiles", {backendNodeId:42, files:["/fixture/extension-download.txt"]}]
      ]);
      assert.equal(row.value.fixtureContentMatched, true);
    } else {
      assert.deepEqual(sets, []);
      assert.match(row.error, /not the B fixture/);
    }
  });
}
