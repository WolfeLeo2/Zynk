import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart' hide Table;
import 'package:zynk/core/config/powersync.dart';
import 'package:zynk/data/local/dashboard_queries.dart';
import 'package:zynk/data/local/repository.dart';

void main() {
  late Directory dir;
  late PowerSyncDatabase local;
  late PowerSyncRepository repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('zynk_items');
    local = PowerSyncDatabase(schema: schema, path: '${dir.path}/t.db');
    await local.initialize();
    repo = PowerSyncRepository(local);
    await local.execute(
      "INSERT INTO item_groups (id, tenant_id, name) VALUES ('g', 't', 'Tiles')",
    );
    for (final id in ['sold', 'credited', 'never']) {
      await local.execute(
        'INSERT INTO products (id, tenant_id, item_group_id, name, cost_price, is_service) '
        "VALUES ('$id', 't', 'g', '$id', 10, 0)",
      );
      await local.execute(
        'INSERT INTO stock (id, tenant_id, branch_id, product_id, quantity) '
        "VALUES ('$id', 't', 'b', '$id', 2)",
      );
    }
    // No name on the line, as on older invoices.
    await local.execute(
      'INSERT INTO sale_items (id, sale_id, tenant_id, product_id, quantity, unit_price, total) '
      "VALUES ('l', 's', 't', 'sold', 1, 20, 20)",
    );
    await local.execute(
      'INSERT INTO credit_note_items (id, tenant_id, product_id, quantity) '
      "VALUES ('c', 't', 'credited', 1)",
    );
    await repo.deleteGroupAndAllItems('g');
  });

  tearDown(() async {
    await local.close();
    await dir.delete(recursive: true);
  });

  test('an old invoice keeps a deleted item and its name', () async {
    final items = await repo.watchSaleItems('s').first;
    expect(items.single.productName, 'sold');
    expect((await repo.getProduct('sold'))?.name, 'sold');
  });

  test(
    'only items never sold are really deleted, and the group goes',
    () async {
      final left = await local.getAll(
        'SELECT id, item_group_id FROM products ORDER BY id',
      );
      expect(left.map((r) => r['id']), ['credited', 'sold']);
      expect(left.map((r) => r['item_group_id']), [null, null]);
      expect(await local.getAll('SELECT id FROM item_groups'), isEmpty);
    },
  );

  test('a deleted item is in no list, count or stock value', () async {
    expect(await repo.watchProducts().first, isEmpty);
    expect(await repo.watchProducts(branchId: 'b').first, isEmpty);
    expect(await repo.getProductsByGroup('g'), isEmpty);
    expect(await repo.watchProductsByGroup('g').first, isEmpty);
    expect(await repo.watchTotalInventoryValue().first, 0);
    expect(await repo.watchTotalInventoryValue(branchId: 'b').first, 0);
    final low = lowStockQuery(tenantId: 't');
    expect(await local.getAll(low.sql, low.args), isEmpty);
    expect(
      await repo.watchStockReport(tenantId: 't', branchId: 'b').first,
      isEmpty,
    );
    for (final branch in [null, 'b']) {
      final summary = await repo
          .watchReportSummary(
            tenantId: 't',
            branchId: branch,
            startDate: DateTime(2026),
            endDate: DateTime(2027),
          )
          .first;
      expect(summary['low_stock_count'], 0);
      expect(summary['inventory_value'], 0);
    }
  });
}
