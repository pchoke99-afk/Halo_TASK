import datetime as dt
import tempfile
import unittest
from unittest.mock import patch

import quick
from service import Assistant, Error, Store
from test_service import FakePB, FakeProvider, T, U

# Friday January 1, 2027, 2:30 PM in New York.
NOW = quick.local_now('2027-01-01T19:30:00.000Z', 'America/New_York')
TASKS = [
    {'id': '1' * 15, 'title': 'Study PEE2', 'priority': 'normal'},
    {'id': '2' * 15, 'title': 'Email professor Lee', 'priority': 'high'},
    {'id': '3' * 15, 'title': 'Circuits homework 3', 'priority': 'normal', 'remind_at': '2027-01-01 22:00:00.000Z'},
    {'id': '4' * 15, 'title': 'Circuits homework 4', 'priority': 'low', 'remind_at': '2027-01-02 15:00:00.000Z'},
    {'id': '5' * 15, 'title': 'Old laundry', 'priority': 'normal', 'is_completed': True},
    {'id': '6' * 15, 'title': 'Take out trash', 'priority': 'normal', 'repeat': 'FREQ=WEEKLY'},
]


def ask(message, answering=False, tasks=TASKS):
    return quick.handle(message, NOW, lambda: [dict(t) for t in tasks], answering)


def added(message, **kwargs):
    """Titles and local reminder times of the tasks a message would add."""
    result = ask(message, **kwargs)
    if result is None:
        return None
    return [(a['fields']['title'], dt.datetime.fromisoformat(a['fields']['remind_at']).strftime('%a %d %H:%M')
             if 'remind_at' in a['fields'] else None) for name, a in result[1] if name == 'create_task']


