import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/providers/profile_provider.dart';
import 'package:zynk/core/theme/app_theme.dart';
import 'package:zynk/data/local/repository.dart';
import 'package:zynk/features/products/presentation/add_product_screen.dart';
import 'package:zynk/features/products/presentation/providers/product_providers.dart';

class _Repo extends Fake implements PowerSyncRepository {
  Product? saved;

  @override
  Future<void> updateProduct(
    Product product, {
    List<String>? targetBranchIds,
  }) async => saved = product;

  @override
  Future<void> createProduct(
    Product product, {
    List<String>? targetBranchIds,
  }) async => saved = product;

  @override
  Stream<List<Product>> watchProducts({String? branchId}) =>
      Stream.value(const []);

  @override
  Future<List<Branch>> getBranches(String tenantId) async => const [];
}

void main() {
  late _Repo repo;

  Future<void> open(
    WidgetTester tester,
    Product? item, {
    bool clone = false,
  }) async {
    repo = _Repo();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('before')),
        GoRoute(
          path: '/form',
          builder: (_, _) =>
              AddProductScreen(existingProduct: item, isCloneMode: clone),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          repositoryProvider.overrideWithValue(repo),
          currentUserProfileProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          allCategoriesProvider.overrideWith((ref) => Stream.value(const [])),
          allUomProvider.overrideWith((ref) => Stream.value(const [])),
          allItemGroupsProvider.overrideWith(
            (ref) => Stream.value([
              ItemGroup(
                id: 'tiles',
                tenantId: 't',
                name: 'Tiles',
                defaultSellingPrice: 750,
                defaultBuyingPrice: 600,
                defaultPricingUnit: 'sqm',
                defaultCoveragePerBox: 1.67,
              ),
            ]),
          ),
        ],
        child: MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    router.push('/form');
    await tester.pumpAndSettle();
  }

  Product tile({String? unit}) => Product(
    id: 'tile',
    tenantId: 't',
    name: 'Black tile',
    itemGroupId: 'tiles',
    pricingUnit: unit,
  );

  testWidgets('a tile that follows its group still does after saving', (
    tester,
  ) async {
    await open(tester, tile());
    expect(find.textContaining('null'), findsNothing);
    expect(find.text('750.0'), findsOne);
    expect(find.text('Per Sqm (Coverage)'), findsOne);
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    final saved = repo.saved!;
    expect(
      (
        saved.pricingUnit,
        saved.coveragePerBox,
        saved.basePrice,
        saved.costPrice,
      ),
      (null, null, null, null),
    );
  });

  testWidgets('a unit of its own stays', (tester) async {
    await open(tester, tile(unit: 'piece'));
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect(repo.saved!.pricingUnit, 'piece');
  });

  testWidgets('a copied tile follows the group too', (tester) async {
    await open(tester, tile(), clone: true);
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect((repo.saved!.id == 'tile', repo.saved!.pricingUnit), (false, null));
  });

  testWidgets('a new tile follows the group it is put in', (tester) async {
    await open(tester, null);
    await tester.enterText(find.byType(TextFormField).first, 'White tile');
    await tester.tap(find.text('Item Group *'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tiles').last);
    await tester.pumpAndSettle();
    expect(find.text('Per Sqm (Coverage)'), findsOne);
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect((repo.saved!.itemGroupId, repo.saved!.pricingUnit), ('tiles', null));
  });
}
