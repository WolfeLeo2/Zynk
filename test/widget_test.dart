// Zynk POS Widget Tests
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package.

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/main.dart';

void main() {
  group('Zynk App Tests', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    testWidgets('Sign-in screen shows on initial load', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const MyApp(),
        ),
      );
      await tester.pump(const Duration(seconds: 2));

      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text('Sign In'), findsOneWidget);
    });

    testWidgets('Back still reaches the app after a sheet has closed', (
      tester,
    ) async {
      final sent = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          sent.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const MyApp(),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      showDialog<void>(
        context: tester.element(find.text('Welcome back')),
        builder: (_) => const Text('a sheet'),
      );
      await tester.pump(const Duration(seconds: 1));
      Navigator.pop(tester.element(find.text('a sheet')));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      Object? handles() => sent
          .lastWhere(
            (c) => c.method == 'SystemNavigator.setFrameworkHandlesBack',
          )
          .arguments;
      expect(handles(), isTrue);
      // With nothing left to go back to, it still leaves the app.
      await tester.binding.handlePopRoute();
      expect(sent.map((c) => c.method), contains('SystemNavigator.pop'));
    });
  });
}
