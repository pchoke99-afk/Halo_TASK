"""Sends task reminders to browsers and iPhones as Web Push notifications.

Holds no administrator credentials. Each subscribed device lends its own PocketBase
user token, so this service can only ever read that user's tasks.
"""
import base64
import calendar
import datetime as dt
import json
import logging
import os
import re
import sqlite3
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from zoneinfo import ZoneInfo

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from py_vapid import Vapid
from pywebpush import WebPushException, webpush

log = logging.getLogger('notifier')

# Only real browser push services. Anything else could aim this server at a private address.
PUSH_HOSTS = re.compile(
    r'(web\.push\.apple\.com|[a-z0-9-]+\.push\.apple\.com|fcm\.googleapis\.com'
    r'|[a-z0-9.-]+\.notify\.windows\.com|updates\.push\.services\.mozilla\.com)')
MAX_DEVICES = 20
REFRESH_AFTER = 12 * 3600
MAX_TIMER = 3 * 3600
# A timer that rang long ago is no longer news.
TIMER_LATE_LIMIT = 300
# After an outage, late reminders are still useful for a day, then only noise.
LATE_LIMIT = dt.timedelta(hours=24)


class Error(Exception):
    def __init__(self, status, message):
        self.status, self.message = status, message
        super().__init__(message)


class PocketBase:
    def __init__(self, base=None):
        self.base = (base or os.environ['POCKETBASE_URL']).rstrip('/')

    def call(self, method, path, token):
        request = urllib.request.Request(
            self.base + path, method=method, data=b'{}' if method == 'POST' else None,
            headers={'Authorization': token, 'Content-Type': 'application/json'})
        try:
            with urllib.request.urlopen(request, timeout=10) as response:
                return json.loads(response.read(2_000_000))
        except urllib.error.HTTPError as exc:
            exc.close()
            if exc.code in (400, 401, 403, 404) and path.endswith('/auth-refresh'):
                raise Error(401, 'Please sign in again.')
            raise Error(502, f'Task server refused the request ({exc.code}).')
        except (OSError, ValueError):
            raise Error(503, 'Task server unavailable.')

    def refresh(self, token):
        data = self.call('POST', '/api/collections/users/auth-refresh', token)
        user = data.get('record', {}).get('id', '')
        if not re.fullmatch(r'[a-z0-9]{15}', user) or data['record'].get('collectionName') != 'users':
            raise Error(401, 'Please sign in again.')
        return user, data['token']

    def due(self, user, token, now):
        stamp = lambda value: value.strftime('%Y-%m-%d %H:%M:%S.000Z')
        query = urllib.parse.urlencode({
            # A repeating reminder left undone keeps coming back, however old it is.
            'filter': f'user = "{user}" && is_completed = false && remind_at != "" '
                      f'&& remind_at <= "{stamp(now)}" '
                      f'&& (remind_at > "{stamp(now - LATE_LIMIT)}" || repeat != "")',
            'fields': 'id,user,title,remind_at,repeat', 'perPage': 100, 'sort': 'remind_at'})
        items = self.call('GET', '/api/collections/tasks/records?' + query, token)['items']
        return [task for task in items if task.get('user') == user]


def zone_of(name):
    """A device's own time zone, so 9 AM stays 9 AM when the clocks change."""
    if isinstance(name, str) and re.fullmatch(r'[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+){0,2}', name) and len(name) < 64:
        try:
            return ZoneInfo(name)
        except (OSError, ValueError, KeyError):
            pass
    return dt.timezone.utc


