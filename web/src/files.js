import { newRecordId } from "./tasks.js";

const COLLECTION = "/pb/api/collections/task_files/records";
export const MAX_FILE_BYTES = 10 * 1024 * 1024;
export const MAX_FILES = 10;
// Only formats that cannot carry scripts are ever displayed inline.
const VIEWABLE = /\.(png|jpe?g|gif|webp|avif|bmp)$/i;
export const isImage = (file) => VIEWABLE.test(file.name);

/** Holds files that have not reached the server yet, including across restarts. */
export function browserBlobs(indexedDB = globalThis.indexedDB) {
  let opening;
  const open = () =>
    (opening ??= new Promise((resolve, reject) => {
      const request = indexedDB.open("halo-files", 1);
      request.onupgradeneeded = () =>
        request.result.createObjectStore("uploads", { keyPath: "id" });
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => {
        opening = null;
        reject(new Error("This browser cannot store files offline."));
      };
    }));
  const run = async (mode, action) => {
    const db = await open();
    return new Promise((resolve, reject) => {
      const transaction = db.transaction("uploads", mode);
      const request = action(transaction.objectStore("uploads"));
      transaction.oncomplete = () => resolve(request.result);
      transaction.onerror = transaction.onabort = () =>
        reject(new Error("There is not enough browser storage for this file."));
    });
  };
  return {
    all: () => run("readonly", (store) => store.getAll()),
    put: (row) => run("readwrite", (store) => store.put(row)),
    delete: (id) => run("readwrite", (store) => store.delete(id)),
  };
}

/** Attachments for one account. Uploads and removals wait until the server is reachable. */
export class FileStore {
  constructor(
    user,
    api,
    storage = globalThis.localStorage,
    blobs = browserBlobs(),
  ) {
    this.user = user;
    this.api = api;
    this.storage = storage;
    this.blobs = blobs;
    this.key = `halo-files:v1:${user}`;
    this.files = [];
    this.uploads = [];
    this.removals = [];
    // False until the server is known to have the attachments and reminders update.
    this.ready = false;
    this.running = null;
    this.token = null;
    try {
      const saved = JSON.parse(storage.getItem(this.key) || "{}");
      this.ready = saved.ready === true;
      this.files = Array.isArray(saved.files) ? saved.files : [];
      this.removals = Array.isArray(saved.removals) ? saved.removals : [];
    } catch {
      // The next sync rebuilds this from the server.
    }
  }

  async load() {
    const rows = await this.blobs.all();
    this.uploads = rows.filter((row) => row.user === this.user);
  }

  persist() {
    this.storage.setItem(
      this.key,
      JSON.stringify({
        ready: this.ready,
        files: this.files,
        removals: this.removals,
      }),
    );
  }

  list(task) {
    const uploading = new Set(this.uploads.map((row) => row.id));
    return [
      ...this.files.filter(
        (file) => !this.removals.includes(file.id) && !uploading.has(file.id),
      ),
      ...this.uploads.map((row) => ({ ...row, pending: true })),
    ].filter((file) => file.task === task);
  }

  async add(task, file) {
    if (!file.size) throw new Error(`${file.name} is empty.`);
    if (file.size > MAX_FILE_BYTES)
      throw new Error(`${file.name} is larger than 10 MB.`);
    const row = {
      id: newRecordId(),
      user: this.user,
      task,
      name: file.name.slice(-200),
      type: file.type,
      data: await file.arrayBuffer(),
    };
    await this.blobs.put(row);
    this.uploads.push(row);
    return row;
  }

  async remove(id) {
    if (this.uploads.some((row) => row.id === id)) {
      this.uploads = this.uploads.filter((row) => row.id !== id);
      await this.blobs.delete(id);
    }
    // Queue the server removal too: an upload may have landed without a response.
    if (!this.removals.includes(id)) this.removals.push(id);
    this.persist();
  }

  /** The server deletes stored files with their task. Drop copies still waiting here. */
  async forgetTask(task) {
    const gone = this.uploads.filter((row) => row.task === task);
    this.uploads = this.uploads.filter((row) => row.task !== task);
    for (const row of gone) await this.blobs.delete(row.id);
  }

  sync() {
    this.running ??= this._sync().finally(() => {
      this.running = null;
    });
    return this.running;
  }

  async _sync() {
    const files = [];
    let page = 1;
    let result;
    try {
      do {
        result = await this.api(`${COLLECTION}?page=${page++}&perPage=200`);
        files.push(...result.items);
      } while (page <= result.totalPages);
    } catch (error) {
      if (error.status !== 404) throw error;
      this.ready = false;
      this.persist();
      return;
    }
    this.ready = true;
    this.files = files
      .filter((file) => file.user === this.user)
      .map(({ id, user, task, name, file }) => ({
        id,
        user,
        task,
        name,
        file,
      }));
    for (const id of [...this.removals]) {
      if (this.files.some((file) => file.id === id)) {
        try {
          await this.api(`${COLLECTION}/${id}`, { method: "DELETE" });
        } catch (error) {
          if (error.status !== 404) throw error;
        }
        this.files = this.files.filter((file) => file.id !== id);
      }
      this.removals = this.removals.filter((item) => item !== id);
    }
    this.persist();
    let failure;
    for (const row of [...this.uploads]) {
      let saved = this.files.find((file) => file.id === row.id);
      if (!saved) {
        const body = new FormData();
        for (const key of ["id", "user", "task", "name"])
          body.append(key, row[key]);
        body.append("file", new Blob([row.data], { type: row.type }), row.name);
        try {
          saved = await this.api(COLLECTION, {
            method: "POST",
            body,
            timeout: 120000,
          });
        } catch (error) {
          // One rejected file must not hold up the others. It stays queued here.
          if (error.status !== 400) throw error;
          failure = new Error(
            `${row.name} could not be uploaded. It is still saved on this device.`,
          );
          continue;
        }
        const { id, user, task, name, file } = saved;
        this.files.push({ id, user, task, name, file });
        this.persist();
      }
      // Removed while it was uploading: the queued removal handles the server copy.
      this.uploads = this.uploads.filter((item) => item.id !== row.id);
      await this.blobs.delete(row.id);
    }
    if (failure) throw failure;
  }

  async blob(file, thumb = false) {
    const local = this.uploads.find((row) => row.id === file.id);
    if (local) return new Blob([local.data], { type: local.type });
    // File tokens last about two minutes.
    if (!this.token || Date.now() - this.token.at > 60000) {
      const value = this.api("/pb/api/files/token", { method: "POST" });
      this.token = { at: Date.now(), value };
      value.catch(() => (this.token = null));
    }
    const { token } = await this.token.value;
    const query = new URLSearchParams({
      token,
      ...(thumb ? { thumb: "160x160" } : {}),
    });
    return this.api(
      `/pb/api/files/task_files/${file.id}/${encodeURIComponent(file.file)}?${query}`,
      { raw: true, timeout: 120000 },
    );
  }
}
