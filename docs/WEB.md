# iPhone and browser access

The native iOS target has been retired. `web/` is a standalone HTML, CSS, and JavaScript app; it does not require Flutter, an Apple Developer subscription, certificates, or periodic re-signing. The Mac and Windows apps are built with Flutter.

The web app connects to the **same existing PocketBase tasks and Python/Ollama assistant**. It includes task creation/editing/completion/deletion with undo, search, screenshots and files, reminders, offline edits, conversation history, and explicit AI proposal approval.

The daily goal is three completed tasks, resetting at local midnight. Completing more tasks keeps the bar at 100%. Deleting a completed task keeps its daily credit, while reopening it removes that credit. Today's completion IDs are saved per account on each device or browser. Other devices count completions when they sync the task records. A completion deleted before another device sees it cannot be recovered there. The Mac and Windows apps use the same goal.

## Build

Use Node.js 22 or later. From the repository root:

```sh
cd web
npm ci --ignore-scripts
npm run check
npm test
npm run build
```

`web/dist/` is generated and ignored by Git. OCR dependencies are pinned in `package-lock.json` and bundled from installed packages; browser images never go to a CDN or the AI server. OCR downloads only when you attach an image. GitHub's **Browser app** workflow also provides a ready-to-deploy `Sync-Task-Web` artifact.

For a visual preview, run `python3 -m http.server 8141 --bind 127.0.0.1 --directory web/dist` from the repository root. A static-only preview cannot sign in without the configured reverse proxy.

## Deploy to the existing Ubuntu server

These instructions assume PocketBase listens on host port 8090 and the assistant listens on **127.0.0.1:8080**, as in the existing deployment. The new service uses **127.0.0.1:8081**. It does not mount any PocketBase directories, create database volumes, change PocketBase rules, or restart the AI services.

On the development Mac, after building:

```sh
ssh YOUR_USER@YOUR_SERVER 'mkdir -p ~/services/sync-task-web'
scp -r web/dist web/deploy web/compose.yaml web/.dockerignore \
  YOUR_USER@YOUR_SERVER:services/sync-task-web/
```

On Ubuntu:

```sh
cd ~/services/sync-task-web
sh deploy/start.sh
```

The script uses sudo for Docker and Tailscale. It creates the separate Compose project **sync-task-web**, validates the configuration, builds/starts only `web`, checks local HTTP, and enables private Tailscale HTTPS. It refuses to overwrite an existing Tailscale service on port 443. On subsequent updates, if that route already belongs to Sync Task, rebuild only the web container:

```sh
cd ~/services/sync-task-web
sudo docker compose -p sync-task-web build web
sudo docker compose -p sync-task-web up -d --no-deps web
```

Check the address with `tailscale serve status`. Open its **https://…ts.net/** URL with Tailscale connected on your iPhone, then sign in with your existing task account. Safari → Share → **Add to Home Screen** adds the browser app. Delete the old native iOS app on the phone only after confirming the browser shows your tasks; any unsynced native edits should be synchronized first.

The server must remain powered on and connected for synchronization and AI. The browser frontend does not require the Mac or its SSH tunnel. Tailscale Serve shares inside your tailnet; do **not** use Funnel or open router ports for this deployment.

## Updating the server

From the repository folder on the Mac, upload the update. This changes nothing that is running:

```sh
git archive HEAD web notifier pb_hooks pb_migrations deploy | ssh YOUR-USER@YOUR-SERVER \
  'rm -rf ~/services/halo-update && mkdir -p ~/services/halo-update && tar x -C ~/services/halo-update'
```

Then run it. It asks for the server password:

```sh
ssh -t YOUR-USER@YOUR-SERVER 'sudo sh ~/services/halo-update/deploy/update-server.sh'
```

It builds everything first, backs up to `~/halo-backups`, rehearses the database change on a copy, and puts the previous version back if a step fails. It also closes public sign-ups, restricts the database folder to root, and keeps completed tasks for one week.

## Attachments and reminders

Both need `pb_migrations/1798300000_reminders_and_files.js` on PocketBase. It adds an optional `remind_at` field to tasks and an owner-only `task_files` collection, and leaves existing tasks and rules alone. Until it is applied, the apps hide these features. **Back up `pb_data` before applying it, and try it on a copy first.** It has no automatic rollback: restore the backup to undo it.

Files are limited to 10 MB each and 10 per task. They are private to the account, and files added offline upload later.

