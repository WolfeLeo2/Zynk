import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zynk/core/services/auth_service.dart';
import 'package:zynk/data/local/repository.dart';

import '../../support/session.dart';

class _Repo extends Fake implements PowerSyncRepository {}

void main() {
  late List<String> calls;
  late SupabaseClient client;
  var uploadStatus = 200;

  setUp(() {
    calls = [];
    uploadStatus = 200;
    client = SupabaseClient(
      'http://localhost',
      'anon',
      httpClient: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        final upload = request.url.path.startsWith('/storage/');
        return http.Response(
          jsonEncode(
            upload
                ? {'Key': 'x', 'Id': 'x', 'message': 'no', 'statusCode': '403'}
                : {'tenant_id': 'shop'},
          ),
          upload ? uploadStatus : 200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });
  tearDown(() => client.dispose());

  Future<bool> add() =>
      AuthService(client, _Repo()).addSignUpLogo(Uint8List(1), '.png');

  test('uploads under the new shop, then saves it on the shop', () async {
    await client.auth.recoverSession(testSession());
    expect(await add(), isTrue);
    expect(calls, hasLength(3));
    expect(
      calls[1],
      matches(r'^POST /storage/v1/object/logos/tenant_logos/shop_\d+\.png$'),
    );
    expect(calls[2], 'PATCH /rest/v1/tenants');
  });

  test('waits when the email is not confirmed yet', () async {
    expect(await add(), isFalse);
    expect(calls, isEmpty);
  });

  test('a failed upload does not undo the new account', () async {
    uploadStatus = 403;
    await client.auth.recoverSession(testSession());
    expect(await add(), isFalse);
    expect(calls.where((c) => c.startsWith('PATCH')), isEmpty);
  });
}
