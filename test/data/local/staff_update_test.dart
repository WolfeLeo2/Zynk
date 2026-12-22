import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:powersync/powersync.dart' hide Table;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zynk/core/config/powersync.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/data/local/repository.dart';

void main() {
  late Directory dir;
  late PowerSyncDatabase local;
  late PowerSyncRepository repo;
  final sent = <Map<String, dynamic>>[];
  var status = 200;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode(status == 200 ? {'message': 'ok'} : {'error': 'No'}),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  setUp(() async {
    sent.clear();
    dir = await Directory.systemTemp.createTemp('zynk_staff');
    local = PowerSyncDatabase(schema: schema, path: '${dir.path}/t.db');
    await local.initialize();
    repo = PowerSyncRepository(local);
    await local.execute(
      "INSERT INTO profile_branches (id, tenant_id, profile_id, branch_id) VALUES ('x', 't', 'p', 'old')",
    );
    await local.execute('DELETE FROM ps_crud');
  });

  tearDown(() async {
    await local.close();
    await dir.delete(recursive: true);
  });

  Future<void> save() => repo.updateStaff(
    profileId: 'p',
    userId: 'u',
    tenantId: 't',
    name: 'Ann',
    role: 'Manager',
    permissions: ['void_sales'],
    branchIds: ['b1', 'b2'],
    phone: '0700',
  );
  Future<List<Object?>> branches() async => [
    for (final row in await local.getAll(
      'SELECT branch_id FROM profile_branches ORDER BY branch_id',
    ))
      row['branch_id'],
  ];
  Future<Set<Object?>> waitingTables() async => {
    for (final row in await local.getAll('SELECT data FROM ps_crud'))
      (jsonDecode(row['data'] as String) as Map)['type'],
  };

  test('the server saves the person, the app only their branches', () async {
    status = 200;
    await save();
    expect(sent.single, containsPair('permissions', ['void_sales']));
    expect(sent.single, containsPair('branch_id', 'b1'));
    expect(sent.single, containsPair('phone', '0700'));
    expect(await branches(), ['b1', 'b2']);
    expect(await waitingTables(), {'profile_branches'});
  });

  test('when the server refuses, nothing changes here', () async {
    status = 403;
    await expectLater(save(), throwsA(anything));
    expect(await branches(), ['old']);
    expect(await waitingTables(), isEmpty);
  });

  test('a new status goes only through the server', () async {
    status = 200;
    await repo.updateProfileStatus(userId: 'u', status: ProfileStatus.blocked);
    expect(sent.single, {'userId': 'u', 'status': 'blocked'});
    expect(await waitingTables(), isEmpty);
  });
}
