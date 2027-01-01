import {
  TaskStore,
  groupTasks,
  listNotes,
  isSettled,
  newRecordId,
  parseDate,
} from "./tasks.js";
import { FileStore, MAX_FILES, MAX_FILE_BYTES, isImage } from "./files.js";
import { Push } from "./push.js";
import { formatReminder, reminderPresets } from "./reminders.js";
import {
  alignToRepeat,
  completionFields,
  formatRepeat,
  parseRepeat,
  rebaseRepeat,
  repeatChoices,
  weekday,
} from "./repeat.js";
import { Calendar } from "./calendar.js";
import { graduationCountdown, semesterCountdown } from "./semester.js";
import { StudyTimer } from "./study.js";
import { startHalo } from "./halo.js";
import { FocusScreen, chime, isPhone } from "./focus.js";
import {
  BrowserSessionStore,
  browserStorage,
  REMEMBER_KEY,
} from "./browser_session.js";

const halo = startHalo(document.querySelector(".backdrop"), {
  onlyFocus: isPhone(),
});

const browserSession = new BrowserSessionStore({
  persistent: browserStorage("localStorage"),
  transient: browserStorage("sessionStorage"),
});

const $ = (selector) => document.querySelector(selector);
const state = {
  session: null,
  store: null,
  files: null,
  view: "tasks",
  search: "",
  deleting: null,
  editor: { added: [], removed: [], repeat: "" },
  syncing: false,
  chatBusy: false,
  conversation: null,
  messages: [],
  proposals: [],
  hasMore: false,
  imageText: "",
  imageUrl: null,
  imageBusy: false,
  recognition: null,
  epoch: 0,
  calendar: new Calendar(),
  calendarIncluded: false,
};
const requestControllers = new Set();
let toastTimer;
let imageGeneration = 0;
let sessionRefresh = null;
let renderedTasks = "";
const push = new Push(api);
const thumbnails = new Map();

function toast(message, action, onAction) {
  $("#toast-text").textContent = message;
  const control = $("#toast-action");
  control.hidden = !action;
  control.textContent = action ?? "";
  control.onclick = () => {
    $("#toast").hidden = true;
    onAction();
  };
  $("#toast").hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => {
    $("#toast").hidden = true;
  }, 6000);
}
function icon(name) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("class", "icon");
  svg.setAttribute("aria-hidden", "true");
  const use = document.createElementNS(svg.namespaceURI, "use");
  use.setAttribute("href", `#i-${name}`);
  svg.append(use);
  return svg;
}
function errorAt(selector, error) {
  $(selector).textContent =
    error.message || "Something went wrong. Please try again.";
}
function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}
function button(label, action, className = "quiet") {
  const node = element("button", className, label);
  node.type = "button";
  node.addEventListener("click", action);
  return node;
}
// Leave the text field first: iPhone keeps its keyboard bar on screen when a
// field disappears while it is still being typed in.
function closeDialog(dialog) {
  document.activeElement?.blur();
  dialog.close();
}
async function confirmAction(title, details) {
  const dialog = $("#confirm-dialog");
  $("#confirm-title").textContent = title;
  $("#confirm-details").textContent = details;
  dialog.returnValue = "";
  dialog.showModal();
  return new Promise((resolve) =>
    dialog.addEventListener(
      "close",
      () => resolve(dialog.returnValue === "confirm"),
      { once: true },
    ),
  );
}
function saveSession(session, remember = browserSession.remember) {
  state.session = session;
  try {
    browserSession.save(session, remember);
  } catch (error) {
    toast(error.message);
  }
}

function logout() {
  commitDelete();
  study.pause();
  const signedOutUser = state.session?.record?.id;
  state.epoch++;
  for (const controller of requestControllers) controller.abort();
  state.recognition?.abort();
  state.recognition = null;
  state.calendar.disconnect();
  state.calendar = new Calendar();
  state.calendarIncluded = false;
  state.session = null;
  state.store = null;
  state.files = null;
  resetEditor();
  for (const url of thumbnails.values()) URL.revokeObjectURL(url);
  thumbnails.clear();
  state.search = "";
  $("#search").value = "";
  $("#toast").hidden = true;
  $("#task-error").textContent = "";
  setBadge(0);
  state.conversation = null;
  state.messages = [];
  state.proposals = [];
  state.chatBusy = false;
  state.syncing = false;
  removeImage();
  $("#message").value = "";
  $("#messages").replaceChildren();
  $("#tasks").replaceChildren();
  renderedTasks = "";
  browserSession.clear(signedOutUser);
  $("#remember-me").checked = false;
  document.querySelectorAll("dialog[open]").forEach(closeDialog);
  $("#task-view").hidden = true;
  $("#login-view").hidden = false;
  updateChatBusy();
}

async function api(
  path,
  { method = "GET", body, auth = true, timeout = 20000, signal, raw } = {},
) {
  const controller = new AbortController();
  requestControllers.add(controller);
  const abort = () => controller.abort();
  signal?.addEventListener("abort", abort, { once: true });
  const timer = setTimeout(() => controller.abort(), timeout);
  const epoch = state.epoch;
  const form = body instanceof FormData;
  try {
    const response = await fetch(path, {
      method,
      credentials: "omit",
      cache: "no-store",
      headers: {
        ...(body && !form ? { "Content-Type": "application/json" } : {}),
        ...(auth && state.session
          ? { Authorization: `Bearer ${state.session.token}` }
          : {}),
      },
      ...(body ? { body: form ? body : JSON.stringify(body) } : {}),
      signal: controller.signal,
    });
    if (epoch !== state.epoch)
      throw new Error("Account changed. Please retry.");
    if (response.status === 204) return null;
    if (raw && response.ok) return await response.blob();
    let data;
    try {
      data = await response.json();
    } catch {
      throw new Error(
        "The service returned an unexpected response. Check your server connection.",
      );
    }
    if (!response.ok) {
      if (
        auth &&
        (response.status === 401 ||
          (path.endsWith("/auth-refresh") &&
            [400, 403].includes(response.status)))
      ) {
        logout();
        throw new Error("Please sign in again.");
      }
      const error = new Error(
        /^\/(ai|push)\//.test(path) && typeof data.error === "string"
          ? data.error
          : response.status === 404
            ? "Record not found."
            : response.status === 429
              ? "Too many requests. Wait a moment and try again."
              : response.status === 400
                ? "Please check the fields and try again."
                : "The service is unavailable. Check Tailscale and your server.",
      );
      error.status = response.status;
      throw error;
    }
    return data;
  } catch (error) {
    if (error.name === "AbortError")
      throw new Error(
        "The request stopped or timed out. Check tasks before retrying a change.",
      );
    if (error instanceof TypeError)
      throw new Error(
        "Unable to reach your home server. Check Tailscale and your connection.",
      );
    throw error;
  } finally {
    clearTimeout(timer);
    signal?.removeEventListener("abort", abort);
    requestControllers.delete(controller);
  }
}

function enterApp(session, remember = browserSession.remember) {
  saveSession(session, remember);
  const epoch = state.epoch;
  state.store = new TaskStore(session.record.id, (path, options) => {
    if (state.epoch !== epoch) throw new Error("Account changed.");
    return api(path, options);
  });
  const files = new FileStore(session.record.id, (path, options) => {
    if (state.epoch !== epoch) throw new Error("Account changed.");
    return api(path, options);
  });
  state.files = files;
  $("#login-view").hidden = true;
  $("#task-view").hidden = false;
  renderTasks();
  if (study.running && isPhone()) focusScreen.open();
  files
    .load()
    .catch((error) => toast(error.message))
    .finally(() => {
      if (state.files !== files) return;
      renderTasks();
      syncTasks().then(openLinkedTask);
    });
  push.resume(session.record.id).catch(() => {});
  const clientId = readClientId();
  if (clientId) state.calendar.prepare(clientId).catch(() => {});
}

