import test from "node:test";
import assert from "node:assert/strict";
import { FileStore } from "../src/files.js";

const user = "aaaaaaaaaaaaaaa";
const task = "bbbbbbbbbbbbbbb";
const missing = (status) => Object.assign(new Error("No"), { status });

function setup() {
  const rows = new Map();
  const local = new Map();
  const blobs = new Map();
  const db = { rows, fail: null, loseResponse: false, posts: 0 };
  const api = async (path, { method = "GET", body } = {}) => {
    if (db.fail) throw db.fail;
    if (method === "POST") {
      db.posts++;
      const row = Object.fromEntries(body);
      if (row.name === "bad.png") throw missing(400);
      rows.set(row.id, { ...row, file: "stored.png" });
      if (db.loseResponse) throw new Error("Lost");
      return rows.get(row.id);
    }
    if (method === "DELETE") {
      if (!rows.delete(path.split("/").pop())) throw missing(404);
      return null;
    }
    return { items: [...rows.values()], totalPages: 1 };
  };
  const make = () =>
    new FileStore(
      user,
      api,
      {
        getItem: (key) => local.get(key) ?? null,
        setItem: (key, value) => local.set(key, value),
      },
      {
        all: async () => [...blobs.values()],
        put: async (row) => blobs.set(row.id, row),
        delete: async (id) => blobs.delete(id),
      },
    );
  return { db, blobs, make };
}
const shot = (name = "shot.png") =>
  new File(["pixels"], name, { type: "image/png" });

test("Offline files survive a restart, then upload exactly once", async () => {
  const { db, blobs, make } = setup();
  db.fail = new Error("Offline");
  const first = make();
  await first.add(task, shot());
  await assert.rejects(first.sync());

  const store = make();
  await store.load();
  assert.equal(store.list(task)[0].pending, true);
  db.fail = null;
  db.loseResponse = true;
  await assert.rejects(store.sync());
  assert.equal(store.list(task).length, 1);
  db.loseResponse = false;
  await store.sync();
  assert.equal(db.posts, 1);
  assert.equal(blobs.size, 0);
  assert.equal(store.list(task).length, 1);
  assert.equal(store.list(task)[0].pending, undefined);
});

test("Offline removals are hidden immediately and applied later", async () => {
  const { db, make } = setup();
  const store = make();
  const { id } = await store.add(task, shot());
  await store.sync();
  db.fail = new Error("Offline");
  await store.remove(id);
  assert.deepEqual(store.list(task), []);
  await assert.rejects(store.sync());
  db.fail = null;
  const restored = make();
  await restored.sync();
  assert.equal(db.rows.size, 0);
  assert.deepEqual(restored.removals, []);
});

test("A rejected file is kept and does not block the next one", async () => {
  const { db, make } = setup();
  const store = make();
  await store.add(task, shot("bad.png"));
  await store.add(task, shot());
  await assert.rejects(store.sync(), /bad\.png could not be uploaded/);
  assert.equal(db.rows.size, 1);
  assert.equal(store.list(task).length, 2);
});

test("The feature stays off until the server has been updated", async () => {
  const { db, make } = setup();
  const store = make();
  db.fail = missing(404);
  await store.sync();
  assert.equal(store.ready, false);
  db.fail = null;
  await store.sync();
  assert.equal(make().ready, true);
});

test("Empty and oversized files are refused", async () => {
  const store = setup().make();
  await assert.rejects(store.add(task, new File([], "a.png")), /empty/);
  const large = new File([new Uint8Array(10 * 1024 * 1024 + 1)], "b.png");
  await assert.rejects(store.add(task, large), /10 MB/);
});