class QuickTests(unittest.TestCase):
    def test_adding(self):
        for message, titles in {
            'remind me to buy milk and call mom': ['Buy milk', 'Call mom'],
            'Remind me to buy milk, call mom and pay rent.': ['Buy milk', 'Call mom', 'Pay rent'],
            'remind me to buy milk and eggs': ['Buy milk and eggs'],
            'need to email Bob and Alice': ['Email Bob and Alice'],
            'I need to read the notes and study guide': ['Read the notes and study guide'],
            'don\u2019t let me forget to bring my charger': ['Bring my charger'],
            'Add a task to fix the sink': ['Fix the sink'],
            'add eggs to my list': ['Eggs'],
            'task: Lab report': ['Lab report'],
            'Hey Halo, can you remind me to stretch?': ['Stretch'],
            'remind me about the PEE2 exam': ['The PEE2 exam'],
            'add a task to study for friday': ['Study for friday'],
        }.items():
            with self.subTest(message):
                self.assertEqual(added(message), [(t, None) for t in titles])

    def test_reminder_times(self):
        for message, expected in {
            'remind me to call mom tomorrow at 5': ('Call mom', 'Sat 02 17:00'),
            'remind me to call mom at 5pm tomorrow': ('Call mom', 'Sat 02 17:00'),
            'remind me tomorrow morning to call mom': ('Call mom', 'Sat 02 09:00'),
            'remind me at 9:15 to call mom': ('Call mom', 'Sat 02 09:15'),
            'remind me to call mom at 4': ('Call mom', 'Fri 01 16:00'),
            'remind me to call mom at noon': ('Call mom', 'Sat 02 12:00'),
            'remind me to call mom at 12am': ('Call mom', 'Sat 02 00:00'),
            'remind me to call mom tonight': ('Call mom', 'Fri 01 20:00'),
            'remind me to call mom tonight at 9': ('Call mom', 'Fri 01 21:00'),
            'remind me to call mom in 20 minutes': ('Call mom', 'Fri 01 14:50'),
            'remind me in half an hour to call mom': ('Call mom', 'Fri 01 15:00'),
            'remind me to call mom in 2 days': ('Call mom', 'Sun 03 14:30'),
            'remind me to call mom on friday': ('Call mom', 'Fri 08 09:00'),
            'remind me to call mom monday 8 a.m.': ('Call mom', 'Mon 04 08:00'),
            'remind me to call mom tomorrow morning at 6': ('Call mom', 'Sat 02 06:00'),
            # Not understood as a time, so it stays in the title and nothing is guessed.
            'remind me to call mom today at 1pm': ('Call mom today at 1pm', None),
            'remind me to call mom next friday': ('Call mom next friday', None),
            'remind me to pay rent by friday': ('Pay rent by friday', None),
            'remind me to pay rent on the 5th': ('Pay rent on the 5th', None),
            'remind me to take out trash every monday': ('Take out trash every monday', None),
            'remind me to call mom at 25:00': ('Call mom at 25:00', None),
        }.items():
            with self.subTest(message):
                self.assertEqual(added(message), [expected])
        self.assertIn('remind you tomorrow at 5:00 PM', ask('remind me to call mom tomorrow at 5')[0])
        self.assertIn('set a time on the task', ask('remind me to call mom')[0])

    def test_time_zones(self):
        for zone in ('EST', 'Eastern Standard Time'):
            now = quick.local_now('2027-03-13T12:00:00-05:00', zone)
            _, calls = quick.handle('remind me to call mom tomorrow at 5pm', now, list)
            # Clocks change that night: 5 PM is then 21:00 UTC, not 22:00.
            self.assertEqual(dt.datetime.fromisoformat(calls[0][1]['fields']['remind_at']).astimezone(dt.timezone.utc).hour, 21)
        self.assertEqual(quick.local_now('2027-01-01T12:00:00+05:30', 'Unknown/Place').hour, 12)
        self.assertIsNotNone(quick.local_now('bad', '../etc/passwd').tzinfo)

    def test_changing_tasks(self):
        for message, name, task in [
            ('I finished studying PEE2', 'complete_task', '1'), ('mark Study PEE2 as done', 'complete_task', '1'),
            ('pee2 is done', 'complete_task', '1'), ('done with circuits homework 4', 'complete_task', '4'),
            ('get rid of the pee2 one', 'delete_task', '1'), ('delete old laundry', 'delete_task', '5'),
            ('make study pee2 high priority', 'update_task', '1'), ('change pee2 priority to low', 'update_task', '1'),
        ]:
            with self.subTest(message):
                calls = ask(message)[1]
                self.assertEqual([(n, a['task_id'][0]) for n, a in calls], [(name, task)])

    def test_unclear_targets_change_nothing(self):
        for message in ('I finished circuits homework', 'delete circuits homework', 'finished my workout', 'I finished old laundry'):
            with self.subTest(message):
                answer, calls = ask(message)
                self.assertEqual(calls, [])
                self.assertTrue(answer)
        answer, calls = ask('I finished taking out the trash')
        self.assertEqual(calls, [])
        self.assertIn('repeats', answer)

    def test_questions(self):
        today = ask("what's due today?")[0]
        self.assertIn('Circuits homework 3 (today at 5:00 PM)', today)
        self.assertNotIn('homework 4', today)
        self.assertIn('Circuits homework 4', ask('What do I have tomorrow?')[0])
        self.assertIn('Start with "Circuits homework 3"', ask('What should I work on first?')[0])
        self.assertIn('5 open tasks', ask('show my tasks')[0])
        self.assertNotIn('laundry', ask('show my tasks')[0])
        self.assertEqual(ask('show my tasks', tasks=[])[0], 'You have no open tasks.')
        self.assertEqual(ask('Thanks, that helps!'), ("You're welcome.", []))

    def test_everything_else_uses_the_model(self):
        for message in ('help me plan my week', "what is Ohm's law?", 'I need to know what to study', 'delete all my tasks',
                        'delete it', 'remind me about that', 'I finished it', 'remove the description from PEE2',
                        'remind me to call mom. Also what is due?', 'line one\nline two', 'I have to have a better schedule',
                        'Propose a new task titled X with description Y', 'did you save that?', 'yes', 'finished PEE2 and the email',
                        'how do I finish my homework', 'add a task because I keep forgetting things', 'x' * 301):
            with self.subTest(message):
                self.assertIsNone(ask(message))
        self.assertIsNone(ask('I have to take it on Friday', answering=True))

    def test_slow_input_stays_fast(self):
        start = dt.datetime.now()
        for text in ('remind me to ' + 'a ' * 140, 'remind me ' + 'in 1 ' * 55, 'what is ' + 'on due ' * 40, 'add ' + 'to my ' * 45):
            ask(text)
        self.assertLess((dt.datetime.now() - start).total_seconds(), 1)


class NoModel:
    def reply(self, messages):
        raise AssertionError('The model must not be used.')


class QuickChatTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.store = Store(self.tmp.name + '/db')
        self.addCleanup(self.store.db.close)
        self.pb = FakePB()

    def chat(self, message, provider=None, **body):
        return Assistant(self.store, provider or NoModel()).chat(
            self.pb, {'message': message, 'local_time': '2027-01-01T19:30:00Z', 'time_zone': 'America/New_York', **body})

    def test_nothing_is_saved_until_confirmed(self):
        with patch.dict('os.environ', {'TASK_SCHEDULING_ENABLED': 'false'}):
            result = self.chat('remind me to call mom tomorrow at 5')
        self.assertEqual(self.pb.executed, [])
        self.assertEqual(result['proposal']['operations'][0]['arguments']['fields']['remind_at'], '2027-01-02T22:00:00+00:00')
        history = self.store.history(U, result['conversation_id'])
        self.assertEqual([m['role'] for m in history['messages']], ['user', 'assistant'])
        self.assertEqual(self.store.decide(self.pb, result['proposal']['id'], True)['status'], 'applied')
        self.assertEqual(len(self.pb.executed), 1)

    def test_notes_are_left_alone(self):
        self.pb.tasks[T]['is_note'] = True
        self.assertIsNone(self.chat('delete circuits homework')['proposal'])
        self.assertEqual(self.chat('show my tasks')['answer'], 'You have no open tasks.')

    def test_other_requests_and_replies_reach_the_model(self):
        model = FakeProvider([{'content': 'When is your exam?'}, {'content': 'Good luck.'}])
        first = self.chat('help me study', model)
        reply = self.chat('I have to take it on Friday', model, conversation_id=first['conversation_id'])
        self.assertEqual(reply['answer'], 'Good luck.')

    def test_does_not_use_up_model_requests_or_open_other_conversations(self):
        for _ in range(25):
            self.chat('thanks')
        other = self.store.conversation('c' * 15)
        with self.assertRaises(Error) as caught:
            self.chat('thanks', conversation_id=other)
        self.assertEqual(caught.exception.status, 404)


class CalendarTest(unittest.TestCase):
    def utc(self, day, hour, minute=0):
        return dt.datetime(2027, 1, day, hour, minute, tzinfo=dt.timezone.utc)

    def ask(self, message, busy=None):
        busy = [(self.utc(5, 21, 15), self.utc(5, 22)), (self.utc(6, 5), self.utc(7, 5)), (self.utc(8, 3), self.utc(8, 7))] if busy is None else busy
        return quick.handle(message, NOW, lambda: [], busy=busy)

    def test_busy_times_use_the_local_clock(self):
        answer, calls = self.ask('when do I work')
        self.assertEqual(calls, [])
        self.assertIn('Tuesday, January 5: 4:15 PM to 5:00 PM', answer)
        self.assertIn('Wednesday, January 6: all day', answer)
        self.assertIn('Thursday, January 7: 10:00 PM to 2:00 AM on Friday, January 8', answer)
        self.assertIn("can't tell which of these are work", answer)
        self.assertNotIn('UTC', answer)

    def test_days_asked_about(self):
        self.assertIn('nothing for tomorrow', self.ask('am I free tomorrow?')[0])
        self.assertIn('January 5', self.ask('when am i busy next week')[0])
        self.assertIn('nothing for this week', self.ask("what's on my calendar this week")[0])

    def test_other_questions_are_left_alone(self):
        for message in ('when do i work out', 'do i work on circuits'):
            self.assertIsNone(self.ask(message), message)

    def test_without_a_calendar(self):
        self.assertIn("isn't connected", quick.handle('when am i busy', NOW, lambda: [])[0])
        self.assertIsNone(quick.handle('when do i work', NOW, lambda: []))

    def test_the_model_gets_local_times(self):
        seen = []
        class Recorder:
            def reply(self, messages):
                seen.extend(messages)
                return {'content': 'Done.'}
        with tempfile.TemporaryDirectory() as folder:
            Assistant(Store(folder + '/a.db'), Recorder()).chat(FakePB(), {
                'message': 'Help me plan my study time', 'local_time': '2027-01-01T14:30:00-05:00', 'time_zone': 'Eastern Standard Time',
                'calendar_availability': {'time_min': '2027-01-01T19:30:00Z', 'time_max': '2027-01-15T19:30:00Z',
                                          'busy': [{'start': '2027-01-05T21:15:00Z', 'end': '2027-01-05T22:00:00Z'}]}})
        self.assertIn('Tuesday, January 5: 4:15 PM to 5:00 PM', seen[-2]['content'])


if __name__ == '__main__':
    unittest.main()
