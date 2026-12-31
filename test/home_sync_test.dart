import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo_list/services/home_sync/home_sync.dart';
import 'package:todo_list/services/home_sync/home_sync_client.dart';
import 'package:todo_list/ui/widgets/home_sync_dialog.dart';

void main() {
  final sent = <(Uri, String, String)>[];
  HomeSyncError? failure;

  Future<HomeSync> setup() async {
    SharedPreferences.setMockInitialValues({});
    sent.clear();
    failure = null;
    return HomeSync(
      await SharedPreferences.getInstance(),
      'nudge',
      () async => '{"app":"nudge"}',
      post: (url, code, body) async {
        if (failure != null) throw failure!;
        sent.add((url, code, body));
      },
    );
  }

  test('only sends plain http inside a home network', () {
    expect(
      homeSyncUrl('100.101.2.3', 'nudge').toString(),
      'http://100.101.2.3:8765/nudge',
    );
    expect(homeSyncUrl('192.168.1.5:9000', 'nudge')!.port, 9000);
    expect(homeSyncUrl('mymac.tail1234.ts.net', 'nudge'), isNotNull);
    expect(homeSyncUrl('8.8.8.8', 'nudge'), isNull);
    expect(homeSyncUrl('example.com', 'nudge'), isNull);
    expect(homeSyncUrl('https://example.com', 'nudge'), isNotNull);
    expect(homeSyncUrl('', 'nudge'), isNull);
  });

  test('sends nothing until it is turned on', () async {
    final sync = await setup();

    await sync.send();
    expect(sent, isEmpty);
    expect(sync.status, 'Off');
    expect(await sync.turnOn('example.com', 'abc'), isFalse);

    expect(await sync.turnOn('100.101.2.3', 'abc'), isTrue);
    await sync.send();
    expect(sent.single.$1.path, '/nudge');
    expect(sent.single.$2, 'abc');
    expect(sync.lastSent, isNotNull);
  });

  test('keeps the reason when a send fails', () async {
    final sync = await setup();
    await sync.turnOn('100.101.2.3', 'abc');
    failure = const HomeSyncError('the code is wrong.');

    await sync.send();

    expect(sync.status, 'Not sent: the code is wrong.');
    expect(sync.lastSent, isNull);
  });

  test('posts the code and body to the receiver', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final received = server.first.then((request) async {
      final body = await request.cast<List<int>>().fold<List<int>>(
        [],
        (all, part) => all..addAll(part),
      );
      final code = request.headers.value('x-sync-code');
      request.response.statusCode = 200;
      await request.response.close();
      return (code, String.fromCharCodes(body));
    });

    await postToHome(
      homeSyncUrl('127.0.0.1:${server.port}', 'nudge')!,
      'abc',
      '{"ok":1}',
    );

    expect(await received, ('abc', '{"ok":1}'));
  });

  testWidgets('the dialog turns sync on and sends', (tester) async {
    final sync = await setup();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => HomeSyncDialog(sync: sync),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '100.101.2.3');
    await tester.enterText(find.byType(TextField).last, 'abc');
    await tester.tap(find.text('Save and send'));
    await tester.pumpAndSettle();

    expect(sync.isOn, isTrue);
    expect(sent, hasLength(1));
    expect(find.byType(HomeSyncDialog), findsNothing);
  });
}
