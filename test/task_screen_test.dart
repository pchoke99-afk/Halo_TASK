import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:sync_task_app/app_theme.dart';
import 'package:sync_task_app/main.dart';
import 'package:sync_task_app/task_files.dart';
import 'package:sync_task_app/task_input.dart';
import 'package:sync_task_app/task_screen.dart';

final pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  const user = 'aaaaaaaaaaaaaaa';
  const task = 'bbbbbbbbbbbbbbb';
  final rows = <String, Map<String, dynamic>>{};
  var status = 200;
  var uploads = 0;

  setUpAll(() async {
    Hive.init((await Directory.systemTemp.createTemp('halo-files')).path);
    for (final box in [
      tasksCacheBoxName,
      pendingChangesBoxName,
      taskFilesBoxName,
    ]) {
      await Hive.openBox(box);
    }
    pb = PocketBase(
      'http://localhost',
      httpClientFactory: () => MockClient.streaming((request, body) async {
        http.StreamedResponse reply(int code, [Object? json]) =>
            http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode(json ?? {}))),
              code,
            );
        if (status != 200) return reply(status);
        final id = request.url.pathSegments.last;
        if (request.method == 'DELETE') {
          return rows.remove(id) == null ? reply(404) : reply(200);
        }
        if (request.method == 'POST') {
          uploads++;
          final form = latin1.decode(await body.toBytes());
          expect(form, contains('name="file"; filename='));
          // The SDK sends the JSON fields together under one key.
          final fields = jsonDecode(
            RegExp(r'\{"id".*?\}').firstMatch(form)!.group(0)!,
          ) as Map<String, dynamic>;
          if (fields['name'] == 'bad.png') return reply(400);
          return reply(
            200,
            rows[fields['id'] as String] = {...fields, 'file': 'stored.png'},
          );
        }
        return reply(200, {
          'items': rows.values.toList(),
          'page': 1,
          'perPage': 500,
          'totalItems': rows.length,
          'totalPages': 1,
        });
      }),
    );
    final expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    pb.authStore.save(
      'e30.${base64Url.encode(utf8.encode('{"exp":$expiry}'))}.sig',
      RecordModel({'id': user, 'collectionName': 'users'}),
    );
  });
  setUp(() async {
    rows.clear();
    status = 200;
    uploads = 0;
    await Hive.box(taskFilesBoxName).clear();
  });

  TaskFile shot(String id, [String name = 'shot.png']) =>
      TaskFile(id: id.padRight(15, '0'), task: task, name: name, bytes: pixel);

  test('Offline files survive a restart and upload once', () async {
    status = 503;
    await TaskFileRepository().add(shot('f'));
    await expectLater(TaskFileRepository().sync(), throwsA(anything));
    final files = TaskFileRepository();
    expect(files.byTask()[task]!.single.bytes, isNotNull);
    status = 200;
    expect(await files.sync(), isEmpty);
    await files.sync();
    expect(uploads, 1);
    expect(files.waiting, 0);
    expect(files.byTask()[task]!.single.file, 'stored.png');
  });

  test('Offline removal is hidden now and applied later', () async {
    final files = TaskFileRepository();
    await files.add(shot('f'));
    await files.sync();
    status = 503;
    await files.remove(shot('f').id);
    expect(files.byTask(), isEmpty);
    await expectLater(files.sync(), throwsA(anything));
    status = 200;
    await files.sync();
    expect(rows, isEmpty);
    expect(files.waiting, 0);
  });

  test('A refused file is kept and does not block the next', () async {
    final files = TaskFileRepository();
    await files.add(shot('a', 'bad.png'));
    await files.add(shot('b'));
    expect(await files.sync(), ['bad.png']);
    expect(rows.length, 1);
    expect(files.waiting, 1);
  });

  test('Attachments stay off until the server is updated', () async {
    final files = TaskFileRepository();
    status = 404;
    await files.sync();
    expect(files.ready, isFalse);
    status = 200;
    await files.sync();
    expect(files.ready, isTrue);
  });

  testWidgets(
    'Ask Halo is bottom left and New task bottom right at every width',
    (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      status = 503;
      for (final size in [const Size(1100, 700), const Size(420, 760)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          MaterialApp(
            theme: appTheme,
            home: TaskScreen(key: ValueKey(size)),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        final button = tester.getRect(find.byKey(const ValueKey('new-task')));
        expect(size.width - button.right, lessThan(24));
        expect(button.center.dx, greaterThan(size.width / 2));
        expect(size.height - button.bottom, lessThan(24));
        final halo = tester.getRect(find.byKey(const ValueKey('ask-halo')));
        expect(halo.left, lessThan(20));
        expect(halo.center.dx, lessThan(size.width / 2));
        expect(size.height - halo.bottom, lessThan(24));
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  Future<void> pumpEditor(
    WidgetTester tester,
    Future<List<NewFile>> Function() readClipboard,
    void Function(TaskEdit?) onResult,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => onResult(
              await showDialog<TaskEdit>(
                context: context,
                builder: (_) => TaskEditor(
                  ready: true,
                  readFile: (file) async => file.bytes!,
                  onOpenFile: (_) {},
                  readClipboard: readClipboard,
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> paste(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('Pasting a screenshot attaches it and names the task', (
    tester,
  ) async {
    TaskEdit? edit;
    await pumpEditor(
      tester,
      () async => [(name: 'Screenshot 1.png', bytes: pixel)],
      (value) => edit = value,
    );
    await paste(tester);
    expect(find.byType(FileThumbnail), findsOneWidget);
    await tester.ensureVisible(find.text('Add task'));
    await tester.tap(find.text('Add task'));
    await tester.pumpAndSettle();
    expect(edit!.title, 'Screenshot 1');
    expect(edit!.added.single.name, 'Screenshot 1.png');
  });

  testWidgets('Pasting text still works, and a name is required', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        'Clipboard.getData' => {'text': 'Buy milk'},
        'Clipboard.hasStrings' => {'value': true},
        _ => null,
      },
    );
    TaskEdit? edit;
    await pumpEditor(tester, () async => [], (value) => edit = value);
    await tester.ensureVisible(find.text('Add task'));
    await tester.tap(find.text('Add task'));
    await tester.pumpAndSettle();
    expect(find.text('Give the task a name.'), findsOneWidget);
    await tester.tap(find.byType(TextField).first);
    await paste(tester);
    await tester.ensureVisible(find.text('Add task'));
    await tester.tap(find.text('Add task'));
    await tester.pumpAndSettle();
    expect(edit!.title, 'Buy milk');
  });

  testWidgets('The button and the right-click menu paste images too', (
    tester,
  ) async {
    var copied = <NewFile>[];
    await pumpEditor(tester, () async => copied, (_) {});
    await tester.tap(find.text('Paste image'));
    await tester.pumpAndSettle();
    expect(find.text('Copy an image or screenshot first.'), findsOneWidget);

    copied = [(name: 'Screenshot 1.png', bytes: pixel)];
    await tester.tap(find.text('Paste image'));
    await tester.pumpAndSettle();
    expect(find.byType(FileThumbnail), findsOneWidget);
    expect(find.text('Copy an image or screenshot first.'), findsNothing);

    await tester.tap(
      find.byType(TextField).last,
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(find.byType(FileThumbnail), findsNWidgets(2));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('A reminder is one choice, and Repeat follows it', (
    tester,
  ) async {
    TaskEdit? edit;
    await pumpEditor(tester, () async => [], (value) => edit = value);
    await tester.enterText(find.byType(TextField).first, 'Call home');
    await tester.tap(find.text('No reminder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tomorrow morning').last);
    await tester.pumpAndSettle();
    expect(find.text('Tomorrow 9:00 AM'), findsOneWidget);
    await tester.tap(find.text('Tomorrow 9:00 AM'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pick a date and time…').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(find.text('Tomorrow 9:00 AM'), findsOneWidget);
    await tester.tap(find.text('Add task'));
    await tester.pumpAndSettle();
    expect(DateTime.parse(edit!.remindAt).toLocal().hour, 9);
  });

  testWidgets('Oversized files are refused with a reason', (tester) async {
    await pumpEditor(
      tester,
      () async => [(name: 'big.bin', bytes: Uint8List(maxFileBytes + 1))],
      (_) {},
    );
    await paste(tester);
    expect(find.text('big.bin is larger than 10 MB.'), findsOneWidget);
    expect(find.byType(FileThumbnail), findsNothing);
  });
}
