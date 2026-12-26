import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sync_task_app/app_theme.dart';
import 'package:sync_task_app/semester.dart';
import 'package:sync_task_app/study.dart';
import 'package:sync_task_app/study_panel.dart';

void main() {
  test('Counts down to the end of the semester, then to the next one', () {
    final fall = semesterCountdown(DateTime(2026, 10, 12, 23, 59));
    expect(fall.title, '71 days left');
    expect(fall.detail, 'Fall 2026, classes end in 59 days');
    expect(fall.progress, closeTo(41 / 112, .001));
    expect(
      semesterCountdown(DateTime(2026, 12, 11)).detail,
      'Fall 2026, finals',
    );
    expect(
      semesterCountdown(DateTime(2026, 12, 22)).title,
      'Last day of Fall 2026',
    );
    expect(
      semesterCountdown(DateTime(2026, 12, 26)).title,
      '24 days to Spring 2027',
    );
    expect(semesterCountdown(DateTime(2030)).title, 'Rutgers calendar');
    expect(graduationCountdown(null, DateTime(2026)), isNull);
    expect(
      graduationCountdown(DateTime(2027, 3, 15), DateTime(2027, 3, 13)),
      '2 days to graduation',
    );
  });

  test('Runs by the clock, survives a restart and moves to the break', () {
    var now = DateTime(2027, 2, 1, 9);
    Map<String, Object?>? saved;
    final scheduled = <DateTime?>[];
    final finished = <bool>[];
    StudyTimer open(Object? from) => StudyTimer(
      from,
      onSave: (value) => saved = value,
      onSchedule: (end, _) => scheduled.add(end),
      onFinished: finished.add,
      clock: () => now,
    );
    final timer = open(null)..setLengths(focus: 50, rest: 10);
    timer.setLengths(focus: 0, rest: 999);
    expect((timer.focus, timer.rest), (50, 10));
    timer.start();
    expect(scheduled.last, DateTime(2027, 2, 1, 9, 50));
    now = now.add(const Duration(minutes: 20));
    expect(timer.label, '30:00');
    timer.pause();
    expect(scheduled.last, isNull);
    now = now.add(const Duration(hours: 1));
    expect(timer.label, '30:00');
    timer.start();
    timer.dispose();

    now = now.add(const Duration(minutes: 10));
    final again = open(saved);
    expect((again.running, again.label), (true, '20:00'));
    now = now.add(const Duration(minutes: 21));
    again.tick();
    expect(finished, [false]);
    expect((again.running, again.resting, again.label), (false, true, '10:00'));
    again.start();
    again.dispose();

    now = now.add(const Duration(days: 1));
    final later = open(saved);
    expect(
      (later.running, later.resting, later.label),
      (false, false, '50:00'),
    );
    expect(finished, [false]);
    later.dispose();
  });

  testWidgets('Study times can be typed and the timer started', (tester) async {
    final timer = StudyTimer(null, onSave: (_) {});
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme,
        home: Scaffold(
          body: SizedBox(width: 208, child: StudyPanel(timer: timer)),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, '45');
    await tester.pump();
    expect(find.text('45:00'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '999');
    expect(timer.rest, StudyTimer.maxRest);
    await tester.tap(find.text('Start'));
    await tester.pump();
    expect(find.text('Pause'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
    timer.dispose();
  });
}
