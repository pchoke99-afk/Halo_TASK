import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sync_task_app/main.dart';

void main() {
  test('waits for a copy of Halo that is closing', () async {
    var tries = 0;
    await openTaskStorage(
      wait: Duration.zero,
      open: () async {
        if (++tries < 3) throw const FileSystemException('lock failed');
      },
    );
    expect(tries, 3);
  });

  test('gives up when another copy stays open', () async {
    await expectLater(
      openTaskStorage(
        wait: Duration.zero,
        open: () async => throw const FileSystemException('lock failed'),
      ),
      throwsA(isA<FileSystemException>()),
    );
  });

  testWidgets('says what went wrong instead of a blank window', (tester) async {
    await tester.pumpWidget(const StartupProblem('Another copy is open.'));
    expect(find.text('Another copy is open.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}