async function refreshSession() {
  if (sessionRefresh) return sessionRefresh;
  if (!state.session) return;
  const epoch = state.epoch;
  sessionRefresh = api("/pb/api/collections/users/auth-refresh", {
    method: "POST",
  })
    .then((data) => {
      if (state.epoch === epoch) saveSession(data);
    })
    .finally(() => {
      sessionRefresh = null;
    });
  return sessionRefresh;
}
async function syncTasks() {
  if (!state.store) return;
  if (state.syncing || !navigator.onLine) {
    renderProgress();
    renderSync();
    return;
  }
  const { store, files } = state;
  let synced = false;
  state.syncing = true;
  renderSync();
  try {
    await store.sync();
    if (state.store === store) renderTasks();
    // Files attach to tasks, so tasks must reach the server first.
    await files.sync();
    if (state.store === store) {
      synced = true;
      $("#task-error").textContent = "";
      renderTasks();
    }
  } catch (error) {
    if (state.store === store) errorAt("#task-error", error);
  } finally {
    if (state.store === store) {
      state.syncing = false;
      renderProgress();
      renderSync();
      // Changes made while that sync was running.
      if (
        synced &&
        (store.queue.length || (files.ready && files.uploads.length))
      )
        syncTasks();
    }
  }
}
function renderSync() {
  const waiting =
    (state.store?.queue.length ?? 0) +
    (state.files?.uploads.length ?? 0) +
    (state.files?.removals.length ?? 0);
  const changes = `${waiting} ${waiting === 1 ? "change" : "changes"}`;
  // Say nothing while everything is fine.
  $("#sync-status").textContent = !navigator.onLine
    ? waiting
      ? `Offline. ${changes} will sync when you reconnect.`
      : "Offline. You can keep working."
    : waiting && !state.syncing
      ? `${changes} waiting to sync.`
      : "";
  $("#sync").disabled = state.syncing;
  $("#sync").toggleAttribute("data-busy", state.syncing);
}
/* Study mode. It belongs to this device, not to the account. */
const STUDY_KEY = "halo-study";
const GRADUATION_KEY = "halo-graduation";
function readLocal(key) {
  try {
    return localStorage.getItem(key) ?? "";
  } catch {
    return "";
  }
}
function savedStudy() {
  try {
    return JSON.parse(readLocal(STUDY_KEY));
  } catch {
    return null;
  }
}
const study = new StudyTimer(savedStudy(), {
  onSave: (value) => {
    try {
      localStorage.setItem(STUDY_KEY, JSON.stringify(value));
    } catch {
      // The timer still works until this page closes.
    }
    scheduleAlert();
    renderStudy();
  },
  onFinished: (wasResting) => {
    const text = wasResting ? "Break over" : "Focus done. Time for a break.";
    if (focusScreen.dialog.open) focusScreen.finish(wasResting);
    else toast(text);
    // Coming back long after the end: the notification already said so.
    if (Date.now() - alertFor < 10000)
      sound
        ?.resume()
        .then(() => chime(sound))
        .catch(() => {});
    if (
      !alertSent &&
      (document.hidden || isPhone()) &&
      globalThis.Notification?.permission === "granted"
    )
      navigator.serviceWorker?.ready
        .then((worker) =>
          worker.showNotification("Halo", {
            body: text,
            tag: "study",
            icon: "/icon-192.png",
          }),
        )
        .catch(() => {});
  },
});
let sound;
const focusScreen = new FocusScreen($("#focus"), study, {
  onStart: startStudy,
  onToggle: (open) => {
    document.documentElement.classList.toggle("focusing", open);
    halo.focus(open);
    halo.hold(open && !study.running);
  },
});

/* A locked phone stops this page, so the server sends the end-of-timer alert. */
let alertFor = study.endsAt;
let alertSent = false;
let alertQueue = Promise.resolve();
function scheduleAlert() {
  const endsAt = study.endsAt;
  if (endsAt === alertFor) return;
  const over = alertFor !== null && alertFor <= Date.now();
  // A timer that ran out keeps its alert. One stopped early loses it.
  if (endsAt === null && over) return;
  alertFor = endsAt;
  alertSent = false;
  const user = state.store?.user;
  if (!user || !push.enabledFor(user)) return;
  alertQueue = alertQueue.then(async () => {
    if (alertFor !== endsAt) return;
    try {
      const seconds = endsAt === null ? 0 : (endsAt - Date.now()) / 1000;
      await push.timer(seconds, study.resting);
      if (alertFor === endsAt) alertSent = endsAt !== null;
    } catch {
      // Out of reach: this page announces the end itself if it is still open.
    }
  });
}
function startStudy() {
  // Browsers allow sound and permission prompts only straight after a tap.
  sound ??= globalThis.AudioContext && new AudioContext();
  sound?.resume().catch(() => {});
  const user = state.store?.user;
  if (
    isPhone() &&
    user &&
    push.supported &&
    !push.needsHomeScreen &&
    Notification.permission === "default"
  )
    push
      .enable(user)
      .then(() => {
        if (!study.running) return;
        alertFor = null;
        scheduleAlert();
      })
      .catch((error) => toast(error.message));
  study.start();
  if (isPhone()) focusScreen.open();
}
function renderStudy() {
  $("#study").classList.toggle("resting", study.resting);
  $("#study").classList.toggle("fresh", study.fresh);
  $("#study-phase").textContent = study.resting ? "Break" : "Focus";
  $("#study-time").textContent = study.label;
  $("#study-start").textContent = study.running
    ? "Pause"
    : study.fresh
      ? "Start"
      : "Resume";
  $("#study-reset").disabled = study.fresh && !study.resting;
  const skip = study.resting ? "Skip break" : "Skip to break";
  $("#study-skip").setAttribute("aria-label", skip);
  $("#study-skip").title = skip;
  $("#study-lengths").hidden = !study.fresh;
  for (const name of ["focus", "rest"]) {
    const input = $(`#study-${name}`);
    if (input !== document.activeElement) input.value = study[name];
  }
  focusScreen.render();
  halo.hold(focusScreen.dialog.open && !study.running);
}
function renderSemester() {
  const now = new Date();
  const { title, detail, note, progress } = semesterCountdown(now);
  $("#semester-title").textContent = title;
  $("#semester-detail").textContent = detail;
  $("#semester-note").textContent = note;
  $("#semester-progress").hidden = !progress;
  $("#semester-progress").value = progress;
  $("#graduation-left").textContent = graduationCountdown(
    readLocal(GRADUATION_KEY),
    now,
  );
}

function setBadge(count) {
  // Shows the number of open tasks on the Home Screen or Dock icon.
  const update = count
    ? navigator.setAppBadge?.(count)
    : navigator.clearAppBadge?.();
  update?.catch(() => {});
}
function renderProgress() {
  if (!state.store) return;
  renderSemester();
  const { completed, goal } = state.store.dailyProgress();
  const width = matchMedia("(max-width: 760px)").matches ? "short" : "long";
  $("#today").textContent = new Intl.DateTimeFormat(undefined, {
    weekday: width,
    month: width,
    day: "numeric",
  }).format(new Date());
  const bar = $("#progress");
  const share = Math.min(completed / goal, 1);
  bar.setAttribute("aria-valuemax", String(goal));
  bar.setAttribute("aria-valuenow", String(Math.min(completed, goal)));
  bar.setAttribute("aria-valuetext", `${completed} of ${goal} done today`);
  bar.classList.toggle("met", share === 1);
  bar.classList.toggle("started", share > 0);
  $("#progress-arc").style.strokeDashoffset = String(100 - share * 100);
  $("#progress-percent").textContent = `${Math.round(share * 100)}%`;
  $("#progress-count").textContent = `${completed}/${goal}`;
}

const views = {
  tasks: [
    "Tasks",
    "Nothing to do",
    matchMedia("(hover: none)").matches
      ? "Tap New task to add one."
      : "Press N to add a task, or paste a screenshot to start one.",
  ],
  notes: [
    "Notes",
    "No notes yet",
    "Keep anything here that isn't a task. Notes stay until you delete them.",
  ],
  reminders: [
    "Reminders",
    "No reminders",
    "Open a task and choose when to be reminded.",
  ],
  done: [
    "Completed",
    "Nothing completed yet",
    "Finished tasks stay here for a week.",
  ],
};
function visibleGroups(tasks) {
  if (state.search) return [["Results", tasks]];
  if (state.view === "notes") return [["", listNotes(tasks)]];
  const groups = groupTasks(tasks);
  if (state.view === "done") {
    const done = tasks.filter((task) => task.is_completed && !task.is_note);
    return [
      [
        "",
        done.sort((a, b) =>
          String(b.completed_at).localeCompare(String(a.completed_at)),
        ),
      ],
    ];
  }
  const timed = [
    ["Overdue", groups.overdue],
    ["Today", groups.today],
  ];
  if (state.view === "reminders")
    return [...timed, ["Upcoming", groups.upcoming]];
  const other = groups.overdue.length || groups.today.length ? "Anytime" : "";
  return [
    ...timed,
    [other, groups.tasks],
    ["Upcoming", groups.upcoming],
    ["Completed today", groups.done],
  ];
}

