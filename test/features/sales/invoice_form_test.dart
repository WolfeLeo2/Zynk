import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynk/core/models/customer_model.dart';
import 'package:zynk/core/models/sales_models.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/models/user_role.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/providers/profile_provider.dart';
import 'package:zynk/core/services/auth_service.dart';
import 'package:zynk/core/theme/app_theme.dart';
import 'package:zynk/features/customers/providers/customer_providers.dart';
import 'package:zynk/features/pos/domain/pos_cart_item.dart';
import 'package:zynk/features/pos/providers/cart_provider.dart';
import 'package:zynk/features/products/presentation/providers/product_providers.dart';
import 'package:zynk/features/sales/presentation/create_invoice_screen.dart';
import 'package:zynk/features/sales/presentation/edit_invoice_screen.dart';
import 'package:zynk/features/sales/providers/sales_providers.dart';

import '../../support/sales_fakes.dart';

final cable = Product(
  id: 'cable',
  tenantId: 't',
  name: 'Cable',
  basePrice: 220,
);
final cement = Product(
  id: 'cement',
  tenantId: 't',
  name: 'Cement',
  basePrice: 750,
);
final kamau = Customer(
  id: 'c',
  tenantId: 't',
  name: 'Kamau Builders',
  phone: '0712000412',
  loyaltyPoints: 40,
  creditLimit: 50000,
);

void main() {
  late FakeSalesRepository repo;
  late FakeSalesService service;
  late ProviderContainer container;
  var released = false;
  setUp(() => released = false);

  /// Without a [screen], New invoice opens with what is in the cart.
  Future<void> open(WidgetTester tester, [Widget? screen]) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    repo = FakeSalesRepository();
    service = FakeSalesService();
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('before')),
        GoRoute(
          path: '/form',
          builder: (_, _) =>
              screen ??
              CreateInvoiceScreen(
                customer: kamau,
                branchId: 'b',
                cartItems: container.read(cartProvider).items,
              ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authStateProvider.overrideWith((ref) => const Stream.empty()),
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
          tenantIdProvider.overrideWithValue('t'),
          repositoryProvider.overrideWithValue(repo),
          salesServiceProvider.overrideWithValue(service),
          branchesProvider.overrideWith(
            (ref) =>
                Stream.value([Branch(id: 'b', tenantId: 't', name: 'Main')]),
          ),
          allCustomersProvider.overrideWith((ref) => Stream.value([kamau])),
          allProductsProvider.overrideWith(
            (ref) => Stream.value([cable, cement]),
          ),
          allItemGroupsProvider.overrideWith((ref) => Stream.value([])),
          stockByBranchProvider.overrideWith((ref, _) => Stream.value(null)),
          saleDetailProvider.overrideWith(
            (ref, _) => Stream.value(
              Sale(
                id: 's',
                tenantId: 't',
                branchId: 'b',
                customerId: 'c',
                salespersonId: 'p',
                fulfillmentStatus: released
                    ? FulfillmentStatus.released
                    : FulfillmentStatus.unreleased,
              ),
            ),
          ),
          saleItemsProvider.overrideWith(
            (ref, _) => Stream.value([
              SaleItem(
                id: 'line',
                saleId: 's',
                productId: 'cable',
                productName: 'Cable',
                quantity: 10,
                unitPrice: 99.5,
                total: 995,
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
    container = ProviderScope.containerOf(tester.element(find.text('before')));
    container.read(cartProvider.notifier).addItem(cement);
    await tester.pumpAndSettle();
    router.push('/form');
    await tester.pumpAndSettle();
  }

  Widget create([PosCartItem? line]) => CreateInvoiceScreen(
    customer: kamau,
    branchId: 'b',
    cartItems: [line ?? PosCartItem(product: cable, quantity: 10)],
  );
  const edit = EditInvoiceScreen(saleId: 's');

  Future<void> type(WidgetTester tester, String label, String text) async {
    await tester.enterText(find.widgetWithText(TextFormField, label), text);
    await tester.pump();
  }

  Future<void> send(WidgetTester tester, String label) async {
    final button = find.text(label);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  group('part of a unit can be typed', () {
    testWidgets('on New invoice', (tester) async {
      await open(tester, create());
      await type(tester, 'Qty', '0.5');
      await send(tester, 'Submit Invoice');
      expect(service.created.single.single.quantity, 0.5);
    });

    testWidgets('on Edit invoice', (tester) async {
      await open(tester, edit);
      await type(tester, 'Qty', '0.5');
      await send(tester, 'Save Changes');
      expect(service.updated.single.single.quantity, 0.5);
    });
  });

  group('stock on Edit invoice', () {
    testWidgets('counts goods this invoice already released', (tester) async {
      released = true;
      await open(tester, edit);
      repo.stock['cable'] = 2; // The invoice took 10.
      expect(find.textContaining('need releasing again'), findsOne);
      await type(tester, 'Qty', '13');
      await send(tester, 'Save Changes');
      expect(find.textContaining('Available: 12'), findsOne);
      expect(service.updated, isEmpty);
      await type(tester, 'Qty', '12');
      await send(tester, 'Save Changes');
      expect(service.updated.single.single.quantity, 12);
    });

    testWidgets('counts only what is there when nothing was', (tester) async {
      await open(tester, edit);
      repo.stock['cable'] = 2;
      expect(find.textContaining('need releasing again'), findsNothing);
      await send(tester, 'Save Changes');
      expect(find.textContaining('Available: 2'), findsOne);
      expect(service.updated, isEmpty);
    });
  });

  group('cents in a price survive', () {
    testWidgets('on New invoice', (tester) async {
      await open(
        tester,
        create(PosCartItem(product: cable, overridePrice: 99.5)),
      );
      await send(tester, 'Submit Invoice');
      expect(service.created.single.single.effectivePrice, 99.5);
    });

    testWidgets('on Edit invoice', (tester) async {
      await open(tester, edit);
      await send(tester, 'Save Changes');
      expect(service.updated.single.single.unitPrice, 99.5);
    });
  });

  group('a new phone number keeps the credit limit and points', () {
    for (final (name, screen, button) in [
      ('on New invoice', create(), 'Submit Invoice'),
      ('on Edit invoice', edit, 'Save Changes'),
    ]) {
      testWidgets(name, (tester) async {
        await open(tester, screen);
        await tester.enterText(
          find.widgetWithText(TextFormField, '0712000412'),
          '0722000000',
        );
        await send(tester, button);
        final saved = repo.savedCustomers.single;
        expect(saved.phone, '0722000000');
        expect(saved.creditLimit, 50000);
        expect(saved.loyaltyPoints, 40);
      });
    }
  });

  group('the cart in Sell', () {
    testWidgets('stays when a cloned invoice is sent', (tester) async {
      await open(tester, create());
      await send(tester, 'Submit Invoice');
      expect(service.created, hasLength(1));
      expect(container.read(cartProvider).items, hasLength(1));
    });

    testWidgets('empties when it is what was sent', (tester) async {
      await open(tester);
      await send(tester, 'Submit Invoice');
      expect(service.created.single.single.product, cement);
      expect(container.read(cartProvider).isEmpty, isTrue);
    });
  });
}
