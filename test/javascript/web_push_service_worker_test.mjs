import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import vm from "node:vm";

const source = await readFile(
  new URL("../../app/views/pwa/service-worker.js", import.meta.url),
  "utf8",
);

function worker(windows = []) {
  const handlers = new Map();
  const shown = [];
  const opened = [];
  const self = {
    location: { origin: "https://sure.example" },
    addEventListener: (name, handler) => handlers.set(name, handler),
    registration: {
      showNotification: async (title, options) => shown.push({ title, options }),
    },
    clients: {
      matchAll: async () => windows,
      openWindow: async (url) => opened.push(url),
    },
  };
  const reported = [];
  const fetch = async (url, options) => {
    reported.push({ url, body: JSON.parse(options.body) });
    return { ok: true };
  };
  vm.runInNewContext(source, { self, URL, fetch, JSON, Promise });
  return { handlers, shown, opened, reported };
}

async function dispatch(worker, name, event) {
  const handler = worker.handlers.get(name);
  assert.equal(typeof handler, "function", `${name} handler must be registered`);
  let completion;
  handler({ ...event, waitUntil: (promise) => { completion = promise; } });
  assert.equal(typeof completion?.then, "function", `${name} must keep the worker alive`);
  await completion;
}

test("a push visibly displays its generic server-localized message", async () => {
  const state = worker();
  const path = "/insights#insight_123e4567-e89b-12d3-a456-426614174000";
  await dispatch(state, "push", {
    data: { json: () => ({ title: "Sure", body: "A new financial alert is available.", data: { path } }) },
  });
  assert.equal(state.shown.length, 1);
  assert.equal(state.shown[0].title, "Sure");
  assert.equal(state.shown[0].options.body, "A new financial alert is available.");
  assert.equal(state.shown[0].options.data.path, path);
});

test("notification titles respect the server product name", async () => {
  const state = worker();
  await dispatch(state, "push", {
    data: { json: () => ({ title: "Sure Community", body: "A new financial alert is available." }) },
  });
  assert.equal(state.shown[0].title, "Sure Community");
});

test("an empty or malformed push still displays a visible notification", async () => {
  for (const data of [undefined, { json: () => { throw new SyntaxError("bad payload"); } }]) {
    const state = worker();
    await dispatch(state, "push", { data });
    assert.equal(state.shown.length, 1);
    assert.equal(state.shown[0].title, "Sure");
  }
});

test("notification clicks only open pages of Sure itself", async () => {
  for (const path of ["https://evil.example/insights", "//evil.example/insights", "javascript:alert(1)", undefined]) {
    const state = worker();
    let closed = false;
    await dispatch(state, "notificationclick", {
      notification: { data: { path }, close: () => { closed = true; } },
    });
    assert.equal(closed, true);
    assert.equal(state.opened.length, 1);
    const destination = new URL(state.opened[0], "https://sure.example");
    assert.equal(destination.origin, "https://sure.example");
    assert.equal(destination.pathname, "/insights");
  }
});

test("a daily notification opens its page and reports the press", async () => {
  const state = worker();
  await dispatch(state, "push", {
    data: { json: () => ({ title: "Way over budget: Dining out", data: { path: "/budgets/nov-2026", opened: "signed-id" } }) },
  });
  const { data } = state.shown[0].options;
  await dispatch(state, "notificationclick", { notification: { data, close() {} } });
  assert.deepEqual(state.opened, ["https://sure.example/budgets/nov-2026"]);
  assert.deepEqual(state.reported, [{ url: "/daily_notification_opens", body: { token: "signed-id" } }]);
});

test("an open Sure window goes to the notification's page", async () => {
  const calls = [];
  const state = worker([{ url: "https://sure.example/accounts", navigate: async (url) => calls.push(url), focus: async () => calls.push("focus") }]);
  await dispatch(state, "notificationclick", { notification: { data: { path: "/bills" }, close() {} } });
  assert.deepEqual(calls, ["https://sure.example/bills", "focus"]);
  assert.equal(state.opened.length, 0);
  assert.equal(state.reported.length, 0);
});

test("notification clicks retain the valid insight anchor", async () => {
  const state = worker();
  const path = "/insights#insight_123e4567-e89b-12d3-a456-426614174000";
  await dispatch(state, "notificationclick", {
    notification: { data: { path }, close: () => {} },
  });
  assert.equal(new URL(state.opened[0], "https://sure.example").hash,
    "#insight_123e4567-e89b-12d3-a456-426614174000");
});

test("notification clicks navigate and focus the existing insights window", async () => {
  const calls = [];
  const path = "/insights#insight_123e4567-e89b-12d3-a456-426614174000";
  const state = worker([{ url: "https://sure.example/insights", navigate: async (url) => calls.push(url), focus: async () => calls.push("focus") }]);
  await dispatch(state, "notificationclick", { notification: { data: { path }, close() {} } });
  assert.deepEqual(calls, [`https://sure.example${path}`, "focus"]);
  assert.equal(state.opened.length, 0);
});

test("failed existing-window navigation falls back to a new insight window", async () => {
  let focused = false;
  const state = worker([{ url: "https://sure.example/insights", navigate: async () => { throw new Error("Window closed"); }, focus: async () => { focused = true; } }]);
  await dispatch(state, "notificationclick", { notification: { data: { path: "/insights" }, close() {} } });
  assert.equal(focused, false);
  assert.deepEqual(state.opened, ["https://sure.example/insights"]);
});
