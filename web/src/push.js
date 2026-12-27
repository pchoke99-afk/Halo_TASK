const USER_KEY = "halo-push-user";

function decodeKey(value) {
  const raw = atob(value.replaceAll("-", "+").replaceAll("_", "/"));
  return Uint8Array.from(raw, (character) => character.charCodeAt(0));
}
function sameKey(buffer, key) {
  if (!buffer) return false;
  const current = new Uint8Array(buffer);
  return (
    current.length === key.length && current.every((byte, i) => byte === key[i])
  );
}

/** Reminder notifications for this browser, delivered even while Halo is closed. */
export class Push {
  constructor(
    api,
    { browser = globalThis, storage = globalThis.localStorage } = {},
  ) {
    this.api = api;
    this.browser = browser;
    this.storage = storage;
  }

  get supported() {
    return Boolean(
      this.browser.navigator?.serviceWorker &&
      this.browser.PushManager &&
      this.browser.Notification,
    );
  }

  /** iPhone only allows notifications for web apps opened from the Home Screen. */
  get needsHomeScreen() {
    const { navigator } = this.browser;
    const apple =
      /iPhone|iPad/.test(navigator.userAgent) ||
      (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
    return apple && navigator.standalone !== true;
  }

  get blocked() {
    return this.supported && this.browser.Notification.permission === "denied";
  }

  enabledFor(user) {
    return (
      this.supported &&
      this.browser.Notification.permission === "granted" &&
      this.storage.getItem(USER_KEY) === user
    );
  }

  async subscription() {
    const registration = await this.browser.navigator.serviceWorker.ready;
    return registration.pushManager.getSubscription();
  }

  async enable(user) {
    // Safari requires the permission prompt to come first, directly from the tap.
    const permission = await this.browser.Notification.requestPermission();
    if (permission !== "granted")
      throw new Error(
        "Notifications are blocked for Halo. Allow them in your device settings.",
      );
    await this.register();
    this.storage.setItem(USER_KEY, user);
  }

  async register() {
    const { key } = await this.api("/push/key");
    const serverKey = decodeKey(key);
    const registration = await this.browser.navigator.serviceWorker.ready;
    let subscription = await registration.pushManager.getSubscription();
    if (
      subscription &&
      !sameKey(subscription.options.applicationServerKey, serverKey)
    ) {
      await subscription.unsubscribe();
      subscription = null;
    }
    subscription ??= await registration.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey: serverKey,
    });
    const { endpoint, keys } = subscription.toJSON();
    await this.api("/push/subscribe", {
      method: "POST",
      body: {
        endpoint,
        keys,
        // Repeating reminders keep their local time when the clocks change.
        zone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      },
    });
  }

  /** Renews the sign-in used for reminders, or detaches a previous account. */
  async resume(user) {
    if (!this.supported) return;
    const owner = this.storage.getItem(USER_KEY);
    if (!owner) return;
    if (owner !== user) await this.disable();
    else if (this.enabledFor(user)) await this.register();
  }

  async disable() {
    this.storage.removeItem(USER_KEY);
    if (!this.supported) return;
    const subscription = await this.subscription();
    if (!subscription) return;
    // Unsubscribing locally is enough to stop delivery if the server is offline.
    await subscription.unsubscribe();
    await this.api("/push/unsubscribe", {
      method: "POST",
      body: { endpoint: subscription.endpoint },
    });
  }

  /** Asks the server to announce the end of a timer. Zero seconds cancels it. */
  async timer(seconds, resting) {
    const subscription = await this.subscription();
    await this.api("/push/timer", {
      method: "POST",
      body: { endpoint: subscription?.endpoint ?? "", seconds, resting },
    });
  }

  async test() {
    const subscription = await this.subscription();
    await this.api("/push/test", {
      method: "POST",
      body: { endpoint: subscription?.endpoint ?? "" },
    });
  }
}
