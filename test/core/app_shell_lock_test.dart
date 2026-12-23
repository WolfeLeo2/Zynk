import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynk/core/app_shell.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/models/user_role.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/providers/profile_provider.dart';
import 'package:zynk/core/services/app_update_service.dart';
import 'package:zynk/core/services/auth_service.dart';
import 'package:zynk/features/auth/presentation/lock_screen.dart';
import 'package:zynk/features/auth/providers/lock_provider.dart';

void main() {
  testWidgets('the PIN lock closes an open dialog', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appStartedWithSessionProvider.overrideWithValue(false),
        authStateProvider.overrideWith((ref) => const Stream.empty()),
        branchesProvider.overrideWith((ref) => Stream.value(const [])),
        appUpdateProvider.overrideWith((ref) async => null),
        currentUserProfileProvider.overrideWith(
          (ref) => Stream.value(
            Profile(
              id: 'p',
              userId: 'u',
              tenantId: 't',
              role: UserRole.owner,
              displayName: 'Achieng',
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final router = GoRouter(
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => AppShell(navigationShell: shell),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(path: '/', builder: (_, _) => const Text('home')),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump();

    showDialog<void>(
      context: tester.element(find.text('home')),
      builder: (_) => const AlertDialog(title: Text('Customer balance')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Customer balance'), findsOneWidget);

    container.read(lockProvider.notifier).lock();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Customer balance'), findsNothing);
    expect(find.byType(LockScreen), findsOneWidget);
  });
}
