// Kept apart from the widget tests: their binding answers every HTTP request
// itself, and this one needs a real socket.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo_list/services/home_sync/home_sync_client.dart';

void main() {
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
}
