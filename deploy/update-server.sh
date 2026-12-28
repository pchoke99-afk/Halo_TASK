#!/bin/sh
# Updates a Halo server: database, cleanup, notifications and web app.
# Run it on the server from the uploaded folder. It backs everything up first,
# rehearses the database change on a copy, and undoes it if anything fails.
set -eu
[ "$(id -u)" = 0 ] || exec sudo sh "$0" "$@"

here=$(cd "$(dirname "$0")/.." && pwd)
services=$(dirname "$here")
owner=$(stat -c %u:%g "$here")
backup=$(dirname "$services")/halo-backups/$(date +%Y%m%d-%H%M%S)
trial=halo-update-trial
# Only these. Task scheduling is a separate, optional change.
migrations='1798300000_reminders_and_files.js 1798400000_close_signups.js 1798500000_repeating_reminders.js 1798600000_notes.js'
selected=$here/.migrations
umask 077

say() { printf '\n==> %s\n' "$*"; }
fail() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }
status() { curl -s -o /dev/null -m 5 -w '%{http_code}' "$@" || true; }
wait_for() {
  for _ in $(seq 30); do
    [ "$(status "$1")" = 200 ] && return 0
    sleep 1
  done
  return 1
}

for file in pb_hooks/task_cleanup.pb.js notifier/compose.yaml \
  web/compose.yaml web/build.mjs web/deploy/nginx.conf; do
  [ -e "$here/$file" ] || fail "The upload is incomplete: $file is missing."
done
rm -rf "$selected"
mkdir "$selected"
for file in $migrations; do cp "$here/pb_migrations/$file" "$selected/"; done
[ -d "$services/sync-task-web" ] || fail 'The current web app folder was not found.'

say 'Finding PocketBase'
pocketbase=
for id in $(docker ps -q); do
  binary=$(docker top "$id" -eo pid,args | awk '/pocketbase.* serve/ {print $2; exit}')
  [ -n "$binary" ] || continue
  [ -z "$pocketbase" ] || fail 'More than one PocketBase is running.'
  pocketbase=$id
  program=$binary
done
[ -n "$pocketbase" ] || fail 'PocketBase is not running in Docker.'
image=$(docker inspect -f '{{.Image}}' "$pocketbase")
mounted() {
  docker inspect -f '{{range .Mounts}}{{println .Destination .Source}}{{end}}' "$pocketbase" |
    awk -v name="$1" '$1 ~ "/" name "$" {sub(/^[^ ]+ /, ""); print; exit}'
}
data=$(mounted pb_data)
hooks=$(mounted pb_hooks)
[ -f "$data/data.db" ] || fail 'The PocketBase data folder was not found.'
[ -d "$hooks" ] || fail 'The PocketBase hooks folder was not found.'
version=$(docker exec "$pocketbase" "$program" --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
minor=$(echo "$version" | cut -d. -f2)
[ "${version%%.*}" != 0 ] || [ "${minor:-0}" -ge 23 ] || fail "PocketBase $version is too old. It needs 0.23 or later."
echo "PocketBase ${version:-(unknown version)}, data in $data"
free=$(df -Pk "$services" | awk 'NR==2 {print $4}')
need=$(du -sk "$data" | cut -f1)
[ "$free" -gt $((need * 3 + 2000000)) ] || fail 'There is not enough free disk space.'

# Counts records, and with "after" also checks what the update should have added.
inspect() {
  python3 -I - "$1" "$2" <<'PY'
import json, sqlite3, sys
db = sqlite3.connect(f"file:{sys.argv[1]}/data.db?mode=ro", uri=True)
if db.execute("pragma integrity_check").fetchone()[0] != "ok":
    sys.exit("The database is damaged.")
if sys.argv[2] == "after":
    rows = db.execute("select name, createRule, fields from _collections").fetchall()
    found = {name: (rule, {f["name"] for f in json.loads(fields)}) for name, rule, fields in rows}
    if not {"remind_at", "repeat", "is_note"} <= found["tasks"][1] or "task_files" not in found or found["users"][0] is not None:
        sys.exit("The database update is incomplete.")
print(*(db.execute(f"select count(*) from {table}").fetchone()[0] for table in ("tasks", "users")))
PY
}
migrate() {
  docker run --rm --network none --entrypoint "$program" \
    -v "$1:/halo-data" -v "$selected:/halo-migrations:ro" \
    "$image" migrate up --dir /halo-data --migrationsDir /halo-migrations
}

stage=before
finish() {
  code=$?
  trap - EXIT INT TERM HUP
  docker rm -f "$trial" >/dev/null 2>&1 || true
  rm -rf "$backup/trial"
  if [ "$code" != 0 ]; then
    case $stage in
      stopped) docker start "$pocketbase" >/dev/null ;;
      database)
        say 'Putting your database back as it was'
        docker stop "$pocketbase" >/dev/null 2>&1 || true
        find "$data" -mindepth 1 -delete
        cp -a "$backup/pb_data/." "$data/"
        chmod "$(stat -c %a "$backup/pb_data")" "$data"
        cp -a "$backup/pb_hooks/." "$hooks/"
        docker start "$pocketbase" >/dev/null
        ;;
      web)
        say 'Putting the previous web app back'
        rm -rf "$services/sync-task-web"
        cp -a "$backup/sync-task-web" "$services/sync-task-web"
        (cd "$services/sync-task-web" && docker compose -p sync-task-web up -d --build --no-deps web) || true
        ;;
    esac
    printf '\nThe update did not finish.\n' >&2
    [ ! -d "$backup" ] || echo "Your backup is in $backup" >&2
  fi
  exit "$code"
}
trap finish EXIT
trap 'exit 130' INT TERM HUP

