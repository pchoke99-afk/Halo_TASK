"""Uses fakes, or a throwaway localhost PocketBase when POCKETBASE_TEST_BINARY is set."""
import base64
import datetime as dt
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path
from types import SimpleNamespace

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from pywebpush import WebPushException

sys.path.insert(0, str(Path(__file__).parents[1]))
from service import (Error, Notifier, PocketBase, Store, next_repeat, parse_subscription,
                     public_key, zone_of)

USER = 'a' * 15
NOW = dt.datetime(2026, 12, 26, 18, tzinfo=dt.timezone.utc)


def b64(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b'=').decode()


def subscription(endpoint='https://web.push.apple.com/device'):
    point = ec.generate_private_key(ec.SECP256R1()).public_key().public_bytes(
        serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    return {'endpoint': endpoint, 'keys': {'p256dh': b64(point), 'auth': b64(b'x' * 16)}}


class FakePocketBase:
    def __init__(self):
        self.tasks = [{'id': 'b' * 15, 'user': USER, 'title': 'Call', 'remind_at': '2026-12-26 17:59:00.000Z'}]
        self.refreshes, self.error = 0, None

    def refresh(self, token):
        self.refreshes += 1
        if self.error:
            raise self.error
        return USER, 'fresh'

    def due(self, user, token, now):
        return self.tasks


class NotifierTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.path = self.temp.name + '/n.sqlite3'
        self.store, self.pb, self.sent, self.failure = Store(self.path), FakePocketBase(), [], None
        self.notifier = Notifier(self.store, self.pb, self.send)
        self.store.subscribe(USER, 'token', *parse_subscription(subscription()))

    def tearDown(self):
        self.store.db.close()
        self.temp.cleanup()

    def send(self, **kwargs):
        if self.failure:
            raise self.failure
        self.sent.append(json.loads(kwargs['data']))

    def test_each_reminder_is_sent_once_and_again_if_rescheduled(self):
        self.notifier.tick(NOW)
        self.notifier.tick(NOW)
        self.assertEqual([p['title'] for p in self.sent], ['Call'])
        self.pb.tasks[0]['remind_at'] = '2026-12-26 18:30:00.000Z'
        self.notifier.tick(NOW)
        self.assertEqual(len(self.sent), 2)

    def test_repeat_rules_match_the_apps(self):
        cases = json.loads((Path(__file__).parents[2] / 'test/repeat_cases.json').read_text())
        for name in ('America/New_York', 'Asia/Tokyo'):
            zone = zone_of(name)
            at = lambda text: dt.datetime.fromisoformat(text).replace(tzinfo=zone)
            for rule, start, after, expected in cases['next']:
                self.assertEqual(next_repeat(rule, at(start), at(after), zone), at(expected), (rule, after))
            for rule in cases['invalid']:
                self.assertIsNone(next_repeat(rule, NOW, NOW, zone), rule)
        for name in (None, '', '../etc/passwd', 'No/Where', '/etc/localtime', 'America', 5):
            self.assertIs(zone_of(name), dt.timezone.utc, name)

    def test_an_undone_repeating_reminder_returns_each_time(self):
        day = dt.timedelta(days=1)
        self.store.run("UPDATE devices SET zone='America/New_York'")
        # Every two weeks, 9 AM in New York, starting before the clocks change.
        self.pb.tasks[0].update(remind_at='2027-03-01 14:00:00.000Z', repeat='2w:1')
        start = dt.datetime(2027, 3, 1, 14, tzinfo=dt.timezone.utc)
        self.notifier.tick(start)
        self.notifier.tick(start + day / 2)
        self.notifier.tick(start + 7 * day)
        self.assertEqual(len(self.sent), 1)
        self.notifier.tick(start + 14 * day - dt.timedelta(hours=1, minutes=1))
        self.assertEqual(len(self.sent), 1)
        self.notifier.tick(start + 14 * day - dt.timedelta(hours=1))
        self.notifier.tick(start + 14 * day)
        self.assertEqual(len(self.sent), 2)
        self.pb.tasks[0]['repeat'] = 'nonsense'
        self.notifier.tick(start + 28 * day)
        self.assertEqual(len(self.sent), 2)

    def test_devices_saved_before_time_zones_are_kept(self):
        old = Store(self.temp.name + '/old.sqlite3')
        old.run('ALTER TABLE devices DROP COLUMN zone')
        old.run("INSERT INTO devices VALUES('e','u','p','a','t',1,1)")
        old.db.close()
        new = Store(self.temp.name + '/old.sqlite3')
        self.assertEqual(new.run('SELECT endpoint,zone FROM devices'), [('e', '')])
        new.db.close()

    def test_failed_push_is_retried_but_removed_device_is_forgotten(self):
        self.failure = OSError('offline')
        self.notifier.tick(NOW)
        self.failure = None
        self.notifier.tick(NOW)
        self.assertEqual(len(self.sent), 1)
        self.pb.tasks[0]['remind_at'] = 'later'
        self.failure = WebPushException('gone', response=SimpleNamespace(status_code=410))
        self.notifier.tick(NOW)
        self.assertEqual(self.store.run('SELECT * FROM devices'), [])

    def test_expired_sign_in_is_dropped_but_outage_is_not(self):
        self.store.run('UPDATE devices SET refreshed=0')
        self.pb.error = Error(503, 'down')
        self.notifier.tick(NOW)
        self.assertEqual(len(self.store.run('SELECT * FROM devices')), 1)
        self.pb.error = Error(401, 'revoked')
        self.notifier.tick(NOW)
        self.assertEqual(self.store.run('SELECT * FROM devices'), [])

    def test_focus_timer_rings_once_and_can_be_cancelled(self):
        device, now = 'https://web.push.apple.com/device', time.time()
        self.store.set_timer(device, 60, False)
        self.notifier.ring(now + 50)
        self.assertEqual(self.sent, [])
        self.notifier.ring(now + 62)
        self.notifier.ring(now + 63)
        self.assertEqual(self.sent, [{'title': 'Halo', 'body': 'Focus done. Time for a break.', 'tag': 'study'}])
        self.store.set_timer(device, 60, True)
        self.store.set_timer(device, 0, True)
        self.notifier.ring(now + 62)
        self.assertEqual(len(self.sent), 1)
        # Retried briefly, then dropped. A long outage stays silent.
        self.store.set_timer(device, 60, True)
        self.failure = OSError('offline')
        self.notifier.ring(now + 62)
        self.failure = None
        self.notifier.ring(now + 64)
        self.assertEqual(self.sent[-1]['body'], 'Break over')
        self.store.set_timer(device, 60, True)
        self.notifier.ring(now + 4000)
        self.assertEqual(len(self.sent), 2)
        self.assertEqual(self.store.run('SELECT * FROM timers'), [])
        for bad in (None, '5', -1, True, float('nan'), 10 ** 6):
            with self.assertRaises(Error, msg=bad):
                self.store.set_timer(device, bad, False)

    def test_only_real_push_services_are_accepted(self):
        for url in ('http://web.push.apple.com/x', 'https://127.0.0.1/x', 'https://evil.example/x',
                    'https://web.push.apple.com.evil.example/x', 'https://a@web.push.apple.com/x',
                    'https://web.push.apple.com:8090/x', 'https://web.push.apple.com:bad/x'):
            with self.assertRaises(Error, msg=url):
                parse_subscription(subscription(url))
        with self.assertRaises(Error):
            parse_subscription({'endpoint': 'https://web.push.apple.com/x', 'keys': {'p256dh': 'AA', 'auth': 'AA'}})

    def test_signing_key_survives_restart(self):
        again = Store(self.path)
        self.assertEqual(public_key(again.vapid()), public_key(self.notifier.vapid))
        again.db.close()


@unittest.skipUnless(os.environ.get('POCKETBASE_TEST_BINARY'), 'Set POCKETBASE_TEST_BINARY; production is never used.')
class Integration(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        root, repo = Path(cls.temp.name), Path(__file__).parents[2]
        (root / 'migrations').mkdir()
        for name in ('backend/tests/fixtures/1790000000_baseline.js', 'pb_migrations/1791676800_task_scheduling.js',
                     'pb_migrations/1798300000_reminders_and_files.js',
                     'pb_migrations/1798500000_repeating_reminders.js'):
            shutil.copy2(repo / name, root / 'migrations')
        with socket.socket() as sock:
            sock.bind(('127.0.0.1', 0))
            cls.base = f'http://127.0.0.1:{sock.getsockname()[1]}'
        cls.process = subprocess.Popen(
            [os.environ['POCKETBASE_TEST_BINARY'], 'serve', '--http', cls.base[7:], '--dir', str(root / 'data'),
             '--migrationsDir', str(root / 'migrations'), '--automigrate=false'],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        cls.addClassCleanup(cls.temp.cleanup)
        cls.addClassCleanup(cls.process.wait)
        cls.addClassCleanup(cls.process.terminate)
        for _ in range(100):
            try:
                urllib.request.urlopen(cls.base + '/api/health').close()
                break
            except OSError:
                time.sleep(.1)
        cls.tokens = {}
        for who in ('alice', 'bob'):
            status, data = cls.request('POST', '/api/collections/users/auth-with-password', json.dumps(
                {'identity': who + '@example.invalid', 'password': 'integration-only-password-123'}).encode())
            assert status == 200, data
            cls.tokens[who] = data['token']

    @classmethod
    def request(cls, method, path, body=None, token='', kind='application/json'):
        req = urllib.request.Request(cls.base + path, data=body, method=method,
                                     headers={'Content-Type': kind, 'Authorization': token})
        try:
            with urllib.request.urlopen(req) as response:
                raw = response.read()
                try:
                    return response.status, json.loads(raw or b'null')
                except ValueError:
                    return response.status, raw
        except urllib.error.HTTPError as exc:
            with exc:
                return exc.code, exc.read()

    def upload(self, who, record, task='b' * 15, owner='a' * 15):
        parts = ''.join(f'--X\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n' for k, v in
                        {'id': record, 'task': task, 'user': owner, 'name': 'shot.png'}.items())
        parts += '--X\r\nContent-Disposition: form-data; name="file"; filename="shot.png"\r\n\r\nPIXELS\r\n--X--\r\n'
        return self.request('POST', '/api/collections/task_files/records', parts.encode(), self.tokens[who],
                            'multipart/form-data; boundary=X')

    def test_only_due_open_tasks_are_returned_to_their_owner(self):
        path = '/api/collections/tasks/records'
        for offset, done in ((-1, False), (5, False), (-1, True), (-2000, False)):
            when = dt.datetime.now(dt.timezone.utc) + dt.timedelta(minutes=offset)
            status, data = self.request('POST', path, json.dumps({
                'title': f'{offset} {done}', 'user': USER, 'is_completed': done,
                'priority': 'normal', 'remind_at': when.isoformat()}).encode(), self.tokens['alice'])
            self.assertEqual(status, 200, data)
        self.assertEqual(self.request('POST', path, json.dumps({
            'title': 'weekly', 'user': USER, 'is_completed': False, 'priority': 'normal', 'repeat': '1w:1',
            'remind_at': (dt.datetime.now(dt.timezone.utc) - dt.timedelta(days=30)).isoformat()}).encode(),
            self.tokens['alice'])[0], 200)
        pb, now = PocketBase(self.base), dt.datetime.now(dt.timezone.utc)
        user, token = pb.refresh(self.tokens['alice'])
        self.assertEqual([t['title'] for t in pb.due(user, token, now)], ['weekly', '-1 False'])
        bob, token = pb.refresh(self.tokens['bob'])
        self.assertEqual(pb.due(bob, token, now), [])
        with self.assertRaises(Error) as caught:
            pb.refresh('invalid')
        self.assertEqual(caught.exception.status, 401)

    def test_files_are_private_and_deleted_with_their_task(self):
        status, record = self.upload('alice', 'f' * 15)
        self.assertEqual(status, 200, record)
        self.assertNotEqual(self.upload('bob', 'g' * 15)[0], 200)
        self.assertNotEqual(self.upload('bob', 'h' * 15, owner='c' * 15)[0], 200)
        url = f"/api/files/task_files/{record['id']}/{record['file']}"
        self.assertNotEqual(self.request('GET', url)[0], 200)
        tokens = {who: self.request('POST', '/api/files/token', b'{}', self.tokens[who])[1]['token']
                  for who in self.tokens}
        self.assertEqual(self.request('GET', url + '?token=' + tokens['alice']), (200, b'PIXELS'))
        self.assertNotEqual(self.request('GET', url + '?token=' + tokens['bob'])[0], 200)
        self.assertEqual(self.request('DELETE', '/api/collections/tasks/records/' + 'b' * 15,
                                      token=self.tokens['alice'])[0], 204)
        self.assertEqual(self.request('GET', '/api/collections/task_files/records', token=self.tokens['alice'])[1]['totalItems'], 0)


if __name__ == '__main__':
    unittest.main()
