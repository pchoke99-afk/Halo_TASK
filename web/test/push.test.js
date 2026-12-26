import test from "node:test";
import assert from "node:assert/strict";
import { Push } from "../src/push.js";

function setup({ answer = "granted", existingKey } = {}) {
  const calls = [];
  const values = new Map();
  const make = (key) => ({
    endpoint: `https://web.push.apple.com/${key.join("")}`,
    options: { applicationServerKey: new Uint8Array(key).buffer },
    toJSON() {
      return { endpoint: this.endpoint, keys: { p256dh: "p", auth: "a" } };
    },
    async unsubscribe() {
      calls.push("unsubscribed");
      current = null;
    },
  });
  let current = existingKey ? make(existingKey) : null;
  const pushManager = {
    getSubscription: async () => current,
    subscribe: async ({ applicationServerKey, userVisibleOnly }) => {
      assert.equal(userVisibleOnly, true);
      return (current = make([...applicationServerKey]));
    },
  };
  const Notification = {
    permission: "default",
    requestPermission: async () => (Notification.permission = answer),
  };
  const push = new Push(
    async (path, options) => {
      calls.push([path, options?.body?.endpoint]);
      return path === "/push/key" ? { key: "AQID" } : { ok: true };
    },
    {
      browser: {
        navigator: {
          userAgent: "iPhone",
          serviceWorker: { ready: Promise.resolve({ pushManager }) },
        },
        PushManager: class {},
        Notification,
      },
      storage: {
        getItem: (key) => values.get(key) ?? null,
        setItem: (key, value) => values.set(key, value),
        removeItem: (key) => values.delete(key),
      },
    },
  );
  return { push, calls };
}
const device = "https://web.push.apple.com/123";

test("Turning on notifications registers this device", async () => {
  const { push, calls } = setup();
  await push.enable("alice");
  assert.deepEqual(calls, [
    ["/push/key", undefined],
    ["/push/subscribe", device],
  ]);
  assert.equal(push.enabledFor("alice"), true);
  assert.equal(push.enabledFor("bob"), false);
});

test("Denied permission contacts nothing", async () => {
  const { push, calls } = setup({ answer: "denied" });
  await assert.rejects(push.enable("alice"), /blocked/);
  assert.deepEqual(calls, []);
  assert.equal(push.blocked, true);
});

test("A new server key replaces the old subscription", async () => {
  const { push, calls } = setup({ existingKey: [9] });
  await push.enable("alice");
  assert.equal(calls[1], "unsubscribed");
  assert.deepEqual(calls[2], ["/push/subscribe", device]);
});

test("Another account signing in stops the previous account's reminders", async () => {
  const { push, calls } = setup();
  await push.enable("alice");
  calls.length = 0;
  await push.resume("alice");
  assert.deepEqual(calls.at(-1), ["/push/subscribe", device]);
  calls.length = 0;
  await push.resume("bob");
  assert.deepEqual(calls, ["unsubscribed", ["/push/unsubscribe", device]]);
});

test("iPhone needs the Home Screen app", () => {
  const { push } = setup();
  assert.equal(push.needsHomeScreen, true);
  push.browser.navigator.standalone = true;
  assert.equal(push.needsHomeScreen, false);
});
