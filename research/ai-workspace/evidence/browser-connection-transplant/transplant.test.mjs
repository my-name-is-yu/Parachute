import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import test from "node:test";
import {operate} from "./transplant.mjs";

function setup() {
  const tabs = [4, 9].map((id, index) => ({id, url: `http://127.0.0.1:49317/auth/page?tab=${index}#editing`,
    active: index === 1, status: "complete", pinned: false, groupId: -1}));
  const state = new Map(tabs.map(({id}) => [id, {draft: `seed-${id}`, offset: [0, id]}]));
  const normal = {type: "normal", state: "normal", focused: false, width: 640, height: 540};
  const windows = new Map([[1, {...normal, id: 1, left: 850, top: 110, tabs}]]);
  let next = 1;
  const api = {
    windows: {
      get: async id => structuredClone(windows.get(id)),
      create: async properties => {
        const window = {...normal, ...properties, id: ++next, tabs: [{id: 100 + next}]};
        windows.set(next, window);
        return structuredClone(window);
      }
    },
    tabs: {
      move: async (ids, {windowId}) => {
        const prior = windows.get(windowId - 1);
        assert.deepEqual(ids, prior.tabs.map(tab => tab.id));
        windows.get(windowId).tabs.push(...prior.tabs);
        windows.delete(windowId - 1);
        for (const row of state.values()) row.offset = [0, 0];
      },
      remove: async id => {
        const window = windows.get(next);
        window.tabs = window.tabs.filter(tab => tab.id !== id);
      },
      update: async id => {
        for (const tab of windows.get(next).tabs) tab.active = tab.id === id;
      }
    },
    scripting: {
      executeScript: async ({target: {tabId}, args: [, operation, value]}) => {
        const row = state.get(tabId);
        if (operation === "scroll") row.offset = value;
        if (operation === "edit") row.draft = value;
        return [{documentId: `doc-${tabId}`, result: {document: tabId * 100, ...structuredClone(row)}}];
      }
    }
  };
  return {api, tabs};
}

test("park, edit and restore preserve live ordered tabs, documents and scroll without debugger", async () => {
  const {api} = setup();
  const trace = [];
  const report = async row => trace.push(row);
  const park = await operate(api, {op: "park", windowId: 1, frame: [-1250, 40, 640, 540]}, report);
  const edit = await operate(api, {op: "edit", windowId: park.windowId, draft: "draft on V K1"}, report);
  const restore = await operate(api, {op: "restore", windowId: park.windowId, frame: [850, 110, 640, 540]}, report);
  assert.deepEqual([park.windowId, restore.windowId], [2, 3]);
  assert.deepEqual(restore.tabs, [{id: 4, active: false}, {id: 9, active: true}]);
  assert.deepEqual(restore.documents, [park.documents[0], edit.changed]);
  assert.deepEqual(restore.frame, [850, 110, 640, 540]);
  assert.deepEqual(trace.map(row => row.stage), ["source", "created", "source", "source", "created"]);
});

test("rejects a source with a non-fixture tab before scripting or window creation", async () => {
  const {api, tabs} = setup();
  tabs[0].url = "http://127.0.0.1:49317/other";
  delete api.scripting;
  delete api.windows.create;
  await assert.rejects(operate(api, {op: "park", windowId: 1}, () => {}), /not an inactive synthetic fixture/);
});

test("extension has no debugger permission", () => {
  const manifest = JSON.parse(readFileSync(new URL("./manifest.json", import.meta.url), "utf8"));
  assert.ok(!manifest.permissions.includes("debugger"));
});
