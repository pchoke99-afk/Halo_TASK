# Halo Sync

A task manager for desktop and browsers, synchronized through PocketBase. Halo helps create and update tasks using a self-hosted Ollama chatbot; changes are proposed for review and require confirmation before saving.

Tasks can hold screenshots and files, and reminders arrive as notifications. Reminders can repeat, such as every two weeks on Monday; finishing one moves the task on to its next time. Attachments, and reminders on iPhone, need a [one-time server update](docs/WEB.md#attachments-and-reminders).

| Folder | What it is |
| --- | --- |
| `lib/`, `macos/`, `windows/`, `test/` | Mac and Windows app (Flutter) |
| `web/` | iPhone and browser app |
| `backend/` | Halo assistant service |
| `notifier/` | iPhone and browser notifications |
| `pb_migrations/` | Database updates |
| `pb_hooks/` | Deletes tasks one week after they are completed |
| `deploy/` | Server update script |
| `docs/` | Setup guides |
| `release/` | Finished builds from `./build.sh`; not in Git |

## Build

Use Flutter **3.47.2** and Node.js **22** or later. On the Mac, this builds everything ready to install or deploy into `release/`:

```sh
./build.sh
```

Windows builds come from the [Desktop builds](https://github.com/pchoke99-afk/Halo_TASK/actions/workflows/windows.yml) workflow; see [Windows setup](docs/WINDOWS.md). iPhone and server setup is in [the web guide](docs/WEB.md).

## Study mode and the semester countdown

The timer under the progress ring alternates focus and break, with lengths you choose. On Mac and Windows the system announces the end even if Halo is hidden. On a phone it fills the screen, works sideways and keeps the display on; the server sends the alert, so it arrives even when the phone is locked. Settings are kept per device.

The countdown covers Rutgers–New Brunswick fall and spring semesters through Spring 2029. When [Rutgers](https://scheduling.rutgers.edu/academic-calendar/) publishes changes, update both `lib/semester.dart` and `web/src/semester.js`.

## Development

```sh
flutter analyze
flutter test
flutter run -d macos --dart-define=AI_BACKEND_URL=http://127.0.0.1:18080
```

The assistant is reached through an SSH tunnel, which must be running:

```sh
ssh -N -L 18080:127.0.0.1:8080 YOUR-USER@YOUR-SERVER
```

The default PocketBase address is `http://YOUR-SERVER:8090`, reachable through your Tailscale network. Override `POCKETBASE_URL` and `AI_BACKEND_URL` with `--dart-define`. The AI endpoint must be HTTPS or local loopback HTTP.

## Assistant and Calendar

- A floating Halo ring button opens chat; approved proposals create, update, complete, or delete tasks.
- Ubuntu runs only the Python assistant backend and Ollama. The current local model is `qwen2.5:3b`; no paid AI API key is required. CPU inference may take several minutes.
- Google Calendar uses **Desktop OAuth**, not an API key. It reads only primary-calendar busy times for 14 days. Google credentials and tokens stay in each desktop's secure storage; only validated busy intervals are sent to the assistant.
- Mac dictation uses on-device speech recognition; image paste uses local OCR and sends extracted text, not images. The current model is not a vision model.
- Scheduling metadata remains disabled on production until a separate schema migration is approved. Study times can be proposed in task descriptions.

## Server updates

On the **Mac**, upload only the backend source:

```sh
scp backend/service.py YOUR-USER@YOUR-SERVER:services/sync-task-ai/
```

On **Ubuntu**, update only the assistant container:

```sh
cd ~/services/sync-task-ai
sudo docker compose -p sync-task-ai build assistant
sudo docker compose -p sync-task-ai up -d --no-deps assistant
```

These commands retain Docker volumes and do not mount, replace, or migrate PocketBase data. Back up production data and configurations separately. Never commit `.env`, OAuth JSON files, tokens, or databases.

## Verification and references

```sh
cd backend
python3 -m unittest discover -s tests
```

Backend tests isolate fake task data and temporary history. Real PocketBase integration checks require an explicitly configured disposable test instance. `backend/smoke_ollama.py` checks a real local model against synthetic tasks without connecting to production PocketBase.

- [Deployment and migration guidance](docs/AI_DEPLOYMENT.md)
- [iPhone browser app and hosting](docs/WEB.md)
- [Flutter Windows packaging](https://docs.flutter.dev/platform-integration/windows/building)
