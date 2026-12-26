const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _longMonths = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];
const _longWeekdays = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', //
  'Friday', 'Saturday', 'Sunday',
];

/// Calendar days between two local dates, unaffected by daylight saving.
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

List<({String label, DateTime date})> reminderPresets(DateTime now) {
  final soon = now.add(const Duration(hours: 1));
  final evening = DateTime(now.year, now.month, now.day, 18);
  final untilMonday = 8 - now.weekday;
  return [
    (
      label: 'In 1 hour',
      date: DateTime(soon.year, soon.month, soon.day, soon.hour, soon.minute),
    ),
    if (evening.difference(now) > const Duration(minutes: 30))
      (label: 'This evening', date: evening),
    (
      label: 'Tomorrow morning',
      date: DateTime(now.year, now.month, now.day + 1, 9),
    ),
    (
      label: 'Next Monday',
      date: DateTime(now.year, now.month, now.day + untilMonday, 9),
    ),
  ];
}

String formatReminder(DateTime date, DateTime now) {
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  final minute = date.minute.toString().padLeft(2, '0');
  final time = '$hour:$minute ${date.hour < 12 ? 'AM' : 'PM'}';
  final year = date.year == now.year ? '' : ', ${date.year}';
  return switch (daysBetween(now, date)) {
    -1 => 'Yesterday $time',
    0 => 'Today $time',
    1 => 'Tomorrow $time',
    _ =>
      '${_weekdays[date.weekday - 1]}, ${_months[date.month - 1]} ${date.day}$year, $time',
  };
}

String formatDay(DateTime date) =>
    '${_longWeekdays[date.weekday - 1]}, ${_longMonths[date.month - 1]} ${date.day}';
