/// Rutgers–New Brunswick fall and spring semesters. Keep in step with
/// web/src/semester.js. Source, checked October 12, 2026:
/// https://scheduling.rutgers.edu/academic-calendar/
typedef Semester = ({
  String name,
  DateTime start,
  DateTime classesEnd,
  DateTime end,
});

final semesters = <Semester>[
  _term('Fall 2026', '2026-09-01', '2026-12-10', '2026-12-22'),
  _term('Spring 2027', '2027-01-19', '2027-05-03', '2027-05-12'),
  _term('Fall 2027', '2027-09-01', '2027-12-13', '2027-12-23'),
  _term('Spring 2028', '2028-01-18', '2028-05-01', '2028-05-10'),
  _term('Fall 2028', '2028-09-05', '2028-12-13', '2028-12-22'),
  _term('Spring 2029', '2029-01-16', '2029-04-30', '2029-05-09'),
];

Semester _term(String name, String start, String classesEnd, String end) => (
  name: name,
  start: _utcDay(start),
  classesEnd: _utcDay(classesEnd),
  end: _utcDay(end),
);

// Days are kept as UTC midnights, so daylight saving never shortens one.
DateTime _utcDay(String date) => DateTime.parse('${date}T00:00:00Z');
DateTime _today(DateTime now) => DateTime.utc(now.year, now.month, now.day);
String _days(int count) => '$count ${count == 1 ? 'day' : 'days'}';

typedef Countdown = ({String title, String detail, double progress});

/// The current semester, or the wait for the next one.
Countdown semesterCountdown(DateTime now) {
  final today = _today(now);
  final term = semesters.where((term) => !today.isAfter(term.end)).firstOrNull;
  if (term == null) {
    return (
      title: 'Rutgers calendar',
      detail: 'Halo needs the next semester dates',
      progress: 0,
    );
  }
  if (today.isBefore(term.start)) {
    return (
      title: '${_days(term.start.difference(today).inDays)} to ${term.name}',
      detail: term.name.startsWith('Spring') ? 'Winter break' : 'Summer break',
      progress: 0,
    );
  }
  final left = term.end.difference(today).inDays;
  final classes = term.classesEnd.difference(today).inDays;
  return (
    title: left == 0 ? 'Last day of ${term.name}' : '${_days(left)} left',
    detail: classes > 0
        ? '${term.name}, classes end in ${_days(classes)}'
        : classes == 0
        ? '${term.name}, last day of classes'
        : '${term.name}, finals',
    progress:
        today.difference(term.start).inDays /
        term.end.difference(term.start).inDays,
  );
}

String? graduationCountdown(DateTime? date, DateTime now) {
  if (date == null) return null;
  final left = _today(date).difference(_today(now)).inDays;
  return left > 0
      ? '${_days(left)} to graduation'
      : left == 0
      ? 'Graduation is today'
      : 'Graduated';
}
