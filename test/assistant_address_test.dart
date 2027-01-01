import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:sync_task_app/assistant.dart';

PocketBase signedIn() {
  final payload = base64Url.encode(utf8.encode('{"exp":4102444800}'));
  return PocketBase('https://tasks.test')
    ..authStore.save(
      'x.$payload.x',
      RecordModel({'id': 'u', 'collectionName': 'users'}),
    );
}

void main() {
  test('only private HTTPS addresses are accepted', () {
    expect(
      assistantAddress(' home.tail.ts.net/ '),
      'https://home.tail.ts.net/ai',
    );
    expect(
      assistantAddress('https://home.tail.ts.net'),
      'https://home.tail.ts.net/ai',
    );
    for (final bad in [
      '',
      'http://home.tail.ts.net',
      'https://example.com',
      'https://home.ts.net.evil.com',
      'https://evil.com/home.ts.net',
      'https://evil.com#.ts.net',
      'https://me@home.ts.net',
      'https://home.ts.net:8443',
    ]) {
      expect(assistantAddress(bad), isNull, reason: bad);
    }
  });

  testWidgets(
    'an unreachable assistant offers a server address and remembers it',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final seen = <http.Request>[];
      final transport = MockClient((request) async {
        seen.add(request);
        if (request.url.host != 'home.tail.ts.net') {
          throw http.ClientException('refused');
        }
        return http.Response(
          request.url.path == '/ai/health'
              ? '{"status":"ok"}'
              : '{"conversations":[]}',
          200,
        );
      });
      AssistantClient client() => AssistantClient(
        signedIn(),
        endpoint: 'http://127.0.0.1:18080',
        transport: transport,
      );
      await tester.pumpWidget(
        MaterialApp(home: AssistantScreen(client: client())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connect to your server'));
      await tester.pumpAndSettle();

      Future<void> enter(String text) async {
        await tester.enterText(
          find.widgetWithText(TextField, 'Halo address'),
          text,
        );
        await tester.tap(find.text('Connect'));
        await tester.pumpAndSettle();
      }

      await enter('https://wrong.tail.ts.net');
      expect(find.textContaining('did not answer'), findsOneWidget);
      await enter('home.tail.ts.net');
      expect(find.text('Halo address'), findsNothing);
      expect(find.textContaining('unavailable'), findsNothing);
      expect(
        seen.last.url.toString(),
        'https://home.tail.ts.net/ai/conversations',
      );
      // The address is tested before any sign-in token is sent to it.
      expect(
        seen
            .where((r) => r.url.path == '/ai/health')
            .every((r) => !r.headers.containsKey('Authorization')),
        isTrue,
      );

      final later = client();
      await later.loadAddress();
      expect(later.endpoint, 'https://home.tail.ts.net/ai');
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );
}