Phone notifications also need the small service in `notifier/`. It is a separate Compose project, listens only on `127.0.0.1:8082`, and is reached through the web app's existing private HTTPS address. It keeps each subscribed device's push address and PocketBase session token in its own volume, so treat that volume as sensitive. The server needs outbound internet access to reach Apple, Google, Mozilla or Microsoft push services.

```sh
cd ~/services/halo-notify
sudo docker compose -p halo-notify up -d --build
```

On the iPhone (iOS 16.4 or later): open Halo in Safari, choose Share → **Add to Home Screen**, open it from the new icon, then turn on notifications from the menu. Safari tabs cannot receive notifications on iPhone. The icon badge shows open tasks and updates when Halo is opened. A home screen widget is not possible for a web app.

## Google Calendar for the browser

Desktop OAuth credentials cannot be reused here. In your existing Google Cloud project:

1. Keep Google Calendar API enabled.
2. Google Auth Platform → Clients → Create client → **Web application**.
3. Add your exact Tailscale HTTPS origin under **Authorized JavaScript origins** (no path or trailing slash). This browser token flow does not use a client secret or a redirect endpoint.
4. Add your Google account under Audience → Test users while the OAuth app is in testing.
5. Copy only the **client ID** into Halo Sync's Settings, save it, then open Halo and select **Connect Calendar**.

Google credentials/tokens are not synced from the desktop Keychain. The public client ID is saved locally; Google access tokens remain in memory until expiry, sign-out, or page reload. Only primary-calendar busy intervals for the next 14 days go to the assistant, never Google tokens or event names. Reconnect Calendar when the token expires.

See Google's [browser token flow documentation](https://developers.google.com/identity/oauth2/web/guides/use-token-model).

## Input, offline behavior, and privacy

- **Microphone:** use Safari/iPhone keyboard dictation. Browsers that provide SpeechRecognition expose a dictation button after an explicit audio-processing notice. Browser speech recognition may use the browser vendor's service; it is not claimed to be local. Recording never auto-sends a message.
- **Images:** paste an image into the message field or attach one. Tesseract runs OCR locally and inserts editable extracted text. Review before sending; Qwen2.5:3B cannot see the image. Images are not uploaded. The bundled OCR language is English.
- **Offline:** the app shell is cached after the first visit. Task copies and queued edits are stored in browser local storage, partitioned by task account. Lost create/delete responses are reconciled without duplicate writes. Conflicting remote edits stop the queue; Settings lets you export your offline copy before explicitly discarding queued edits and reloading server data.
- **Authentication:** **Keep me signed in on this device** is on by default and keeps the PocketBase login token in persistent browser storage. It lasts 30 days from the last renewal by the server, which happens whenever Halo is used, unless the server token expires or is revoked earlier. Unticked, the token stays in tab-scoped session storage. Restored sessions are checked with PocketBase. Only the token and account ID are stored, never the password or Google tokens. Browser storage can be read by scripts on this origin; untick it on anything but a trusted personal device. Sign-out clears the session, assistant messages, drafts, and Google tokens from memory. Offline task copies intentionally remain for later synchronization. Browser storage is not macOS Keychain: use a trusted device and device encryption.
- **Caching:** the service worker never caches API requests, OAuth requests, or URLs with query strings. API calls use explicit bearer authorization. CSP, no-referrer, anti-framing, no-sniff, and method/path restrictions are set by Nginx. The proxy deliberately excludes PocketBase's admin routes.
- **Concurrency:** server update timestamps help catch conflicts during offline replay. They do not provide a server-side atomic compare-and-swap transaction; PocketBase owner-only API rules remain essential.
- **AI:** existing account/ownership checks and preview/confirm flow remain server-side. Long requests stay bounded. A failed/ambiguous confirmation is never automatically replayed; inspect tasks before retrying.
- **Cross-device updates:** the web app polls while visible every 30 seconds and refreshes when brought to the foreground. Open the new version after a reload if a service-worker update is waiting.

No new paid AI provider, subscription, or Apple enrollment is introduced. Existing hardware, internet, electricity, and any provider quotas still apply. The web deployment files use loopback upstreams and do not bundle credentials or Google tokens.

## Rollback

To stop only the new web service:

```sh
cd ~/services/sync-task-web
sudo docker compose -p sync-task-web stop web
```

Remove the HTTPS route only if it still points to this web service:

```sh
sudo tailscale serve --https=443 off
```

Neither command deletes PocketBase data, AI history, models, or Docker volumes.
