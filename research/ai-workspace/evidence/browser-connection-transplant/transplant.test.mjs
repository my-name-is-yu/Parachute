import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import test from "node:test";
import {operate} from "./transplant.mjs";

function setup({failMoving} = {}) {
  const tabs = [4, 9].map((id, index) => ({id, url: `http://127.0.0.1:49317/auth/page?tab=${index}#editing`,
    active: index === 1, status: "complete", pinned: false, groupId: -1}));
  const state = new Map(tabs.map(({id}) => [id, {draft: `seed-${id}`, offset: [0, id]}]));
  const normal = {type: "normal", state: "normal", focused: false, width: 640, height: 540};
  const windows = new Map([[1, {...normal, id: 1, left: 850, top: 110, tabs}]]);
  const calls = [];
  let nextTab = 500;
  let next = 1;
  const api = {
    windows: {
      get: async id => structuredClone(windows.get(id)),
      remove: async id => {
        calls.push(["close", ...windows.get(id).tabs.map(tab => tab.id)]);
        windows.delete(id);
      },
      create: async properties => {
        const window = {...normal, ...properties, id: ++next, tabs: [{id: 100 + next}]};
        windows.set(next, window);
        return structuredClone(window);
      }
    },
    tabs: {
      create: async ({windowId, url, active}) => {
        const tab = {id: nextTab++, url, active};
        windows.get(windowId).tabs.push(tab);
        calls.push(["keeper", tab.id]);
        return tab;
      },
      move: async (ids, {windowId}) => {
        const prior = windows.get(windowId - 1);
        assert.ok(prior, "source disappeared before transfer");
        calls.push(["move", ...ids]);
        if (ids.includes(failMoving)) throw new Error("injected move failure");
        const moving = ids.map(id => prior.tabs.find(tab => tab.id === id));
        assert.ok(moving.every(Boolean));
        windows.get(windowId).tabs.push(...moving);
        prior.tabs = prior.tabs.filter(tab => !ids.includes(tab.id));
        if (!prior.tabs.length) windows.delete(windowId - 1);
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
  return {api, tabs, windows, calls};
}

test("park, edit and restore preserve live ordered tabs, documents and scroll without debugger", async () => {
  const {api} = setup();
  const trace = [];
  const report = async row => trace.push(row);
  const park = await operate(api, {op: "park", windowId: 1, frame: [-1250, 40, 640, 540]}, report);
  const edit = await operate(api, {op: "edit", windowId: park.windowId, draft: "draft on V K1"}, report);
  assert.ok(Number.isFinite(edit.editSentEpochMs));
  const restore = await operate(api, {op: "restore", windowId: park.windowId, frame: [850, 110, 640, 540]}, report);
  assert.deepEqual([park.windowId, restore.windowId], [2, 3]);
  assert.deepEqual(restore.tabs, [{id: 4, active: false}, {id: 9, active: true}]);
  assert.deepEqual(restore.documents, [park.documents[0], edit.changed]);
  assert.deepEqual(restore.frame, [850, 110, 640, 540]);
  assert.deepEqual(trace.map(row => row.stage), ["source", "created", "source", "source", "created"]);
});

const keeperPark = {op: "park", variant: "keeper-close", windowId: 1, frame: [-1250, 40, 640, 540]};

test("keeper variant closes exactly the source that contains only its own blank tab", async () => {
  const {api, calls, windows} = setup();
  const parked = await operate(api, keeperPark, () => {});
  assert.deepEqual(calls, [["keeper", 500], ["move", 4], ["move", 9], ["close", 500]]);
  assert.equal(windows.has(1), false);
  assert.deepEqual(parked.tabs.map(tab => tab.id), [4, 9]);
});

test("keeper variant does not close the source when the final live move fails", async () => {
  const {api, calls, windows} = setup({failMoving: 9});
  await assert.rejects(operate(api, keeperPark, () => {}), /injected move failure/);
  assert.deepEqual(calls, [["keeper", 500], ["move", 4], ["move", 9]]);
  assert.deepEqual(windows.get(1).tabs.map(tab => tab.id), [9, 500]);
});

test("same-tick move and close cannot guarantee identity when either operation races", async () => {
  const {api, calls, windows} = setup();
  await api.windows.create({left: -1250, top: 40});
  await api.tabs.move([4], {windowId: 2});
  const moveLast = async () => {
    await Promise.resolve();
    return api.tabs.move([9], {windowId: 2});
  };
  const [move, close] = await Promise.allSettled([moveLast(), api.windows.remove(1)]);
  assert.equal(move.status, "rejected");
  assert.equal(close.status, "fulfilled");
  assert.deepEqual(calls.at(-1), ["close", 9]);
  assert.deepEqual(windows.get(2).tabs.map(tab => tab.id), [102, 4]);
  await assert.rejects(operate(api, {...keeperPark, variant: "same-tick"}, () => {}), /Invalid command/);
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
