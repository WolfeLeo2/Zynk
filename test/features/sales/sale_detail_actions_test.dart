import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynk/core/models/sales_models.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/models/user_role.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/providers/profile_provider.dart';
import 'package:zynk/core/services/auth_service.dart';
import 'package:zynk/core/theme/app_theme.dart';
import 'package:zynk/features/customers/providers/customer_providers.dart';
import 'package:zynk/features/products/presentation/providers/product_providers.dart';
import 'package:zynk/features/sales/presentation/sale_detail_screen.dart';
import 'package:zynk/features/sales/providers/sales_providers.dart';

import '../../support/sales_fakes.dart';

void main() {
  late FakeSalesService service;

  Future<void> open(
    WidgetTester tester, {
    required InvoiceStatus status,
    double paid = 0,
    double total = 100,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    service = FakeSalesService();
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const SaleDetailScreen(saleId: 's'),
        ),
        GoRoute(
          path: '/sales/:id/edit',
          builder: (_, _) => const Text('the edit page'),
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
          salesServiceProvider.overrideWithValue(service),
          saleDetailProvider('s').overrideWith(
            (ref) => Stream.value(
              Sale(
                id: 's',
                tenantId: 't',
                branchId: 'b',
                invoiceNumber: 'INV-1',
                status: status,
                grandTotal: total,
                amountPaid: paid,
                paymentStatus: paid > 0
                    ? PaymentStatus.partiallyPaid
                    : PaymentStatus.unpaid,
              ),
            ),
          ),
          saleItemsProvider('s').overrideWith((ref) => Stream.value(const [])),
          saleApprovalsProvider(
            's',
          ).overrideWith((ref) => Stream.value(const [])),
          salePaymentsProvider(
            's',
          ).overrideWith((ref) => Stream.value(const [])),
          creditNotesForSaleProvider(
            's',
          ).overrideWith((ref) => Stream.value(const [])),
          allProductsProvider.overrideWith((ref) => Stream.value(const [])),
          allCustomersProvider.overrideWith((ref) => Stream.value(const [])),
          branchesProvider.overrideWith((ref) => Stream.value(const [])),
        ],
        child: MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.adaptive.more).last);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  for (final (item, button) in [
    ('Unapprove Invoice', 'Unapprove'),
    ('Edit Approved Invoice', 'Unapprove & Edit'),
  ]) {
    testWidgets('$item says that payments stay', (tester) async {
      await open(tester, status: InvoiceStatus.approved, paid: 40);
      await tap(tester, item);
      expect(find.textContaining('Payments stay'), findsOne);
      expect(find.textContaining('deleted'), findsNothing);
      await tap(tester, button);
      expect(service.done, ['unapprove']);
    });
  }

  testWidgets('a waiting invoice with payments can be edited', (tester) async {
    await open(tester, status: InvoiceStatus.pendingApproval, paid: 40);
    expect(find.text('Reject'), findsNothing);
    await tap(tester, 'Edit Invoice');
    expect(find.text('the edit page'), findsOne);
  });

  for (final (item, status, button, sent) in [
    ('Reject', InvoiceStatus.pendingApproval, 'Reject', 'reject'),
    ('Void Sale', InvoiceStatus.approved, 'Void', 'void'),
  ]) {
    testWidgets('$item asks why first', (tester) async {
      await open(tester, status: status);
      await tap(tester, item);
      expect(service.done, isEmpty);
      await tap(tester, button);
      expect(service.done, isEmpty, reason: 'no reason given yet');
      await tester.enterText(find.byType(TextField), '  Wrong price ');
      await tester.pump();
      await tap(tester, button);
      expect(service.done, ['$sent Wrong price']);
    });
  }

  testWidgets('leaving the question does nothing', (tester) async {
    await open(tester, status: InvoiceStatus.pendingApproval);
    await tap(tester, 'Reject');
    await tap(tester, 'Cancel');
    expect(service.done, isEmpty);
  });

  testWidgets('a payment is offered to the cent, with no overpayment', (
    tester,
  ) async {
    await open(tester, status: InvoiceStatus.approved, total: 2028.75);
    await tester.tapAt(const Offset(10, 10)); // Closes the menu.
    await tester.pumpAndSettle();
    await tap(tester, 'Record Payment');
    expect(find.text('2,028.75'), findsOne);
    await tester.enterText(find.byType(TextField).last, 'REF');
    await tester.pump();
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    expect(find.text('Overpayment'), findsNothing);
    expect(service.done, ['pay 2028.75']);
  });
}
