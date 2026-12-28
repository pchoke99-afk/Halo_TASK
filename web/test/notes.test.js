import test from "node:test";
import assert from "node:assert/strict";
import { TaskStore, groupTasks, isSettled, listNotes } from "../src/tasks.js";

const user = "aaaaaaaaaaaaaaa";

test("Notes stay out of every task list, newest first", () => {
  const tasks = [
    { id: "task" },
    { id: "older", is_note: true, created: "2026-01-01" },
    { id: "newer", is_note: true, created: "2026-02-01", is_completed: true },
    { id: "unsynced", is_note: true },
  ];
  const ids = (list) => list.map(({ id }) => id);
  assert.deepEqual(ids(Object.values(groupTasks(tasks)).flat()), ["task"]);
  assert.deepEqual(ids(listNotes(tasks)), ["unsynced", "newer", "older"]);
  assert.equal(isSettled(tasks[1]), true);
});

test("Turning a task into a note reaches the server", async () => {
  const id = "bbbbbbbbbbbbbbb";
  let row = { id, user, title: "Wi-Fi", is_note: false, updated: "1" };
  const api = async (path, { method, body } = {}) => {
    if (path.includes("?")) return { items: [row], totalPages: 1 };
    if (method === "PATCH") row = { ...row, ...body, updated: "2" };
    return row;
  };
  const store = new TaskStore(user, api, { getItem: () => null, setItem() {} });
  await store.sync();
  store.edit(id, { is_note: true });
  await store.sync();
  assert.equal(row.is_note, true);
  assert.equal(store.queue.length, 0);
});
