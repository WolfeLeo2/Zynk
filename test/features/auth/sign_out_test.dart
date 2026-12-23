import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:powersync/powersync.dart' hide Column, Table;
import 'package:zynk/core/config/powersync.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/services/auth_service.dart';
import 'package:zynk/data/local/repository.dart';
import 'package:zynk/features/auth/presentation/sign_out.dart';

class _Auth extends Fake implements AuthService {
  int signedOut = 0;

  @override
  Future<void> signOut() async => signedOut++;
}

class _Repo extends Fake implements PowerSyncRepository {
  int waiting;
  Completer<int> sending = Completer();
  _Repo(this.waiting);

  @override
  Future<int> unsentChanges() async => waiting;

  @override
  Future<int> waitUntilSent({Duration timeout = Duration.zero}) =>
      sending.future;
}

void main() {
  group('the question', () {
    Future<(_Auth, _Repo, List<bool>)> open(
      WidgetTester tester,
      int waiting, {
      bool ask = true,
    }) async {
      final auth = _Auth();
      final repo = _Repo(waiting);
      final results = <bool>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(auth),
            repositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () async =>
                      results.add(await signOutSafely(context, ref, ask: ask)),
                  child: const Text('go'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return (auth, repo, results);
    }

    testWidgets('nothing waiting: asks once, then signs out', (tester) async {
      final (auth, _, results) = await open(tester, 0);
      expect(find.text('Sign out?'), findsOne);
      expect(auth.signedOut, 0);
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(auth.signedOut, 1);
      expect(results, [true]);
    });

    testWidgets('nothing waiting, no question wanted', (tester) async {
      final (auth, _, _) = await open(tester, 0, ask: false);
      expect(auth.signedOut, 1);
    });

    testWidgets('says how many are waiting, even when not asking', (
      tester,
    ) async {
      final (auth, _, results) = await open(tester, 3, ask: false);
      expect(find.text('3 changes have not been sent'), findsOne);
      expect(auth.signedOut, 0);
      await tester.tap(find.text('Stay signed in'));
      await tester.pumpAndSettle();
      expect(auth.signedOut, 0);
      expect(results, [false]);
    });

    testWidgets('sends them first, then signs out', (tester) async {
      final (auth, repo, _) = await open(tester, 1);
      expect(find.text('One change has not been sent'), findsOne);
      await tester.tap(find.text('Send, then sign out'));
      await tester.pump();
      expect(find.text('Sending…'), findsOne);
      expect(auth.signedOut, 0);
      repo.sending.complete(0);
      await tester.pumpAndSettle();
      expect(auth.signedOut, 1);
    });

    testWidgets('stays signed in when they could not be sent', (tester) async {
      final (auth, repo, _) = await open(tester, 3);
      await tester.tap(find.text('Send, then sign out'));
      await tester.pump();
      repo.sending.complete(2);
      await tester.pumpAndSettle();
      expect(auth.signedOut, 0);
      expect(find.text('2 changes have not been sent'), findsOne);
      expect(find.textContaining('Check your connection'), findsOne);
      // Someone who forgot their PIN offline must still get out.
      await tester.tap(find.text('Sign out without sending'));
      await tester.pumpAndSettle();
      expect(auth.signedOut, 1);
    });

    testWidgets('fits 320 wide at 200% text', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, 3);
      expect(tester.takeException(), isNull);
    });
  });

  test('counts what is waiting and waits for it to go', () async {
    final dir = await Directory.systemTemp.createTemp('zynk_signout');
    final local = PowerSyncDatabase(schema: schema, path: '${dir.path}/t.db');
    await local.initialize();
    addTearDown(() async {
      await local.close();
      await dir.delete(recursive: true);
    });
    final repo = PowerSyncRepository(local);
    expect(await repo.unsentChanges(), 0);
    await local.execute(
      "INSERT INTO expenses (id, amount) VALUES (uuid(), 10)",
    );
    expect(await repo.unsentChanges(), 1);
    const short = Duration(milliseconds: 300);
    expect(await repo.waitUntilSent(timeout: short), 1);

    final sent = repo.waitUntilSent(timeout: const Duration(seconds: 5));
    await (await local.getNextCrudTransaction())!.complete();
    expect(await sent, 0);
  });
}
