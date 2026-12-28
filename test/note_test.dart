import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sync_task_app/app_theme.dart';
import 'package:sync_task_app/main.dart';
import 'package:sync_task_app/task_input.dart';
import 'package:sync_task_app/task_screen.dart';

void main() {
  test('Notes appear only in their own section', () {
    AppTask item(String id, {bool note = false, bool done = false}) =>
        AppTask.fromMap({
          'id': id,
          'is_note': note,
          'is_completed': done,
          'created_at': '2026-01-0$id',
        });
    final all = [
      item('1', note: true),
      item('2', note: true, done: true),
      item('3'),
    ];
    List<String> ids(TaskView view) => [
      for (final group in groupTasks(all, view, DateTime(2026)))
        for (final task in group.tasks) task.id,
    ];
    expect(ids(TaskView.notes), ['2', '1']);
    expect(ids(TaskView.tasks), ['3']);
    expect(ids(TaskView.completed), isEmpty);
    expect(AppTask.fromMap(all.first.toMap()).isNote, isTrue);
  });

  testWidgets('The switch turns a task into a note and back', (tester) async {
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TaskEdit? saved;
    Future<void> open(
      AppTask? task, {
      bool canNote = true,
      bool startAsNote = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => saved = await showDialog<TaskEdit>(
                  context: context,
                  builder: (_) => TaskEditor(
                    task: task,
                    ready: true,
                    canRepeat: true,
                    canNote: canNote,
                    startAsNote: startAsNote,
                    readFile: (_) async => Uint8List(0),
                    onOpenFile: (_) {},
                    readClipboard: () async => [],
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    final map = {
      'id': 'a',
      'title': 'Recycling',
      'remind_at': DateTime(2027, 1, 4, 18, 30).toUtc().toIso8601String(),
      'repeat': '1w:1',
    };
    await open(AppTask.fromMap(map), canNote: false);
    expect(find.text('Note'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await open(AppTask.fromMap(map));
    await tester.tap(find.text('Note'));
    await tester.pumpAndSettle();
    expect(find.text('Edit note'), findsOneWidget);
    expect(find.text('Priority'), findsNothing);
    expect(find.textContaining('Notes have no reminder'), findsOneWidget);
    // Switching back before saving keeps the reminder.
    await tester.tap(find.text('Task').first);
    await tester.pumpAndSettle();
    expect(find.text('Repeat'), findsOneWidget);
    await tester.tap(find.text('Note'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved!.isNote, isTrue);
    expect(saved!.remindAt, isEmpty);
    expect(saved!.repeat, isEmpty);

    await open(null, startAsNote: true);
    expect(find.text('New note'), findsOneWidget);
    expect(find.text('Add note'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await open(AppTask.fromMap({'id': 'b', 'title': 'Idea', 'is_note': true}));
    await tester.tap(find.text('Task'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved!.isNote, isFalse);
  });
}