def candidates(every, unit, detail, start, after):
    on = lambda day: dt.datetime.combine(day, start.time(), start.tzinfo)
    day, steps = start.date(), lambda span: max(0, span // every)
    if unit == 'd':
        first = steps((after.date() - day).days)
        yield from (on(day + dt.timedelta(i * every)) for i in range(first, first + 3))
    elif unit == 'w':
        monday = day - dt.timedelta(day.weekday())
        first = steps((after.date() - monday).days // 7)
        for i in range(first, first + 3):
            for weekday in sorted(set(detail)):
                yield on(monday + dt.timedelta(i * every * 7 + int(weekday) - 1))
    else:
        first = steps((after.year - day.year) * 12 + after.month - day.month)
        for i in range(first, first + 3):
            year, month = divmod(day.year * 12 + day.month - 1 + i * every, 12)
            last = calendar.monthrange(year, month + 1)[1]
            yield on(dt.date(year, month + 1, min(int(detail), last)))


def next_repeat(rule, start, after, zone):
    """The first time after both dates. Same rules as web/src/repeat.js, sharing test/repeat_cases.json."""
    match = re.fullmatch(r'([1-9][0-9]{0,2})(?:(d)|(w):([1-7]{1,7})|(m):([0-9]{1,2}))', rule or '')
    if not match or match[5] and not 1 <= int(match[6]) <= 31:
        return None
    utc = dt.timezone.utc
    for date in candidates(int(match[1]), match[2] or match[3] or match[5], match[4] or match[6],
                           start.astimezone(zone), after.astimezone(zone)):
        date = date.astimezone(utc)
        if date > start and date > after:
            return date
    return None


def occurrence(task, now, zone):
    """Names the latest time this task's reminder was due, or None when that is old news."""
    if not task.get('repeat'):
        return task['remind_at']
    start = dt.datetime.fromisoformat(task['remind_at'].replace('Z', '+00:00'))
    latest = start if start > now - LATE_LIMIT else next_repeat(task['repeat'], start, now - LATE_LIMIT, zone)
    if latest is None or latest > now:
        return None
    while (later := next_repeat(task['repeat'], start, latest, zone)) and later <= now:
        latest = later
    return task['remind_at'] if latest == start else latest.isoformat()


class Store:
    def __init__(self, path):
        Path(path).parent.mkdir(parents=True, exist_ok=True)
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.lock = threading.RLock()
        self.db.executescript('''
            CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT);
            CREATE TABLE IF NOT EXISTS devices(
                endpoint TEXT PRIMARY KEY, user TEXT, p256dh TEXT, auth TEXT,
                token TEXT, refreshed REAL, created REAL);
            CREATE TABLE IF NOT EXISTS sent(
                endpoint TEXT, task TEXT, remind_at TEXT, at REAL,
                PRIMARY KEY(endpoint, task, remind_at));
            CREATE TABLE IF NOT EXISTS timers(endpoint TEXT PRIMARY KEY, at REAL, body TEXT);
        ''')
        if 'zone' not in [row[1] for row in self.db.execute('PRAGMA table_info(devices)')]:
            self.db.execute("ALTER TABLE devices ADD COLUMN zone TEXT NOT NULL DEFAULT ''")

    def run(self, sql, values=()):
        with self.lock, self.db:
            return self.db.execute(sql, values).fetchall()

    def vapid(self):
        """One signing key for the life of the volume. Losing it unsubscribes every device."""
        with self.lock:
            row = self.run("SELECT value FROM settings WHERE key='vapid'")
            if not row:
                key = Vapid()
                key.generate_keys()
                self.run("INSERT INTO settings VALUES('vapid',?)", (key.private_pem().decode(),))
                return key
            return Vapid.from_pem(row[0][0].encode())

    def subscribe(self, user, token, endpoint, p256dh, auth, zone=''):
        with self.lock:
            known = self.run('SELECT COUNT(*) FROM devices WHERE user=? AND endpoint<>?', (user, endpoint))
            if known[0][0] >= MAX_DEVICES:
                raise Error(409, 'Too many devices. Turn off notifications on one you no longer use.')
            now = time.time()
            self.run('''INSERT INTO devices VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(endpoint) DO UPDATE SET
                user=excluded.user,p256dh=excluded.p256dh,auth=excluded.auth,
                token=excluded.token,refreshed=excluded.refreshed,zone=excluded.zone''',
                     (endpoint, user, p256dh, auth, token, now, now, zone))

    def forget(self, endpoint):
        self.run('DELETE FROM devices WHERE endpoint=?', (endpoint,))
        self.run('DELETE FROM sent WHERE endpoint=?', (endpoint,))
        self.run('DELETE FROM timers WHERE endpoint=?', (endpoint,))

    def set_timer(self, endpoint, seconds, resting):
        """Each device has one focus timer. Zero seconds cancels it."""
        if isinstance(seconds, bool) or not isinstance(seconds, (int, float)) or not 0 <= seconds <= MAX_TIMER:
            raise Error(400, 'Invalid timer.')
        if seconds == 0:
            self.run('DELETE FROM timers WHERE endpoint=?', (endpoint,))
            return
        body = 'Break over' if resting is True else 'Focus done. Time for a break.'
        self.run('INSERT OR REPLACE INTO timers VALUES(?,?,?)', (endpoint, time.time() + seconds, body))


def public_key(vapid):
    raw = vapid.public_key.public_bytes(
        serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    return base64.urlsafe_b64encode(raw).rstrip(b'=').decode()


def parse_subscription(value):
    try:
        endpoint, keys = value['endpoint'], value['keys']
        url = urllib.parse.urlsplit(endpoint)
        if url.scheme != 'https' or url.port or url.username or len(endpoint) > 1000:
            raise ValueError()
        if not PUSH_HOSTS.fullmatch(url.hostname or ''):
            raise ValueError()
        point = base64.urlsafe_b64decode(keys['p256dh'] + '==')
        ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), point)
        if len(base64.urlsafe_b64decode(keys['auth'] + '==')) != 16:
            raise ValueError()
        return endpoint, keys['p256dh'], keys['auth']
    except (KeyError, TypeError, ValueError, AttributeError):
        raise Error(400, 'This browser sent an unsupported notification subscription.')


class Notifier:
    def __init__(self, store, pocketbase, send=webpush):
        self.store, self.pb, self.send = store, pocketbase, send
        self.vapid = store.vapid()
        self.contact = os.environ.get('VAPID_CONTACT', 'mailto:halo@example.com')

    def push(self, device, payload, ttl=86400):
        """True when delivered. A device the push service has dropped is forgotten."""
        endpoint, p256dh, auth = device
        try:
            self.send(subscription_info={'endpoint': endpoint, 'keys': {'p256dh': p256dh, 'auth': auth}},
                      data=json.dumps(payload), vapid_private_key=self.vapid,
                      vapid_claims={'sub': self.contact}, ttl=ttl,
                      headers={'Urgency': 'high'}, timeout=10)
            return True
        except WebPushException as exc:
            status = getattr(exc.response, 'status_code', None)
            if status in (404, 410):
                self.store.forget(endpoint)
            log.warning('Push rejected with status %s', status)
        except Exception as exc:  # requests raises several unrelated network errors
            log.warning('Push failed: %s', type(exc).__name__)
        return False

    def tick(self, now=None):
        now = now or dt.datetime.now(dt.timezone.utc)
        tasks = {}
        for endpoint, user, p256dh, auth, token, refreshed, zone in self.store.run(
                'SELECT endpoint,user,p256dh,auth,token,refreshed,zone FROM devices'):
            try:
                if time.time() - refreshed > REFRESH_AFTER:
                    owner, token = self.pb.refresh(token)
                    if owner != user:
                        raise Error(401, 'Account mismatch.')
                    self.store.run('UPDATE devices SET token=?,refreshed=? WHERE endpoint=?',
                                   (token, time.time(), endpoint))
                if user not in tasks:
                    tasks[user] = self.pb.due(user, token, now)
            except Error as exc:
                if exc.status == 401:
                    # Password changed or account removed. The app subscribes again at next sign-in.
                    self.store.forget(endpoint)
                log.warning('Skipped a device: %s', exc.message)
                continue
            for task in tasks[user]:
                due = occurrence(task, now, zone_of(zone))
                if due is None:
                    continue
                key = (endpoint, task['id'], due)
                if self.store.run('SELECT 1 FROM sent WHERE endpoint=? AND task=? AND remind_at=?', key):
                    continue
                if self.push((endpoint, p256dh, auth),
                             {'title': task['title'][:200], 'body': 'Reminder', 'task': task['id']}):
                    self.store.run('INSERT OR IGNORE INTO sent VALUES(?,?,?,?)', (*key, time.time()))
        self.store.run('DELETE FROM sent WHERE at<?', (time.time() - 7 * 86400,))

    def ring(self, now=None):
        """Announces finished focus timers."""
        now = now or time.time()
        for at, body, *device in self.store.run(
                'SELECT t.at,t.body,d.endpoint,d.p256dh,d.auth FROM timers t JOIN devices d USING(endpoint) '
                'WHERE t.at<=?', (now,)):
            if now - at < TIMER_LATE_LIMIT and not self.push(
                    device, {'title': 'Halo', 'body': body, 'tag': 'study'}, TIMER_LATE_LIMIT) and now - at < 20:
                continue  # Try again for a few seconds.
            self.store.run('DELETE FROM timers WHERE endpoint=? AND at=?', (device[0], at))

    def timer_loop(self):
        while True:
            try:
                self.ring()
            except Exception:
                log.exception('Timer check failed')
            time.sleep(1)

    def loop(self):
        while True:
            try:
                self.tick()
            except Exception:
                log.exception('Reminder check failed')
            time.sleep(20)


class Handler(BaseHTTPRequestHandler):
    notifier = None

    def setup(self):
        super().setup()
        self.connection.settimeout(15)

    def log_message(self, *_):
        pass

    def reply(self, status, body):
        raw = json.dumps(body).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        if self.path == '/health':
            return self.reply(200, {'ok': True})
        if self.path == '/key':
            return self.reply(200, {'key': public_key(self.notifier.vapid)})
        self.reply(404, {'error': 'Not found.'})

    def do_POST(self):
        try:
            length = int(self.headers.get('Content-Length', '0'))
            if not 0 < length <= 8192:
                raise Error(413, 'Invalid request size.')
            try:
                body = json.loads(self.rfile.read(length))
            except ValueError:
                raise Error(400, 'Invalid request.')
            if not isinstance(body, dict):
                raise Error(400, 'Invalid request.')
            store = self.notifier.store
            if self.path == '/unsubscribe':
                # The endpoint is an unguessable capability, so signed-out devices can still opt out.
                store.forget(str(body.get('endpoint', '')))
                return self.reply(200, {'ok': True})
            if self.path not in ('/subscribe', '/test', '/timer'):
                raise Error(404, 'Not found.')
            token = self.headers.get('Authorization', '').removeprefix('Bearer ')
            if not token:
                raise Error(401, 'Please sign in again.')
            user, fresh = self.notifier.pb.refresh(token)
            if self.path == '/subscribe':
                zone = body.get('zone')
                store.subscribe(user, fresh, *parse_subscription(body),
                                zone if zone_of(zone) is not dt.timezone.utc else '')
                return self.reply(200, {'ok': True})
            device = store.run('SELECT endpoint,p256dh,auth FROM devices WHERE endpoint=? AND user=?',
                               (str(body.get('endpoint', '')), user))
            if not device:
                raise Error(404, 'Turn notifications on first.')
            if self.path == '/timer':
                store.set_timer(device[0][0], body.get('seconds'), body.get('resting'))
                return self.reply(200, {'ok': True})
            if not self.notifier.push(device[0], {'title': 'Halo', 'body': 'Notifications are working.'}):
                raise Error(502, 'The push service did not accept the notification.')
            self.reply(200, {'ok': True})
        except Error as exc:
            self.reply(exc.status, {'error': exc.message})
        except Exception:
            log.exception('Request failed')
            self.reply(500, {'error': 'Request failed.'})


if __name__ == '__main__':
    logging.basicConfig(level=logging.INFO, format='%(asctime)s %(message)s')
    os.umask(0o077)
    Handler.notifier = Notifier(Store(os.environ.get('DATA_FILE', '/data/notifier.sqlite3')), PocketBase())
    threading.Thread(target=Handler.notifier.loop, daemon=True).start()
    threading.Thread(target=Handler.notifier.timer_loop, daemon=True).start()
    ThreadingHTTPServer((os.environ.get('HOST', '0.0.0.0'), int(os.environ.get('PORT', '8080'))), Handler).serve_forever()
