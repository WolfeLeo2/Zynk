import 'package:button_group_m3e/button_group_m3e.dart';
import 'package:button_m3e/button_m3e.dart';
import 'package:flutter/material.dart' as flutter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:m3e_card_list/m3e_card_list.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/routes.dart';
import 'package:zynk/core/services/auth_service.dart';
import 'package:zynk/core/theme/app_theme.dart';
import 'package:zynk/features/auth/providers/lock_provider.dart';
import 'package:zynk/main.dart';

class _Mode extends ThemeModeNotifier {
  final ThemeMode mode;
  _Mode(this.mode);

  @override
  ThemeMode build() => mode;
}

class _Unlocked extends LockNotifier {
  @override
  bool build() => false;
}

class _AutoLock extends AutoLockNotifier {
  @override
  int build() => 60;
}

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('card lists and button groups have our colours, ${mode.name}', (
      tester,
    ) async {
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: Column(
                children: [
                  M3ECardList(
                    itemCount: 1,
                    itemBuilder: (_, _) => const Text('0 to 5'),
                  ),
                  ButtonGroupM3E(
                    type: ButtonGroupM3EType.connected,
                    style: ButtonM3EStyle.filled,
                    actions: [
                      ButtonGroupM3EAction(
                        label: const Text('Add'),
                        onPressed: () {},
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            themeModeProvider.overrideWith(() => _Mode(mode)),
            lockProvider.overrideWith(_Unlocked.new),
            autoLockSecondsProvider.overrideWith(_AutoLock.new),
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            routerProvider.overrideWithValue(router),
          ],
          child: const MyApp(),
        ),
      );
      await tester.pumpAndSettle();

      final colors =
          (mode == ThemeMode.dark ? AppTheme.darkTheme : AppTheme.lightTheme)
              .colorScheme;
      Color? behind(String text) => tester
          .widget<flutter.Material>(
            find
                .ancestor(
                  of: find.text(text),
                  matching: find.byType(flutter.Material),
                )
                .first,
          )
          .color;
      expect(behind('0 to 5'), colors.surfaceContainerHighest);
      expect(behind('Add'), colors.primary);
    });
  }
}
