import test from "node:test";
import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import {
  alignToRepeat,
  completionFields,
  formatRepeat,
  nextRepeat,
  parseRepeat,
  rebaseRepeat,
} from "../src/repeat.js";
import { TaskStore } from "../src/tasks.js";

const cases = JSON.parse(
  await readFile(new URL("../../test/repeat_cases.json", import.meta.url)),
);

test("Repeat rules match the desktop app and the server", () => {
  for (const [rule, from, after, expected] of cases.next)
    assert.deepEqual(
      nextRepeat(rule, new Date(from), new Date(after)),
      new Date(expected),
      `${rule} after ${after}`,
    );
  for (const rule of cases.invalid) assert.equal(parseRepeat(rule), null, rule);
  for (const [rule, label] of cases.label)
    assert.equal(formatRepeat(rule), label);
});

test("A new date keeps the rule sensible", () => {
  const friday = new Date(2027, 0, 1, 9);
  assert.equal(rebaseRepeat("2w:1", friday), "2w:5");
  assert.equal(rebaseRepeat("2w:14", friday), "2w:14");
  assert.equal(rebaseRepeat("1m:31", friday), "1m:1");
  assert.deepEqual(alignToRepeat("2w:1", friday), new Date(2027, 0, 4, 9));
});

test("Finishing a repeating task moves it on and counts for the day", () => {
  const now = new Date();
  const due = new Date(now.getTime() - 3600000);
  due.setSeconds(0, 0);
  const id = "bbbbbbbbbbbbbbb";
  const store = new TaskStore("aaaaaaaaaaaaaaa", null, {
    getItem: () => null,
    setItem() {},
  });
  store.edit(id, { title: "Bins", remind_at: due.toISOString(), repeat: "2w:1234567" }, "POST");
  const fields = completionFields(store.tasks[0], due, now);
  assert.equal(fields.is_completed, undefined);
  store.edit(id, fields);
  assert.ok(new Date(store.tasks[0].remind_at) > now);
  assert.ok(!store.tasks[0].is_completed);
  assert.equal(store.dailyProgress(now).completed, 1);
  store.edit(id, { completed_at: "", remind_at: due.toISOString() });
  assert.equal(store.dailyProgress(now).completed, 0);
  assert.equal(completionFields({ repeat: "" }, due, now).is_completed, true);
});

test("Every script is saved on the device, or Halo could not open offline", async () => {
  const worker = await readFile(new URL("../sw.js", import.meta.url), "utf8");
  for (const name of await readdir(new URL("../src/", import.meta.url)))
    assert.ok(worker.includes(`"/src/${name}"`), name);
});
