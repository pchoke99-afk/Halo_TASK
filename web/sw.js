const CACHE = "sync-task-shell-__BUILD_ID__";
const SHELL = [
  "/",
  "/index.html",
  "/styles.css",
  "/inter.woff2",
  "/src/app.js",
  "/src/tasks.js",
  "/src/calendar.js",
  "/src/browser_session.js",
  "/src/files.js",
  "/src/push.js",
  "/src/reminders.js",
  "/src/semester.js",
  "/src/study.js",
  "/src/halo.js",
  "/src/focus.js",
  "/apple-touch-icon.png",
  "/icon.svg",
  "/icon-192.png",
  "/icon-512.png",
  "/manifest.webmanifest",
];
self.addEventListener("install", (event) => {
  event.waitUntil(caches.open(CACHE).then((cache) => cache.addAll(SHELL)));
});
self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) =>
        Promise.all(
          keys
            .filter(
              (key) => key.startsWith("sync-task-shell-") && key !== CACHE,
            )
            .map((key) => caches.delete(key)),
        ),
      )
      .then(() => self.clients.claim()),
  );
});
self.addEventListener("fetch", (event) => {
  const url = new URL(event.request.url);
  // Never cache API calls, user data, OAuth URLs, or cross-origin responses.
  if (
    event.request.method !== "GET" ||
    url.origin !== self.location.origin ||
    url.search ||
    !(SHELL.includes(url.pathname) || url.pathname.startsWith("/vendor/"))
  )
    return;
  event.respondWith(
    fetch(event.request)
      .then((response) => {
        if (response.ok && response.type === "basic") {
          const copy = response.clone();
          event.waitUntil(
            caches.open(CACHE).then((cache) => cache.put(event.request, copy)),
          );
        }
        return response;
      })
      .catch(() =>
        caches
          .match(event.request)
          .then((cached) => cached || Response.error()),
      ),
  );
});

self.addEventListener("push", (event) => {
  let data = {};
  try {
    data = event.data.json();
  } catch {
    // iOS revokes permission if a push shows nothing, so always show something.
  }
  event.waitUntil(
    self.registration.showNotification(data.title || "Halo", {
      body: data.body || "Open Halo to see your reminder.",
      tag: data.tag || data.task || "halo",
      icon: "/icon-192.png",
      data: { task: data.task },
    }),
  );
});
self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const task = event.notification.data?.task;
  event.waitUntil(
    self.clients
      .matchAll({ type: "window", includeUncontrolled: true })
      .then(async ([client]) => {
        if (!client) {
          await self.clients.openWindow(task ? `/#task=${task}` : "/");
          return;
        }
        await client.focus();
        if (task) client.postMessage({ openTask: task });
      }),
  );
});