function renderTasks() {
  if (!state.store) return;
  renderProgress();
  renderSync();
  const all = state.store.tasks.filter(
    (task) => task.id !== state.deleting?.task.id,
  );
  const notes = all.filter((task) => task.is_note);
  const open = all.filter((task) => !task.is_completed && !task.is_note);
  $("#count-notes").textContent = notes.length || "";
  $("#add-label").textContent =
    state.view === "notes" ? "New note" : "New task";
  $("#count-tasks").textContent = open.length || "";
  $("#count-reminders").textContent =
    open.filter((task) => task.remind_at).length || "";
  setBadge(open.length);
  const [title, emptyTitle, emptyDetail] = views[state.view];
  $("#view-title").textContent = title;
  const matching = state.search
    ? all.filter((task) =>
        `${task.title}\n${task.description ?? ""}`
          .toLowerCase()
          .includes(state.search),
      )
    : all;
  const groups = visibleGroups(matching).filter(([, tasks]) => tasks.length);
  // Only finished tasks left: phones do not list those here.
  const allDone = groups.length === 1 && groups[0][0] === "Completed today";
  $("#empty").hidden = groups.length > 0 && !allDone;
  $("#empty").classList.toggle("all-done", allDone);
  $("#empty-title").textContent = state.search ? "No matches" : emptyTitle;
  $("#empty-detail").textContent = state.search
    ? "Try a different word."
    : emptyDetail;
  // Polling often returns the same rows. Keep their DOM and keyboard focus.
  const now = new Date();
  const snapshot = JSON.stringify([
    now.toDateString(),
    groups.map(([name, tasks]) => [
      name,
      tasks.map((task) => [
        task,
        parseDate(task.remind_at) <= now,
        state.files.list(task.id).map((file) => file.id),
      ]),
    ]),
  ]);
  if (snapshot === renderedTasks) return;
  renderedTasks = snapshot;
  const list = $("#tasks");
  const focused = list.contains(document.activeElement)
    ? document.activeElement
    : null;
  const focusedId = focused?.closest("[data-task-id]")?.dataset.taskId;
  const focusedControl = focused?.dataset.control;
  const rows = document.createDocumentFragment();
  for (const [name, tasks] of groups) {
    // Phones hide these; the Completed view has them.
    const hidden = name === "Completed today" ? "finished-today" : "";
    if (name) {
      const heading = element(
        "h2",
        `group-title ${name === "Overdue" ? "late" : ""} ${hidden}`,
        name,
      );
      heading.append(element("span", "", tasks.length));
      rows.append(heading);
    }
    for (const task of tasks) {
      const row = taskRow(task);
      if (hidden) row.classList.add(hidden);
      rows.append(row);
    }
  }
  list.replaceChildren(rows);
  if (focused) {
    const next = focusedId
      ? list.querySelector(
          `[data-task-id="${focusedId}"] [data-control="${focusedControl}"]`,
        )
      : null;
    (next ?? $(".views .selected")).focus({ preventScroll: true });
  }
}

function taskRow(task) {
  const row = element(
    "article",
    task.is_note
      ? "task"
      : `task ${task.priority === "low" ? "low" : ""} ${task.is_completed ? "done" : ""}`,
  );
  row.dataset.taskId = task.id;
  const check = element("label", "task-check");
  const checkbox = element("input");
  checkbox.type = "checkbox";
  checkbox.checked = task.is_completed;
  checkbox.dataset.control = "complete";
  checkbox.setAttribute("aria-label", `Complete ${task.title}`);
  checkbox.addEventListener("change", () =>
    setCompleted(task.id, checkbox.checked),
  );
  check.append(checkbox, icon("check"));
  const mark = element("span", "task-mark");
  mark.append(icon("note"));

  const open = button("", () => editTask(task), "task-open");
  open.dataset.control = "open";
  const title = element("span", "task-title");
  if (task.priority === "high" && !task.is_note) {
    title.append(icon("flag"), element("span", "sr-only", "High priority: "));
  }
  title.append(task.title);
  open.append(title);
  if (task.description)
    open.append(element("span", "task-note", task.description));
  const files = state.files.list(task.id);
  const meta = element("span", "task-meta");
  const detail = (name, text, className = "") => {
    const item = element("span", className);
    item.append(icon(name), text);
    meta.append(item);
  };
  const reminder = parseDate(task.remind_at);
  if (reminder && !task.is_completed)
    detail(
      "bell",
      formatReminder(reminder, new Date()),
      reminder <= new Date() ? "late" : "",
    );
  if (reminder && !task.is_completed && formatRepeat(task.repeat))
    detail("repeat", formatRepeat(task.repeat));
  if (files.length)
    detail(
      "clip",
      `${files.length} ${files.length === 1 ? "file" : "files"}`,
      "files-detail",
    );
  const due = parseDate(task.due_at);
  if (due) detail("calendar", `Due ${formatReminder(due, new Date())}`);
  const scheduled = parseDate(task.scheduled_at);
  if (scheduled)
    detail("calendar", `Planned ${formatReminder(scheduled, new Date())}`);
  if (task.estimated_minutes)
    meta.append(element("span", "", `${task.estimated_minutes} min`));
  if (task.category) meta.append(element("span", "", task.category));
  if (meta.childElementCount) open.append(meta);
  row.append(task.is_note ? mark : check, open);
  const picture = files.find(isImage);
  if (picture) row.append(thumbnail(picture));

  const remove = button("", () => deleteTask(task), "icon-button");
  remove.append(icon("trash"));
  remove.title = "Delete";
  remove.dataset.control = "delete";
  remove.setAttribute("aria-label", `Delete ${task.title}`);
  row.append(remove);
  return row;
}

function setCompleted(id, completed, undo) {
  const before = state.store.dailyProgress();
  const task = state.store.tasks.find((item) => item.id === id);
  const fields = completed
    ? completionFields(task ?? {}, parseDate(task?.remind_at))
    : (undo ?? { is_completed: false, completed_at: "" });
  try {
    state.store.edit(id, fields);
  } catch (error) {
    errorAt("#task-error", error);
    renderedTasks = "";
    renderTasks();
    return;
  }
  renderTasks();
  if (completed) {
    const after = state.store.dailyProgress();
    const reachedGoal =
      before.completed < after.goal && after.completed >= after.goal;
    const caughtUp = state.store.tasks.every((item) => isSettled(item));
    const next = parseDate(fields.remind_at);
    if (reachedGoal || caughtUp) confetti();
    toast(
      reachedGoal
        ? "Daily goal met"
        : caughtUp
          ? "Everything is done"
          : next
            ? `Done. Next: ${formatReminder(next, new Date())}`
            : "Task completed",
      "Undo",
      () =>
        setCompleted(
          id,
          false,
          next && {
            completed_at: task.completed_at ?? "",
            remind_at: task.remind_at,
          },
        ),
    );
  }
  syncTasks();
}

/** Deletion waits for the Undo message to pass, so it needs no confirmation. */
function deleteTask(task) {
  commitDelete();
  state.deleting = {
    task,
    store: state.store,
    files: state.files,
    timer: setTimeout(() => {
      commitDelete();
      syncTasks();
    }, 6000),
  };
  renderTasks();
  toast(task.is_note ? "Note deleted" : "Task deleted", "Undo", () => {
    clearTimeout(state.deleting?.timer);
    state.deleting = null;
    renderTasks();
  });
}
function commitDelete() {
  const pending = state.deleting;
  if (!pending) return;
  clearTimeout(pending.timer);
  state.deleting = null;
  try {
    pending.store.edit(pending.task.id, {}, "DELETE");
    pending.files.forgetTask(pending.task.id).catch(() => {});
  } catch {
    // Already deleted on another device.
  }
}

