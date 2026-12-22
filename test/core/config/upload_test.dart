import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zynk/core/config/powersync.dart';

String _session() {
  String part(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
  final jwt = '${part({'alg': 'HS256'})}.${part({'sub': 'me', 'exp': exp})}.x';
  return jsonEncode({
    'access_token': jwt,
    'refresh_token': 'r',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': {
      'id': 'me',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'aud': 'authenticated',
      'created_at': '2026-01-01T00:00:00Z',
    },
  });
}

void main() {
  late Directory dir;
  late PowerSyncDatabase local;

  /// What the server says to each row, by its name. Null means it is saved.
  late Map<String, (int, String)?> answers;
  late List<String> saved;
  late SupabaseClient client;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('zynk_upload');
    local = PowerSyncDatabase(schema: schema, path: '${dir.path}/t.db');
    await local.initialize();
    answers = {};
    saved = [];
    client = SupabaseClient(
      'http://localhost',
      'anon',
      httpClient: MockClient((request) async {
        final name = (jsonDecode(request.body) as Map)['name'] as String;
        final answer = answers[name];
        if (answer != null) {
          return http.Response(
            jsonEncode({'code': answer.$2, 'message': 'no'}),
            answer.$1,
            request: request,
          );
        }
        saved.add(name);
        return http.Response('', 201, request: request);
      }),
    );
    await client.auth.recoverSession(_session());
  });

  tearDown(() async {
    await client.dispose();
    await local.close();
    await dir.delete(recursive: true);
  });

  Future<void> category(String name) => local.execute(
    'INSERT INTO categories (id, name) VALUES (uuid(), ?)',
    [name],
  );
  Future<int> waiting() async => (await local.getUploadQueueStats()).count;

  test('a refused change is dropped and the later ones still send', () async {
    for (final code in ['42501', '23505', '22001']) {
      answers[code] = (403, code);
      await category(code);
    }
    await category('later');
    final told = <int>[];
    final sub = refusedChanges.listen(told.add);

    final connector = SupabaseConnector(client);
    for (var i = 0; i < 4; i++) {
      await connector.uploadData(local);
    }
    expect(await waiting(), 0);
    await pumpEventQueue();
    await sub.cancel();

    expect(saved, ['later']);
    expect(told, [1, 1, 1]);
  });

  test('the rest of the same save still goes', () async {
    answers['bad'] = (400, '23514');
    await local.writeTransaction((tx) async {
      for (final name in ['a', 'bad', 'b']) {
        await tx.execute(
          'INSERT INTO categories (id, name) VALUES (uuid(), ?)',
          [name],
        );
      }
    });
    await SupabaseConnector(client).uploadData(local);
    expect(saved, ['a', 'b']);
    expect(await waiting(), 0);
  });

  test('a server or sign-in problem keeps the change for later', () async {
    for (final answer in [(503, '57P03'), (401, 'PGRST303')]) {
      answers['x'] = answer;
      if (await waiting() == 0) await category('x');
      await expectLater(
        SupabaseConnector(client).uploadData(local),
        throwsA(anything),
      );
      expect(await waiting(), 1);
    }
    answers.clear();
    await SupabaseConnector(client).uploadData(local);
    expect(saved, ['x']);
  });

  test('nothing is dropped while nobody is signed in', () async {
    // Without a session the server refuses everything with 42501.
    await client.auth.signOut(scope: SignOutScope.local).catchError((_) {});
    answers['x'] = (401, '42501');
    await category('x');
    await expectLater(
      SupabaseConnector(client).uploadData(local),
      throwsA(anything),
    );
    expect(await waiting(), 1);
  });
}
