import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/features/products/presentation/products_screen.dart';
import 'package:zynk/features/products/presentation/providers/product_providers.dart';

void main() {
  testWidgets('the Add item menu is gone when its page opens', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var taps = 0;
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const ProductsScreen()),
        GoRoute(
          path: '/products/add',
          builder: (_, _) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => taps++,
                child: const Text('on the form'),
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          allProductsProvider.overrideWith(
            (ref) => Stream.value([
              Product(id: 'p', tenantId: 't', name: 'Cement', basePrice: 750),
            ]),
          ),
          allCategoriesProvider.overrideWith((ref) => Stream.value(const [])),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add item').first);
    await tester.pumpAndSettle();
    // The menu's own entry comes after the button.
    await tester.tap(find.text('Add item').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('on the form'), warnIfMissed: false);
    expect(taps, 1);

    // And it still opens the second time.
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add item').first);
    await tester.pumpAndSettle();
    expect(find.text('Import CSV'), findsOne);
  });
}