/* Attachments */
function thumbnail(file) {
  const node = button("", () => openFile(file), "thumb");
  node.setAttribute("aria-label", `Open ${file.name}`);
  node.title = file.name;
  if (!isImage(file)) {
    node.append(icon("file"));
    return node;
  }
  const image = element("img");
  image.alt = "";
  const known = thumbnails.get(file.id);
  if (known) image.src = known;
  else {
    const { files, epoch } = state;
    const source = file.source
      ? Promise.resolve(file.source)
      : files.blob(file, true);
    source
      .then((blob) => {
        if (epoch !== state.epoch) return;
        if (!thumbnails.has(file.id))
          thumbnails.set(file.id, URL.createObjectURL(blob));
        image.src = thumbnails.get(file.id);
      })
      .catch(() => image.replaceWith(icon("image")));
  }
  node.append(image);
  return node;
}
async function openFile(file) {
  const epoch = state.epoch;
  try {
    const blob = file.source ?? (await state.files.blob(file));
    if (epoch !== state.epoch) return;
    if (!isImage(file)) {
      await saveBlob(blob, file.name);
      return;
    }
    const url = URL.createObjectURL(blob);
    $("#viewer-name").textContent = file.name;
    $("#viewer-image").src = url;
    $("#viewer-image").alt = file.name;
    $("#viewer-save").onclick = () => saveBlob(blob, file.name);
    $("#viewer").addEventListener("close", () => URL.revokeObjectURL(url), {
      once: true,
    });
    $("#viewer").showModal();
  } catch (error) {
    toast(error.message);
  }
}
async function saveBlob(blob, name) {
  // Downloads do not work reliably inside iPhone Home Screen apps; sharing does.
  const file = new File([blob], name, { type: blob.type });
  if (navigator.standalone && navigator.canShare?.({ files: [file] })) {
    await navigator.share({ files: [file] }).catch(() => {});
    return;
  }
  const url = URL.createObjectURL(blob);
  const link = element("a");
  link.href = url;
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 60000);
}
function resetEditor() {
  for (const file of state.editor.added) {
    URL.revokeObjectURL(thumbnails.get(file.id));
    thumbnails.delete(file.id);
  }
  state.editor = { added: [], removed: [], repeat: "" };
}
function editorFiles() {
  const id = $("#task-id").value;
  return [
    ...(id && state.files ? state.files.list(id) : []).filter(
      (file) => !state.editor.removed.includes(file.id),
    ),
    ...state.editor.added,
  ];
}
function addFiles(sources) {
  $("#task-form-error").textContent = "";
  for (const source of sources) {
    const problem = !source.size
      ? `${source.name} is empty.`
      : source.size > MAX_FILE_BYTES
        ? `${source.name} is larger than 10 MB.`
        : editorFiles().length >= MAX_FILES
          ? `A task can hold ${MAX_FILES} files.`
          : "";
    if (problem) {
      $("#task-form-error").textContent = problem;
      continue;
    }
    // Pasted screenshots all arrive with the same generic name.
    const generic = /^image\.(\w+)$/i.exec(source.name);
    const name = generic
      ? `Screenshot ${new Date().toLocaleString("sv").replaceAll(":", ".")}.${generic[1]}`
      : source.name;
    state.editor.added.push({
      id: newRecordId(),
      name,
      source: new File([source], name, { type: source.type }),
    });
  }
  renderEditorFiles();
}
async function pasteImage() {
  const { editor } = state;
  try {
    const images = [];
    for (const item of await navigator.clipboard.read()) {
      const type = item.types.find((name) => name.startsWith("image/"));
      if (!type) continue;
      const extension = type.slice(6).replace(/\W.*/, "");
      images.push(
        new File([await item.getType(type)], `image.${extension}`, { type }),
      );
    }
    // The task may have been closed while the device asked for permission.
    if (state.editor !== editor || !$("#task-dialog").open) return;
    addFiles(images);
    if (!images.length)
      $("#task-form-error").textContent = "Copy an image or screenshot first.";
  } catch {
    $("#task-form-error").textContent =
      "Nothing was pasted. Copy an image, then allow pasting when asked.";
  }
}
function renderEditorFiles() {
  $("#file-list").replaceChildren(
    ...editorFiles().map((file) => {
      const node = element("div", "file");
      const remove = button(
        "",
        () => {
          const { editor } = state;
          if (file.source)
            editor.added = editor.added.filter((item) => item !== file);
          else editor.removed.push(file.id);
          renderEditorFiles();
        },
        "icon-button",
      );
      remove.append(icon("close"));
      remove.setAttribute("aria-label", `Remove ${file.name}`);
      node.append(thumbnail(file));
      // A picture speaks for itself; other files need their name.
      if (!isImage(file)) node.append(element("span", "", file.name));
      node.append(remove);
      return node;
    }),
  );
}

