import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart' hide Table;
import 'package:zynk/core/config/powersync.dart';
import 'package:zynk/data/local/repository.dart';

/// The dates chosen in Reports are whole days in the shop, first and last
/// included.
void main() {
  late Directory dir;
  late PowerSyncDatabase local;
  late PowerSyncRepository repo;
  final start = DateTime(2026, 12), end = DateTime(2026, 12, 22);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('zynk_reports');
    local = PowerSyncDatabase(schema: schema, path: '${dir.path}/t.db');
    await local.initialize();
    repo = PowerSyncRepository(local);
    await local.execute(
      "INSERT INTO products (id, tenant_id, name) VALUES ('p', 't', 'Tile')",
    );
    for (final (id, at) in [
      ('before', DateTime(2026, 11, 30, 23, 59)),
      ('first', DateTime(2026, 12, 1, 0, 1)),
      ('last', DateTime(2026, 12, 22, 23, 59)),
      ('after', DateTime(2026, 12, 23, 0, 1)),
    ]) {
      // As the server sends them.
      final utc = at.toUtc().toIso8601String().replaceFirst('T', ' ');
      await local.execute(
        'INSERT INTO sales (id, tenant_id, branch_id, salesperson_id, status, '
        'fulfillment_status, grand_total, created_at) '
        "VALUES (?, 't', 'b', 's', 'approved', 'fulfilled', 100, ?)",
        [id, utc],
      );
      await local.execute(
        'INSERT INTO sale_items (id, sale_id, tenant_id, product_id, quantity, total) '
        "VALUES (?, ?, 't', 'p', 1, 100)",
        [id, id],
      );
      await local.execute(
        'INSERT INTO sale_payments (id, sale_id, tenant_id, branch_id, amount, payment_method, created_at) '
        "VALUES (?, ?, 't', 'b', 100, 'cash', ?)",
        [id, id, utc],
      );
      await local.execute(
        'INSERT INTO commissions (id, sale_id, tenant_id, salesperson_id, amount, status, created_at) '
        "VALUES (?, ?, 't', 's', 5, 'pending', ?)",
        [id, id, utc],
      );
    }
  });

  tearDown(() async {
    await local.close();
    await dir.delete(recursive: true);
  });

  for (final branch in [null, 'b']) {
    test('every figure counts the same days, branch $branch', () async {
      final summary = await repo
          .watchReportSummary(
            tenantId: 't',
            branchId: branch,
            startDate: start,
            endDate: end,
          )
          .first;
      expect(summary['gross_sales'], 200);
      expect(summary['payments_collected'], 200);
      final payments = await repo
          .watchPaymentMethodBreakdownInRange(
            tenantId: 't',
            branchId: branch,
            startDate: start,
            endDate: end,
          )
          .first;
      expect(payments.single['total'], 200);
      final top = await repo
          .watchTopProductsInRange(
            tenantId: 't',
            branchId: branch,
            startDate: start,
            endDate: end,
          )
          .first;
      expect(top.single['total_sold'], 2);
      final statuses = await repo
          .watchInvoiceStatusBreakdown(
            tenantId: 't',
            branchId: branch,
            startDate: start,
            endDate: end,
          )
          .first;
      expect(statuses.single['count'], 2);
      final commissions = await repo
          .watchCommissionSummaryRaw(
            tenantId: 't',
            branchId: branch,
            startDate: start,
            endDate: end,
          )
          .first;
      expect(commissions.single['total_pending'], 10);
      expect(commissions.single['sales_count'], 2);
      final list = await repo
          .watchCommissions(
            tenantId: 't',
            branchId: branch,
            startDate: start,
            endDate: end,
          )
          .first;
      expect([for (final c in list) c.id], ['last', 'first']);
    });
  }
}
