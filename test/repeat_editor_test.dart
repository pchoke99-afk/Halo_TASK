import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sync_task_app/app_theme.dart';
import 'package:sync_task_app/main.dart';
import 'package:sync_task_app/task_input.dart';

void main() {
  testWidgets('A repeat can be chosen, customized and saved', (tester) async {
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TaskEdit? saved;
    Future<void> open({required bool canRepeat, AppTask? task}) async {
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
                    canRepeat: canRepeat,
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

    // Monday 4 January 2027.
    final task = AppTask.fromMap({
      'id': 'a',
      'title': 'Recycling',
      'remind_at': DateTime(2027, 1, 4, 18, 30).toUtc().toIso8601String(),
    });
    await open(canRepeat: false, task: task);
    expect(find.text('Repeat'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await open(canRepeat: true, task: task);
    await tester.tap(find.text('Does not repeat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every 2 weeks on Monday').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every 2 weeks on Monday'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom…').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '2'), '3');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Thu'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved!.repeat, '3w:14');
    expect(saved!.remindAt, task.remindAt);
  });
}