/* Task editor */
function localInputValue(date) {
  const local = new Date(date.getTime() - date.getTimezoneOffset() * 60000);
  return local.toISOString().slice(0, 16);
}
/** The chosen reminder, or a likely one to base the repeat choices on. */
function reminderDate() {
  const value = $("#task-remind").value;
  return value
    ? new Date(value)
    : reminderPresets(new Date()).find(
        ({ label }) => label === "Tomorrow morning",
      ).date;
}
function renderRepeat(custom = false) {
  const { repeat } = state.editor;
  const date = reminderDate();
  const choices = repeatChoices(date);
  if (!choices.some(([rule]) => rule === repeat))
    choices.push([repeat, formatRepeat(repeat)]);
  const select = $("#task-repeat");
  select.replaceChildren(
    ...choices.map(([rule, label]) => new Option(label, rule)),
    new Option("Custom…", "custom"),
  );
  select.value = custom ? "custom" : repeat;
  $("#repeat-custom").hidden = !custom;
  if (!custom) return;
  const rule = parseRepeat(repeat);
  const yearly = rule.unit === "m" && rule.every % 12 === 0;
  $("#repeat-every").value = yearly ? rule.every / 12 : rule.every;
  $("#repeat-unit").value = yearly ? "y" : rule.unit;
  $("#repeat-days").hidden = rule.unit !== "w";
  for (const box of $("#repeat-days").querySelectorAll("input"))
    box.checked = (rule.days ?? [weekday(date)]).includes(Number(box.value));
}
/** Repeating needs a first date, so choosing it fills one in. */
/** The year is only worth its space when it is not the coming one. */
function shortReminder(date, now) {
  const text = formatReminder(date, now);
  return date > now && date - now < 300 * 86400000
    ? text.replace(`, ${date.getFullYear()}`, "")
    : text;
}
/** Shows the answer in words; [picking] adds the exact date and time. */
function renderReminder(picking = false) {
  const now = new Date();
  const { value } = $("#task-remind");
  $("#remind-choice").replaceChildren(
    new Option("No reminder", ""),
    ...(value && !picking
      ? [new Option(shortReminder(new Date(value), now), "set")]
      : []),
    ...reminderPresets(now).map(
      ({ label, date }) => new Option(label, localInputValue(date)),
    ),
    new Option("Pick a date and time…", "pick"),
  );
  $("#remind-choice").value = picking ? "pick" : value ? "set" : "";
  $("#task-remind").hidden = !picking;
  $("#repeat-row").hidden = !value || !state.files.ready;
}
function reminderChanged() {
  const { editor } = state;
  editor.repeat = $("#task-remind").value
    ? rebaseRepeat(editor.repeat, reminderDate())
    : "";
  renderRepeat(!$("#repeat-custom").hidden && editor.repeat !== "");
  renderReminder(!$("#task-remind").hidden && $("#task-remind").value !== "");
}
function customRepeatChanged() {
  const every = $("#repeat-every").valueAsNumber;
  // Half-typed: keep the last complete answer.
  if (!Number.isInteger(every) || every < 1 || every > 99) return;
  const unit = $("#repeat-unit").value;
  const date = reminderDate();
  const days = [...$("#repeat-days").querySelectorAll(":checked")]
    .map((box) => box.value)
    .join("");
  state.editor.repeat =
    unit === "d"
      ? `${every}d`
      : unit === "w"
        ? `${every}w:${days || weekday(date)}`
        : `${Math.min(every, unit === "y" ? 83 : 99) * (unit === "y" ? 12 : 1)}m:${date.getDate()}`;
  $("#repeat-days").hidden = unit !== "w";
}
const editingNote = () => $("#kind [value=note]").checked;
/** Follows the Task or Note switch. Nothing is lost until it is saved. */
function renderKind() {
  const note = editingNote();
  const isNew = !$("#task-id").value;
  const kind = note ? "note" : "task";
  $("#task-dialog").classList.toggle("note", note);
  $("#task-dialog-title").textContent = `${isNew ? "New" : "Edit"} ${kind}`;
  $("#text-label").textContent = note ? "Note" : "Task";
  $("#task-text").placeholder = note
    ? "What is this about?"
    : "What do you need to do?";
  $("#task-description").placeholder = note
    ? "Write anything"
    : "Add details (optional)";
  $("#save-task").textContent = isNew ? `Add ${kind}` : "Save";
  $("#kind-hint").hidden = !note || !$("#task-remind").value;
}
function editTask(task, files = []) {
  if (!state.store) return;
  resetEditor();
  const { ready } = state.files;
  $("#task-id").value = task?.id ?? "";
  $("#task-text").value = task?.title ?? "";
  $("#task-description").value = task?.description ?? "";
  $(`#task-form [name=priority][value=${task?.priority || "normal"}]`).checked =
    true;
  const reminder = parseDate(task?.remind_at);
  $("#task-remind").value = reminder ? localInputValue(reminder) : "";
  state.editor.repeat = parseRepeat(task?.repeat) ? task.repeat : "";
  renderRepeat();
  $("#task-files").hidden = !ready;
  for (const row of document.querySelectorAll("[data-reminder]"))
    row.hidden = !ready;
  renderReminder();
  const note = ready && (task ? !!task.is_note : state.view === "notes");
  $(`#kind [value=${note ? "note" : "task"}]`).checked = true;
  $("#kind").hidden = !ready;
  renderKind();
  $("#upgrade-note").hidden = ready;
  $("#delete-task").hidden = !task;
  $("#task-form-error").textContent = "";
  renderEditorFiles();
  $("#task-dialog").showModal();
  if (files.length) {
    if (ready) addFiles(files);
    else
      $("#task-form-error").textContent =
        "Your server needs the attachments update before files can be saved.";
  }
  if (!task) $("#task-text").focus();
}
async function saveTask() {
  const { store, files, editor } = state;
  const id = $("#task-id").value || newRecordId();
  const isNew = !$("#task-id").value;
  const title =
    $("#task-text").value.trim() ||
    editorFiles()[0]?.name.replace(/\.\w+$/, "") ||
    "";
  if (!title) {
    $("#task-form-error").textContent = editingNote()
      ? "Write what the note is about."
      : "Give the task a name.";
    $("#task-text").focus();
    return;
  }
  const note = editingNote();
  const repeat = note ? "" : editor.repeat;
  const chosen = note ? "" : $("#task-remind").value;
  const remind = chosen
    ? localInputValue(alignToRepeat(repeat, new Date(chosen)))
    : "";
  const current = store.tasks.find((task) => task.id === id);
  const converted = !!current && note !== !!current.is_note;
  const previous = parseDate(current?.remind_at);
  const changedReminder =
    remind !== (previous ? localInputValue(previous) : "");
  try {
    store.edit(
      id,
      {
        title,
        description: $("#task-description").value.trim(),
        priority: $("#task-form [name=priority]:checked").value,
        ...(files.ready && changedReminder
          ? { remind_at: remind ? new Date(remind).toISOString() : "" }
          : {}),
        ...(files.ready && repeat !== (current?.repeat ?? "")
          ? { repeat }
          : {}),
        // Older servers do not know this field, so only send a change.
        ...(note !== !!current?.is_note ? { is_note: note } : {}),
        ...(isNew || converted
          ? { is_completed: false, completed_at: "" }
          : {}),
      },
      isNew ? "POST" : "PATCH",
    );
    // From here a retry must update this task, not create another.
    $("#task-id").value = id;
    for (const file of [...editor.added]) {
      await files.add(id, file.source);
      editor.added = editor.added.filter((item) => item !== file);
    }
    for (const file of editor.removed) await files.remove(file);
  } catch (error) {
    $("#task-form-error").textContent = error.message;
    renderTasks();
    return;
  }
  if (state.store !== store) return;
  closeDialog($("#task-dialog"));
  renderTasks();
  syncTasks();
  if (converted) toast(note ? "Moved to Notes" : "Moved to Tasks");
  if (remind && changedReminder && !push.enabledFor(store.user))
    toast(
      "Reminder saved. This device has notifications off.",
      "Turn on",
      () =>
        push.needsHomeScreen || push.blocked || !push.supported
          ? openSettings()
          : togglePush(),
    );
}
function openLinkedTask(
  id = /^#task=([a-z0-9]{15})$/.exec(location.hash)?.[1],
) {
  if (!id || !state.store) return;
  history.replaceState(null, "", "/");
  const task = state.store.tasks.find((item) => item.id === id);
  if (task && !document.querySelector("dialog[open]")) editTask(task);
}

/* Notifications */
function renderPush() {
  const on = push.enabledFor(state.store?.user);
  $("#push-status").textContent = push.needsHomeScreen
    ? "To get reminders on this iPhone, tap Share in Safari, choose Add to Home Screen, then open Halo from there."
    : !push.supported
      ? "This browser does not support notifications."
      : push.blocked
        ? "Notifications are blocked. Allow them for Halo in your browser or device settings."
        : on
          ? "On. Reminders reach this device even when Halo is closed."
          : "Get reminders on this device, even when Halo is closed.";
  $("#push-toggle").hidden =
    !push.supported || push.needsHomeScreen || push.blocked;
  $("#push-toggle").textContent = on ? "Turn off" : "Turn on";
  $("#push-test").hidden = !on;
}
async function togglePush() {
  const { user } = state.store;
  $("#push-toggle").disabled = true;
  try {
    if (push.enabledFor(user)) await push.disable();
    else {
      await push.enable(user);
      toast("Notifications are on");
    }
    renderPush();
  } catch (error) {
    renderPush();
    $("#push-status").textContent = error.message;
    if (!$("#settings-dialog").open) toast(error.message);
  } finally {
    $("#push-toggle").disabled = false;
  }
}

