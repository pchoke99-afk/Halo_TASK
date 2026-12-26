import test from "node:test";
import assert from "node:assert/strict";
import { formatReminder, reminderPresets } from "../src/reminders.js";
import { TaskStore, groupTasks } from "../src/tasks.js";

const saturday = new Date(2026, 11, 26, 10, 15, 40);

test("Presets land on the expected local times", () => {
  const presets = Object.fromEntries(
    reminderPresets(saturday).map(({ label, date }) => [label, date]),
  );
  assert.deepEqual(presets, {
    "In 1 hour": new Date(2026, 11, 26, 11, 15),
    "This evening": new Date(2026, 11, 26, 18),
    "Tomorrow morning": new Date(2026, 11, 27, 9),
    "Next Monday": new Date(2026, 11, 28, 9),
  });
  const monday = reminderPresets(new Date(2026, 11, 28, 17, 45));
  assert.equal(
    monday.some(({ label }) => label === "This evening"),
    false,
  );
  assert.deepEqual(monday.at(-1).date, new Date(2027, 0, 4, 9));
});

test("Reminder labels are relative to the local day", () => {
  const label = (...parts) => formatReminder(new Date(...parts), saturday);
  assert.match(label(2026, 11, 26, 0, 0), /^Today /);
  assert.match(label(2026, 11, 27, 23, 59), /^Tomorrow /);
  assert.match(label(2026, 11, 25, 9), /^Yesterday /);
  assert.match(label(2027, 0, 4, 9), /2027/);
});

test("Tasks are grouped by when they need attention", () => {
  const task = (id, at, extra) => ({
    id,
    // The format PocketBase returns.
    remind_at: at ? at.toISOString().replace("T", " ") : "",
    ...extra,
  });
  const groups = groupTasks(
    [
      task("later", new Date(2026, 11, 30)),
      task("sooner", new Date(2026, 11, 28)),
      task("late", new Date(2026, 11, 26, 9)),
      task("today", new Date(2026, 11, 26, 20)),
      task("plain"),
      task("finished", null, {
        is_completed: true,
        completed_at: saturday.toISOString(),
      }),
      task("old", null, { is_completed: true, completed_at: "2026-01-01" }),
    ],
    saturday,
  );
  const ids = Object.fromEntries(
    Object.entries(groups).map(([key, rows]) => [key, rows.map((t) => t.id)]),
  );
  assert.deepEqual(ids, {
    overdue: ["late"],
    today: ["today"],
    tasks: ["plain"],
    upcoming: ["sooner", "later"],
    done: ["finished"],
  });
});

test("A retried create accepts the server's own date format", async () => {
  const user = "aaaaaaaaaaaaaaa";
  let row;
  const api = async (path, { method = "GET", body } = {}) => {
    if (path.includes("?")) return { items: [row], totalPages: 1 };
    if (method === "POST") {
      row = { ...body, remind_at: body.remind_at.replace("T", " ") };
      throw new Error("Response lost");
    }
    if (!row) throw Object.assign(new Error("Missing"), { status: 404 });
    return row;
  };
  const store = new TaskStore(user, api, { getItem: () => null, setItem() {} });
  store.edit(
    "bbbbbbbbbbbbbbb",
    { title: "Call", remind_at: "2026-12-26T18:00:00.000Z" },
    "POST",
  );
  await assert.rejects(store.sync());
  await store.sync();
  assert.equal(store.queue.length, 0);
});
