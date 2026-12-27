import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sync_task_app/main.dart';
import 'package:sync_task_app/reminders.dart';
import 'package:sync_task_app/repeat.dart';

void main() {
  final cases =
      jsonDecode(File('test/repeat_cases.json').readAsStringSync()) as Map;

  test('Repeat rules match the phone app and the server', () {
    for (final [rule, from, after, expected] in cases['next'] as List) {
      expect(
        nextRepeat(rule, DateTime.parse(from), DateTime.parse(after)),
        DateTime.parse(expected),
        reason: '$rule after $after',
      );
    }
    for (final rule in cases['invalid'] as List) {
      expect(parseRepeat(rule), isNull, reason: '"$rule"');
    }
    for (final [rule, label] in cases['label'] as List) {
      expect(formatRepeat(rule), label);
    }
  });

  test('A new date keeps the rule sensible', () {
    final friday = DateTime(2027, 1, 1, 9);
    expect(rebaseRepeat('2w:1', friday), '2w:5');
    expect(rebaseRepeat('2w:14', friday), '2w:14');
    expect(rebaseRepeat('1m:31', friday), '1m:1');
    expect(alignToRepeat('2w:1', friday), DateTime(2027, 1, 4, 9));
    expect(alignToRepeat('1m:1', friday), friday);
  });

  test('Repeating reminders are scheduled ahead, even when overdue', () {
    final now = DateTime(2026, 12, 29, 12);
    final task = AppTask.fromMap({
      'id': 'a',
      'title': 'Bins',
      'remind_at': DateTime(2026, 12, 28, 9).toUtc().toString(),
      'repeat': '2w:1',
    });
    final times = ReminderScheduler.remindersToSchedule([
      task,
    ], now).map((item) => item.at).toList();
    expect(times, hasLength(8));
    expect(times.take(2), [DateTime(2027, 1, 11, 9), DateTime(2027, 1, 25, 9)]);
  });
}