function updateChatBusy() {
  $("#chat-busy").hidden = !state.chatBusy;
  $("#chat-dialog").setAttribute("aria-busy", String(state.chatBusy));
  $("#chat-dialog .rings").classList.toggle(
    "active",
    state.chatBusy || Boolean(state.recognition),
  );
  for (const selector of [
    "#chat-form button[type=submit]",
    "#new-chat",
    "#conversations",
    "#calendar",
  ]) {
    $(selector).disabled =
      state.chatBusy || (selector.includes("submit") && state.imageBusy);
  }
  $("#attach").disabled = state.chatBusy || state.imageBusy;
  $("#microphone").disabled = state.chatBusy;
  $("#image-file").disabled = state.chatBusy;
  $("#message").readOnly = state.chatBusy;
}
async function chatAction(action) {
  if (state.chatBusy) return;
  const epoch = state.epoch;
  state.chatBusy = true;
  $("#chat-error").textContent = "";
  updateChatBusy();
  try {
    await action(epoch);
  } catch (error) {
    if (epoch === state.epoch) errorAt("#chat-error", error);
  } finally {
    if (epoch === state.epoch) {
      state.chatBusy = false;
      updateChatBusy();
    }
  }
}
async function listConversations() {
  const epoch = state.epoch;
  const data = await api("/ai/conversations");
  if (state.epoch !== epoch) return;
  const select = $("#conversations");
  select.replaceChildren(new Option("New conversation", ""));
  for (const conversation of data.conversations)
    select.add(new Option(conversation.title, conversation.id));
  select.value = state.conversation ?? "";
  select.hidden = !data.conversations.length;
}
async function openConversation(id, before = null) {
  const epoch = state.epoch;
  const data = await api(
    `/ai/conversations/${encodeURIComponent(id)}${before ? `?before_message=${encodeURIComponent(before)}` : ""}`,
  );
  if (state.epoch !== epoch) return;
  state.conversation = id;
  state.messages = before
    ? [...data.messages, ...state.messages]
    : data.messages;
  state.proposals = data.proposals;
  state.hasMore = data.has_more;
  renderChat();
}
function renderChat() {
  const container = $("#messages");
  container.replaceChildren();
  if (!state.messages.length) {
    const welcome = element("section", "welcome");
    welcome.append(
      element("h3", "", "Ask about your tasks"),
      element(
        "p",
        "muted",
        "Halo can read your list, suggest an order, and add or change tasks for you.",
      ),
    );
    const suggestions = element("div", "suggestions");
    for (const text of [
      "What should I work on today?",
      "Which tasks are overdue?",
      "Help me plan my study time",
    ]) {
      suggestions.append(
        button(text, () => {
          $("#message").value = text;
          $("#message").focus();
        }),
      );
    }
    welcome.append(suggestions);
    container.append(welcome);
  }
  if (state.hasMore && state.messages.length) {
    container.append(
      button("Load earlier messages", () =>
        chatAction(() =>
          openConversation(state.conversation, state.messages[0].id),
        ),
      ),
    );
  }
  for (const message of state.messages) {
    const card = element(
      "article",
      `message${message.role === "user" ? " user" : ""}`,
    );
    card.append(
      element("strong", "", message.role === "user" ? "You" : "Halo"),
      document.createTextNode(String(message.content ?? "")),
    );
    container.append(card);
  }
  for (const proposal of state.proposals) {
    const card = element("section", "proposal");
    card.append(
      element(
        "h3",
        "",
        proposal.status === "pending"
          ? "Suggested changes"
          : `Changes: ${proposal.status.replaceAll("_", " ")}`,
      ),
    );
    const list = element("ul");
    for (const operation of proposal.operations ?? []) {
      const item = element(
        "li",
        "",
        `${operation.name.replaceAll("_", " ")} · ${operation.preview_title ?? ""}`,
      );
      const fields = operation.arguments?.fields ?? operation.arguments ?? {};
      const details = Object.entries(fields)
        .filter(([key, value]) => key !== "task_id" && value !== "")
        .map(([key, value]) => {
          const date = key.endsWith("_at") && parseDate(value);
          return `${key.replaceAll("_", " ")}: ${date ? formatReminder(date, new Date()) : value}`;
        })
        .join("\n");
      item.append(element("pre", "", details));
      list.append(item);
    }
    card.append(list);
    if (proposal.status === "pending") {
      const actions = element("div", "proposal-actions");
      actions.append(
        button("Review and apply", () => decide(proposal, true), "primary"),
        button("Dismiss", () => decide(proposal, false)),
      );
      card.append(actions);
    }
    if (proposal.result)
      card.append(
        element("pre", "pre-wrap", JSON.stringify(proposal.result, null, 2)),
      );
    container.append(card);
  }
}
async function decide(proposal, apply) {
  if (state.chatBusy) return;
  if (
    apply &&
    !(await confirmAction(
      "Apply these task changes?",
      proposal.operations
        .map(
          (op) => `${op.name.replaceAll("_", " ")}: ${op.preview_title ?? ""}`,
        )
        .join("\n"),
    ))
  )
    return;
  await chatAction(async (epoch) => {
    const result = await api(
      `/ai/proposals/${encodeURIComponent(proposal.id)}/decision`,
      { method: "POST", body: { confirm: apply }, timeout: 60000 },
    );
    if (epoch !== state.epoch) return;
    await openConversation(state.conversation);
    await syncTasks();
    if (result.status === "partial_or_failed")
      throw new Error(
        "Some changes could not be applied. Review your tasks before requesting a new proposal.",
      );
    toast(apply ? "Task changes reviewed and applied." : "Proposal dismissed.");
  });
}

function removeImage() {
  imageGeneration++;
  if (state.imageUrl) URL.revokeObjectURL(state.imageUrl);
  state.imageUrl = null;
  state.imageText = "";
  $("#image-draft").hidden = true;
  $("#image-preview").removeAttribute("src");
  $("#image-file").value = "";
}
async function attachImage(file) {
  if (!file || state.imageBusy || state.chatBusy) return;
  if (!file.type.startsWith("image/") || file.size > 10 * 1024 * 1024) {
    errorAt("#chat-error", new Error("Choose an image smaller than 10 MB."));
    return;
  }
  removeImage();
  const generation = imageGeneration;
  const epoch = state.epoch;
  state.imageBusy = true;
  state.imageUrl = URL.createObjectURL(file);
  $("#image-preview").src = state.imageUrl;
  $("#image-status").textContent = "Reading text on this device…";
  $("#image-draft").hidden = false;
  updateChatBusy();
  let worker;
  try {
    await loadOCR();
    worker = await Tesseract.createWorker("eng", 1, {
      workerPath: "/vendor/worker.min.js",
      corePath: "/vendor/core",
      langPath: "/vendor/lang",
      workerBlobURL: false,
    });
    const result = await worker.recognize(file);
    if (epoch !== state.epoch || generation !== imageGeneration) return;
    state.imageText = result.data.text.trim();
    $("#image-status").textContent = state.imageText
      ? "Text extracted. Review it below before sending."
      : "No readable text. The AI cannot see images.";
    if (state.imageText) {
      const extracted = `Text extracted from an attached image (may contain errors):\n${state.imageText}`;
      const draft = [$("#message").value, extracted]
        .filter(Boolean)
        .join("\n\n");
      if (draft.length > 4000)
        throw new Error(
          "Extracted text exceeds 4,000 characters. Use a smaller screenshot.",
        );
      $("#message").value = draft;
    }
  } catch (error) {
    if (epoch === state.epoch && generation === imageGeneration) {
      $("#image-status").textContent = "Text recognition unavailable.";
      errorAt("#chat-error", error);
    }
  } finally {
    await worker?.terminate();
    state.imageBusy = false;
    updateChatBusy();
  }
}
let ocrScript;
function loadOCR() {
  ocrScript ??= new Promise((resolve, reject) => {
    const script = document.createElement("script");
    script.src = "/vendor/tesseract.min.js";
    script.onload = resolve;
    script.onerror = () => {
      ocrScript = null;
      script.remove();
      reject(
        new Error("Image recognition could not load. Reconnect and try again."),
      );
    };
    document.head.append(script);
  });
  return ocrScript;
}
function readClientId() {
  try {
    return localStorage.getItem("sync-task-google-client-id") ?? "";
  } catch {
    return "";
  }
}
function openSettings() {
  $("#google-client-id").value = readClientId();
  $("#graduation").value = readLocal(GRADUATION_KEY);
  $("#oauth-origin").textContent = location.origin;
  renderPush();
  const waiting = state.store?.queue.length ?? 0;
  $("#unsent").hidden = !waiting;
  $("#pending-summary").textContent =
    `${waiting === 1 ? "1 change is" : `${waiting} changes are`} only on this device. Halo keeps trying to send ${waiting === 1 ? "it" : "them"}.`;
  $("#settings-dialog").showModal();
}

// Reserved for reaching the daily goal or finishing everything.
let confettiFrame;
function confetti() {
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  cancelAnimationFrame(confettiFrame);
  const canvas = $("#confetti"),
    ctx = canvas.getContext("2d");
  if (!ctx) return;
  const width = innerWidth,
    height = innerHeight,
    ratio = Math.min(devicePixelRatio, 2);
  canvas.width = width * ratio;
  canvas.height = height * ratio;
  ctx.scale(ratio, ratio);
  const colors = ["#8ec9ff", "#72dce9", "#b7d2ff", "#ecce93"];
  const particles = Array.from({ length: 64 }, () => ({
    x: width / 2,
    y: height * 0.4,
    vx: (Math.random() - 0.5) * 11,
    vy: -Math.random() * 9 - 2,
    r: Math.random() * Math.PI,
    color: colors[Math.floor(Math.random() * colors.length)],
  }));
  const start = performance.now();
  const duration = 1500;
  let last = start;
  const draw = (now) => {
    ctx.clearRect(0, 0, width, height);
    if (now - start > duration) return;
    const step = Math.min((now - last) / 16.67, 3);
    last = now;
    ctx.globalAlpha = 1 - (now - start) / duration;
    for (const p of particles) {
      p.vy += 0.16 * step;
      p.x += p.vx * step;
      p.y += p.vy * step;
      ctx.save();
      ctx.translate(p.x, p.y);
      ctx.rotate((p.r += 0.06 * step));
      ctx.fillStyle = p.color;
      ctx.fillRect(-3, -3, 6, 9);
      ctx.restore();
    }
    confettiFrame = requestAnimationFrame(draw);
  };
  confettiFrame = requestAnimationFrame(draw);
}

