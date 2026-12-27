/// Repeating reminders. A rule is a short text such as "1d", "2w:14" (every two
/// weeks on Monday and Thursday) or "1m:31". The reminder's own date starts it.
/// Keep in step with web/src/repeat.js and notifier/service.py, which share the
/// examples in test/repeat_cases.json.
library;

import 'reminder_format.dart';

const repeatDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _longDays = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', //
  'Friday', 'Saturday', 'Sunday',
];

typedef RepeatRule = ({int every, String unit, List<int> days, int day});

final _pattern = RegExp(
  r'^([1-9]\d{0,2})(?:(d)|(w):([1-7]{1,7})|(m):(\d{1,2}))$',
);

RepeatRule? parseRepeat(String text) {
  final match = _pattern.firstMatch(text);
  if (match == null || text.contains(RegExp(r'\s'))) return null;
  final every = int.parse(match[1]!);
  if (match[2] != null) return (every: every, unit: 'd', days: [], day: 0);
  if (match[3] != null) {
    final days = match[4]!.split('').map(int.parse).toSet().toList()..sort();
    return (every: every, unit: 'w', days: days, day: 0);
  }
  final day = int.parse(match[6]!);
  if (day < 1 || day > 31) return null;
  return (every: every, unit: 'm', days: [], day: day);
}

Iterable<DateTime> _candidates(
  RepeatRule rule,
  DateTime from,
  DateTime after,
) sync* {
  DateTime on(int year, int month, int day) =>
      DateTime(year, month, day, from.hour, from.minute);
  // Skip straight to the last step before [after].
  int steps(int span) => span < 0 ? 0 : span ~/ rule.every;
  switch (rule.unit) {
    case 'd':
      final first = steps(daysBetween(from, after));
      for (var i = first; i < first + 3; i++) {
        yield on(from.year, from.month, from.day + i * rule.every);
      }
    case 'w':
      final monday = from.day + 1 - from.weekday;
      final span = daysBetween(DateTime(from.year, from.month, monday), after);
      final first = steps(span < 0 ? 0 : span ~/ 7);
      for (var i = first; i < first + 3; i++) {
        for (final day in rule.days) {
          yield on(
            from.year,
            from.month,
            monday + i * rule.every * 7 + day - 1,
          );
        }
      }
    default:
      final first = steps(
        (after.year - from.year) * 12 + after.month - from.month,
      );
      for (var i = first; i < first + 3; i++) {
        final month = from.month + i * rule.every;
        final last = DateTime(from.year, month + 1, 0).day;
        yield on(from.year, month, rule.day < last ? rule.day : last);
      }
  }
}

/// The first local time after both [from] and [after], or null without a rule.
DateTime? nextRepeat(String text, DateTime from, [DateTime? after]) {
  final rule = parseRepeat(text);
  if (rule == null) return null;
  final start = from.toLocal();
  final limit = (after ?? from).toLocal();
  for (final date in _candidates(rule, start, limit)) {
    if (date.isAfter(start) && date.isAfter(limit)) return date;
  }
  return null;
}

/// Moves a date that is not on one of the chosen weekdays to the next one.
DateTime alignToRepeat(String text, DateTime date) {
  final rule = parseRepeat(text);
  if (rule == null || rule.unit != 'w' || rule.days.contains(date.weekday)) {
    return date;
  }
  return nextRepeat('1w:${rule.days.join()}', date) ?? date;
}

String formatRepeat(String text) {
  final rule = parseRepeat(text);
  if (rule == null) return '';
  if (text == '1w:12345') return 'Every weekday';
  final yearly = rule.unit == 'm' && rule.every % 12 == 0;
  final count = yearly ? rule.every ~/ 12 : rule.every;
  final name = yearly
      ? 'year'
      : const {'d': 'day', 'w': 'week', 'm': 'month'}[rule.unit];
  final base = count == 1 ? 'Every $name' : 'Every $count ${name}s';
  if (rule.unit == 'w') {
    return '$base on ${rule.days.map((day) => repeatDays[day - 1]).join(', ')}';
  }
  return rule.unit == 'm' && !yearly ? '$base on day ${rule.day}' : base;
}

/// The ready-made choices for a reminder on [date].
List<({String rule, String label})> repeatChoices(DateTime date) {
  final name = _longDays[date.weekday - 1];
  return [
    (rule: '', label: 'Does not repeat'),
    (rule: '1d', label: 'Every day'),
    (rule: '1w:12345', label: 'Every weekday'),
    (rule: '1w:${date.weekday}', label: 'Every week on $name'),
    (rule: '2w:${date.weekday}', label: 'Every 2 weeks on $name'),
    (rule: '1m:${date.day}', label: 'Every month on day ${date.day}'),
    (rule: '12m:${date.day}', label: 'Every year'),
  ];
}

/// Keeps "every month" or "every week" true to a newly chosen date.
String rebaseRepeat(String text, DateTime date) {
  final rule = parseRepeat(text);
  if (rule == null) return '';
  if (rule.unit == 'm') return '${rule.every}m:${date.day}';
  if (rule.unit == 'w' && rule.days.length == 1) {
    return '${rule.every}w:${date.weekday}';
  }
  return text;
}