# Everything that needs the internet happens before anything is changed.
say 'Building the new services'
docker run --rm -v "$here/web:/app" -w /app node:22-alpine \
  sh -c 'npm ci --ignore-scripts --no-fund --no-audit && npm run build && rm -rf node_modules'
chmod -R u=rwX,go=rX "$here/notifier" "$here/web"
(cd "$here/notifier" && docker compose -p halo-notify build)
(cd "$here/web" && docker compose -p sync-task-web build web &&
  docker compose -p sync-task-web run --rm --no-deps web -t)

say 'Backing up (Halo stops syncing for a moment)'
mkdir -p "$backup"
stage=stopped
docker stop -t 20 "$pocketbase" >/dev/null
cp -a "$data" "$backup/pb_data"
cp -a "$hooks" "$backup/pb_hooks"
cp -a "$services/sync-task-web" "$backup/sync-task-web"
chown "$owner" "$(dirname "$backup")" "$backup"
before=$(inspect "$backup/pb_data" before)
echo "Saved to $backup"

say 'Rehearsing on a copy'
cp -a "$backup/pb_data" "$backup/trial"
migrate "$backup/trial"
[ "$(inspect "$backup/trial" after)" = "$before" ] || fail 'The copy lost records.'
docker run -d --name "$trial" -p 127.0.0.1:18091:8090 --entrypoint "$program" \
  -v "$backup/trial:/halo-data" -v "$selected:/halo-migrations:ro" \
  -v "$here/pb_hooks:/halo-hooks:ro" "$image" serve --http 0.0.0.0:8090 \
  --dir /halo-data --migrationsDir /halo-migrations --hooksDir /halo-hooks >/dev/null
api=http://127.0.0.1:18091/api
wait_for "$api/health" || fail 'The updated copy did not start.'
[ "$(status "$api/collections/task_files/records")" = 200 ] || fail 'Attachments did not work on the copy.'
case $(status -X POST -H 'Content-Type: application/json' -d '{}' "$api/collections/users/records") in
  403) ;;
  *) fail 'New accounts were still allowed on the copy.' ;;
esac
docker rm -f "$trial" >/dev/null
echo 'The copy works and kept every task.'

say 'Updating the real database'
stage=database
migrate "$data"
[ "$(inspect "$data" after)" = "$before" ] || fail 'The record counts changed.'
install -m 644 "$here/pb_hooks/task_cleanup.pb.js" "$hooks/task_cleanup.pb.js"
chmod 700 "$data"
docker start "$pocketbase" >/dev/null
wait_for http://127.0.0.1:8090/api/health || fail 'PocketBase did not start.'
stage=after

say 'Starting notifications'
mkdir -p "$services/halo-notify"
cp -R "$here/notifier/." "$services/halo-notify/"
chmod -R u=rwX,go=rX "$services/halo-notify"
chown -R "$owner" "$services/halo-notify"
(cd "$services/halo-notify" && docker compose -p halo-notify up -d)
wait_for http://127.0.0.1:8082/health || fail 'The notification service did not start.'

say 'Updating the web app'
stage=web
rm -rf "$services/sync-task-web"
mkdir "$services/sync-task-web"
(cd "$here/web" && cp -R dist deploy compose.yaml .dockerignore "$services/sync-task-web/")
chmod -R u=rwX,go=rX "$services/sync-task-web"
chown -R "$owner" "$services/sync-task-web"
cd "$services/sync-task-web"
docker compose -p sync-task-web up -d --no-deps web
sleep 2
wait_for http://127.0.0.1:8081/src/study.js || fail 'The web app did not start.'
# A made-up sign-in must be refused by PocketBase, which proves the whole path works.
case $(status -X POST -H 'Authorization: Bearer invalid' -d '{}' http://127.0.0.1:8081/push/test) in
  401) ;;
  *) fail 'Notifications cannot reach PocketBase.' ;;
esac
stage=done

say 'Halo is updated'
echo "Tasks and accounts kept: $before"
echo "Backup: $backup"