$("#login-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const submit = $("#login-form button[type=submit]");
  submit.disabled = true;
  $("#login-error").textContent = "";
  try {
    const session = await api("/pb/api/collections/users/auth-with-password", {
      method: "POST",
      auth: false,
      body: {
        identity: $("#email").value.trim(),
        password: $("#password").value,
      },
    });
    $("#password").value = "";
    enterApp(session, $("#remember-me").checked);
  } catch (error) {
    errorAt("#login-error", error);
  } finally {
    submit.disabled = false;
  }
});
$("#logout").addEventListener("click", async () => {
  if (
    (state.store?.queue.length || state.files?.uploads.length) &&
    !(await confirmAction(
      "Sign out with unsynced changes?",
      "Your unsynced edits will remain on this browser for this account. Sign back in on this device to sync them.",
    ))
  )
    return;
  await push.disable().catch(() => {});
  logout();
});
$("#sync").addEventListener("click", syncTasks);
// Phones keep the lengths behind this button.
$("#study-edit").addEventListener("click", () => {
  const editing = $("#study").classList.toggle("editing");
  $("#study-edit").setAttribute("aria-expanded", String(editing));
});
$("#study-start").addEventListener("click", () => {
  if (study.running) study.pause();
  else startStudy();
});
$("#study-time").addEventListener("click", () => {
  if (isPhone() && !study.fresh) focusScreen.open();
});
$("#study-reset").addEventListener("click", () => study.reset());
$("#study-skip").addEventListener("click", () => study.skip());
for (const name of ["focus", "rest"]) {
  const input = $(`#study-${name}`);
  input.addEventListener("input", () =>
    study.setLengths({ [name]: input.valueAsNumber }),
  );
  input.addEventListener("blur", () => {
    input.value = study[name];
  });
}
let shownTime = "";
setInterval(() => {
  if (!study.running) return;
  study.tick();
  // Only when the time on screen changes, to leave the phone alone otherwise.
  if (document.hidden || study.label === shownTime) return;
  shownTime = study.label;
  renderStudy();
}, 250);
renderStudy();
$("#add-task").addEventListener("click", () => editTask());
$("#kind").addEventListener("change", renderKind);
$("#task-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const submit = $("#task-form [type=submit]");
  if (submit.disabled) return;
  submit.disabled = true;
  await saveTask().finally(() => {
    submit.disabled = false;
  });
});
$("#task-form").addEventListener("keydown", (event) => {
  if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
    event.preventDefault();
    $("#task-form").requestSubmit();
  }
});
$("#task-dialog").addEventListener("close", () => {
  // This event arrives late, when the next task may already be open.
  if (!$("#task-dialog").open) resetEditor();
});
// The task itself is one line: Enter saves, and pasted line breaks become spaces.
$("#task-text").addEventListener("keydown", (event) => {
  if (event.key !== "Enter" || event.isComposing) return;
  event.preventDefault();
  if (!event.metaKey && !event.ctrlKey) $("#task-form").requestSubmit();
});
$("#task-text").addEventListener("input", ({ target }) => {
  if (/[\r\n]/.test(target.value))
    target.value = target.value.replace(/\s*[\r\n]+\s*/g, " ");
});
// iPhone lays its keyboard over the page, so open windows move into what is left.
function followKeyboard() {
  const { height, offsetTop, scale } = visualViewport;
  const root = document.documentElement;
  root.classList.toggle("typing", scale === 1 && innerHeight - height > 120);
  root.style.setProperty("--seen-top", `${offsetTop}px`);
  root.style.setProperty("--seen-height", `${height}px`);
}
if (window.visualViewport)
  for (const name of ["resize", "scroll"])
    visualViewport.addEventListener(name, followKeyboard);
$("#delete-task").addEventListener("click", () => {
  const task = state.store.tasks.find(
    (item) => item.id === $("#task-id").value,
  );
  closeDialog($("#task-dialog"));
  if (task) deleteTask(task);
});
$("#remind-choice").addEventListener("change", ({ target: { value } }) => {
  if (value === "set") return;
  $("#task-remind").value =
    value === "pick" ? localInputValue(reminderDate()) : value;
  $("#task-remind").hidden = value !== "pick";
  reminderChanged();
});
$("#task-remind").addEventListener("change", reminderChanged);
$("#task-repeat").addEventListener("change", (event) => {
  const { value } = event.target;
  const custom = value === "custom";
  if (!custom) state.editor.repeat = value;
  else if (!state.editor.repeat)
    state.editor.repeat = `1w:${weekday(reminderDate())}`;
  renderRepeat(custom);
});
$("#repeat-custom").addEventListener("input", customRepeatChanged);
$("#paste-image").hidden = !navigator.clipboard?.read;
$("#paste-image").addEventListener("click", pasteImage);
$("#add-files").addEventListener("click", () => $("#file-input").click());
$("#file-input").addEventListener("change", (event) => {
  addFiles([...event.target.files]);
  event.target.value = "";
});
$("#push-toggle").addEventListener("click", togglePush);
$("#push-test").addEventListener("click", async () => {
  try {
    await push.test();
    $("#push-status").textContent = "Test sent. It should appear in a moment.";
  } catch (error) {
    $("#push-status").textContent = error.message;
  }
});
$("#search").addEventListener("input", (event) => {
  state.search = event.target.value.trim().toLowerCase();
  renderTasks();
});

// Paste or drop a screenshot anywhere: it joins the open task or starts a new one.
function receiveFiles(files) {
  if ($("#task-dialog").open) {
    if (state.files.ready) addFiles(files);
  } else if (state.store && !document.querySelector("dialog[open]"))
    editTask(null, files);
}
document.addEventListener("paste", (event) => {
  const files = [...(event.clipboardData?.files ?? [])];
  if (!files.length || event.defaultPrevented || $("#chat-dialog").open) return;
  event.preventDefault();
  receiveFiles(files);
});
const carriesFiles = (event) => event.dataTransfer?.types.includes("Files");
document.addEventListener("dragover", (event) => {
  if (!carriesFiles(event)) return;
  event.preventDefault();
  $("#drop-hint").hidden = false;
});
document.addEventListener("dragleave", (event) => {
  if (!event.relatedTarget) $("#drop-hint").hidden = true;
});
document.addEventListener("drop", (event) => {
  if (!carriesFiles(event)) return;
  event.preventDefault();
  $("#drop-hint").hidden = true;
  receiveFiles([...event.dataTransfer.files]);
});
document.addEventListener("keydown", (event) => {
  if (
    !state.store ||
    event.metaKey ||
    event.ctrlKey ||
    event.altKey ||
    document.querySelector("dialog[open]") ||
    event.target.closest?.("input:not([type=checkbox]), textarea, select")
  )
    return;
  if (event.key === "n") editTask();
  else if (event.key === "/") $("#search").focus();
  else return;
  event.preventDefault();
});
for (const node of document.querySelectorAll("[data-close]"))
  node.addEventListener("click", () =>
    closeDialog($(`#${node.dataset.close}`)),
  );
for (const node of document.querySelectorAll("[data-view]"))
  node.addEventListener("click", () => {
    state.view = node.dataset.view;
    state.search = "";
    $("#search").value = "";
    for (const item of document.querySelectorAll("[data-view]")) {
      item.classList.toggle("selected", item === node);
      if (item === node) item.setAttribute("aria-current", "page");
      else item.removeAttribute("aria-current");
    }
    renderTasks();
  });
