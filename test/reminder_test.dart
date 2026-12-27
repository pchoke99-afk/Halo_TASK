import 'package:flutter_test/flutter_test.dart';
import 'package:sync_task_app/main.dart';
import 'package:sync_task_app/reminder_format.dart';
import 'package:sync_task_app/reminders.dart';
import 'package:sync_task_app/task_screen.dart';

AppTask task(String id, {DateTime? remind, DateTime? completed}) =>
    AppTask.fromMap({
      'id': id,
      'title': id,
      // The format PocketBase returns.
      'remind_at': remind?.toUtc().toString() ?? '',
      'is_completed': completed != null,
      'completed_at': completed?.toUtc().toString() ?? '',
    });

void main() {
  final saturday = DateTime(2026, 12, 26, 10, 15, 40);

  test('Presets land on the expected local times', () {
    final presets = {
      for (final preset in reminderPresets(saturday)) preset.label: preset.date,
    };
    expect(presets, {
      'In 1 hour': DateTime(2026, 12, 26, 11, 15),
      'This evening': DateTime(2026, 12, 26, 18),
      'Tomorrow morning': DateTime(2026, 12, 27, 9),
      'Next Monday': DateTime(2026, 12, 28, 9),
    });
    final monday = reminderPresets(DateTime(2026, 12, 28, 17, 45));
    expect(
      monday.map((preset) => preset.label),
      isNot(contains('This evening')),
    );
    expect(monday.last.date, DateTime(2027, 1, 4, 9));
  });

  test('Reminder labels', () {
    String label(DateTime date) => formatReminder(date, saturday);
    expect(label(DateTime(2026, 12, 26)), 'Today 12:00 AM');
    expect(label(DateTime(2026, 12, 27, 12, 5)), 'Tomorrow 12:05 PM');
    expect(label(DateTime(2026, 12, 25, 9)), 'Yesterday 9:00 AM');
    expect(label(DateTime(2026, 12, 30, 15)), 'Wed, Dec 30, 3:00 PM');
    expect(label(DateTime(2027, 1, 4, 9)), 'Mon, Jan 4, 2027, 9:00 AM');
  });

  test('Only open, future reminders are scheduled, soonest first', () {
    final tasks = [
      task('later', remind: DateTime(2026, 12, 30)),
      task('late', remind: DateTime(2026, 12, 26, 9)),
      task('soon', remind: DateTime(2026, 12, 26, 11)),
      task('plain'),
      task('done', remind: DateTime(2026, 12, 30), completed: saturday),
    ];
    expect(
      ReminderScheduler.remindersToSchedule(
        tasks,
        saturday,
      ).map((item) => item.task.id),
      ['soon', 'later'],
    );
    final id = ReminderScheduler.notificationId('abcdefghijklmno');
    expect(id, ReminderScheduler.notificationId('abcdefghijklmno'));
    expect(id, isNot(ReminderScheduler.notificationId('abcdefghijklmnp')));
    expect(id, inInclusiveRange(0, 0x7fffffff));
  });

  test('Tasks are grouped by when they need attention', () {
    final tasks = [
      task('later', remind: DateTime(2026, 12, 30)),
      task('late', remind: DateTime(2026, 12, 26, 9)),
      task('today', remind: DateTime(2026, 12, 26, 20)),
      task('plain'),
      task('finished', completed: saturday),
      task('old', completed: DateTime(2026, 1)),
    ];
    Map<String, List<String>> groups(TaskView view) => {
      for (final group in groupTasks(tasks, view, saturday))
        group.name: [for (final task in group.tasks) task.id],
    };
    expect(groups(TaskView.tasks), {
      'Overdue': ['late'],
      'Today': ['today'],
      'Anytime': ['plain'],
      'Upcoming': ['later'],
      'Completed today': ['finished'],
    });
    expect(groups(TaskView.completed), {
      '': ['finished', 'old'],
    });
  });
}