$("#open-chat").addEventListener("click", () => {
  $("#chat-dialog").showModal();
  renderChat();
  chatAction(listConversations);
});
$("#new-chat").addEventListener("click", () => {
  state.conversation = null;
  state.messages = [];
  state.proposals = [];
  state.hasMore = false;
  $("#conversations").value = "";
  renderChat();
});
$("#conversations").addEventListener("change", (event) => {
  if (event.target.value)
    chatAction(() => openConversation(event.target.value));
  else $("#new-chat").click();
});
$("#chat-form").addEventListener("submit", (event) => {
  event.preventDefault();
  const message = $("#message").value.trim();
  if (!message || state.imageBusy || state.recognition) return;
  if (message.length > 4000) {
    errorAt(
      "#chat-error",
      new Error("Shorten the message to 4,000 characters."),
    );
    return;
  }
  chatAction(async (epoch) => {
    const availability = state.calendarIncluded
      ? await state.calendar.availability()
      : null;
    const data = await api("/ai/chat", {
      method: "POST",
      timeout: 500000,
      body: {
        message,
        conversation_id: state.conversation,
        local_time: new Date().toISOString(),
        time_zone: Intl.DateTimeFormat().resolvedOptions().timeZone,
        ...(availability ? { calendar_availability: availability } : {}),
      },
    });
    if (epoch !== state.epoch) return;
    $("#message").value = "";
    removeImage();
    await openConversation(data.conversation_id);
    await listConversations();
    $("#messages").scrollTop = $("#messages").scrollHeight;
  });
});
$("#settings").addEventListener("click", openSettings);
$("#settings-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const id = $("#google-client-id").value.trim();
  if (id && !id.endsWith(".apps.googleusercontent.com")) {
    toast("That client ID should end in .apps.googleusercontent.com.");
    return;
  }
  try {
    localStorage.setItem("sync-task-google-client-id", id);
    localStorage.setItem(GRADUATION_KEY, $("#graduation").value);
    renderSemester();
  } catch {
    toast("Browser storage is unavailable.");
    return;
  }
  state.calendar.disconnect();
  state.calendarIncluded = false;
  $("#calendar-label").textContent = "Connect Calendar";
  closeDialog($("#settings-dialog"));
  if (id) {
    try {
      await state.calendar.prepare(id);
      toast("Calendar is ready. Open chat and tap Connect Calendar.");
    } catch (error) {
      toast(error.message);
    }
  }
});
$("#calendar").addEventListener("click", async () => {
  if (state.calendarIncluded) {
    state.calendar.disconnect();
    state.calendarIncluded = false;
    $("#calendar-label").textContent = "Connect Calendar";
    return;
  }
  const clientId = readClientId();
  if (!clientId) {
    openSettings();
    return;
  }
  if (!state.calendar.client) {
    try {
      await state.calendar.prepare(clientId);
      toast("Google sign-in is ready. Tap Connect Calendar again.");
    } catch (error) {
      errorAt("#chat-error", error);
    }
    return;
  }
  const epoch = state.epoch;
  try {
    await state.calendar.connect();
    if (epoch === state.epoch) {
      state.calendarIncluded = true;
      $("#calendar-label").textContent = "Disconnect Calendar";
    }
  } catch (error) {
    if (epoch === state.epoch) errorAt("#chat-error", error);
  }
});
$("#attach").addEventListener("click", () => $("#image-file").click());
$("#image-file").addEventListener("change", (event) =>
  attachImage(event.target.files[0]),
);
$("#remove-image").addEventListener("click", removeImage);
$("#message").addEventListener("paste", (event) => {
  const item = [...(event.clipboardData?.items ?? [])].find((entry) =>
    entry.type.startsWith("image/"),
  );
  if (item) {
    event.preventDefault();
    attachImage(item.getAsFile());
  }
});
const SpeechRecognition =
  globalThis.SpeechRecognition || globalThis.webkitSpeechRecognition;
$("#microphone").addEventListener("click", () => {
  if (!SpeechRecognition) {
    toast(
      "Use the microphone on your iPhone keyboard to dictate into the message box.",
    );
    $("#message").focus();
    return;
  }
  if (state.recognition) {
    state.recognition.stop();
    return;
  }
  if (
    !confirm(
      "Browser dictation may send audio to your browser provider. Continue? You can also use keyboard dictation.",
    )
  )
    return;
  const recognition = new SpeechRecognition();
  const draft = $("#message").value;
  const epoch = state.epoch;
  recognition.lang = navigator.language;
  recognition.interimResults = false;
  recognition.onresult = (event) => {
    if (epoch === state.epoch)
      $("#message").value = [draft, event.results[0][0].transcript]
        .filter(Boolean)
        .join(" ")
        .slice(0, 4000);
  };
  recognition.onerror = () => {
    if (epoch === state.epoch)
      toast("Dictation unavailable. Try the keyboard microphone.");
  };
  recognition.onend = () => {
    if (state.recognition === recognition) {
      state.recognition = null;
      $("#microphone").replaceChildren(icon("mic"));
      updateChatBusy();
    }
  };
  state.recognition = recognition;
  $("#microphone").replaceChildren(icon("stop"));
  updateChatBusy();
  try {
    recognition.start();
  } catch {
    recognition.onend();
    toast("Microphone could not start.");
  }
});
window.addEventListener("online", syncTasks);
window.addEventListener("offline", renderSync);
document.addEventListener("visibilitychange", () => {
  if (document.hidden || !state.session) return;
  refreshSession().catch((error) => errorAt("#task-error", error));
  syncTasks();
});
setInterval(() => {
  if (document.hidden) return;
  // Also moves reminders into Overdue as they pass.
  renderTasks();
  syncTasks();
}, 30000);
setInterval(() => {
  if (state.session && !document.hidden)
    refreshSession().catch((error) => errorAt("#task-error", error));
}, 5 * 60000);
window.addEventListener("beforeunload", (event) => {
  if (
    state.chatBusy ||
    state.store?.queue.length ||
    state.files?.uploads.length
  ) {
    event.preventDefault();
    event.returnValue = "";
  }
});
// Closing the page ends the Undo window.
window.addEventListener("pagehide", commitDelete);
if ("serviceWorker" in navigator && isSecureContext) {
  let worker = null;
  let checked = Date.now();
  let updating = false;
  let touched = false;
  for (const name of ["pointerdown", "keydown"])
    addEventListener(name, () => (touched = true), { once: true });
  const idle = () =>
    !study.running &&
    !state.chatBusy &&
    !state.deleting &&
    !document.querySelector("dialog[open]");
  const update = () => {
    updating = true;
    worker.waiting?.postMessage("activate");
  };
  // Halo opens from this device and fetches a new version quietly. It is used
  // at once if you have not started anything, and otherwise when you leave.
  const ready = () => {
    if (!worker.waiting || !navigator.serviceWorker.controller) return;
    if (!touched && idle()) update();
    else if (idle()) toast("A new version of Halo is ready.", "Update", update);
  };
  navigator.serviceWorker
    .register("/sw.js")
    .then((registration) => {
      worker = registration;
      const watch = () =>
        worker.installing?.addEventListener("statechange", ready);
      worker.addEventListener("updatefound", watch);
      watch();
      ready();
    })
    .catch(() => {});
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) {
      if (Date.now() - checked < 5 * 60000) return;
      checked = Date.now();
      worker?.update().catch(() => {});
    } else if (worker?.waiting && idle()) update();
  });
  navigator.serviceWorker.addEventListener("controllerchange", () => {
    if (updating) location.reload();
  });
  navigator.serviceWorker.addEventListener("message", (event) =>
    openLinkedTask(event.data?.openTask),
  );
}
const savedSession = browserSession.load();
if (savedSession) {
  state.session = savedSession;
  $("#remember-me").checked = browserSession.remember;
  // Show the tasks saved on this device at once. The server still checks the
  // sign-in, and api() signs out if it is no longer valid.
  enterApp(savedSession);
  refreshSession().catch(() => {});
}
// Signing out a remembered account also signs that account out in other open tabs.
window.addEventListener("storage", (event) => {
  if (event.key !== REMEMBER_KEY || !state.session || !browserSession.remember)
    return;
  if (event.newValue === null) {
    logout();
    return;
  }
  try {
    const saved = JSON.parse(event.newValue);
    if (saved.session?.record?.id !== state.session.record.id) logout();
  } catch {
    logout();
  }
});

$("#export-edits").addEventListener("click", () => {
  if (!state.store) return;
  const blob = new Blob(
    [
      JSON.stringify(
        { tasks: state.store.tasks, queue: state.store.queue },
        null,
        2,
      ),
    ],
    { type: "application/json" },
  );
  const url = URL.createObjectURL(blob);
  const link = element("a");
  link.href = url;
  link.download = "sync-task-offline-edits.json";
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
});
$("#discard-edits").addEventListener("click", async () => {
  if (!state.store?.queue.length) {
    toast("There is nothing to discard.");
    return;
  }
  const store = state.store;
  if (
    !(await confirmAction(
      "Discard unsynced edits?",
      "These changes are only on this device, so they will be gone. Tasks on your server stay as they are.",
    ))
  )
    return;
  if (state.store !== store) return;
  try {
    store.discardEdits();
  } catch (error) {
    toast(error.message);
    if (store.running) return;
  }
  closeDialog($("#settings-dialog"));
  renderTasks();
  await syncTasks();
});
