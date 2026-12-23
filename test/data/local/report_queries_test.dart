import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:zynk/data/local/report_queries.dart';

import '../../support/test_db.dart';

void main() {
  late Database db;
  const nairobi = Duration(hours: 3);
  // A Monday to a Sunday.
  final start = DateTime(2026, 12, 14), end = DateTime(2026, 12, 20);

  setUp(() => db = openTestDb());
  tearDown(() => db.close());

  /// [at] is the time in the shop, three hours ahead of UTC.
  void sale(
    String id,
    DateTime at, {
    double total = 1000,
    double discount = 0,
    String status = 'approved',
    String tenant = 't1',
    String branch = 'b1',
    List<({double price, double? cost, double quantity})> lines = const [],
  }) {
    insert(db, 'sales', {
      'id': id,
      'tenant_id': tenant,
      'branch_id': branch,
      'status': status,
      'grand_total': total,
      'discount_amount': discount,
      'created_at': DateTime.utc(
        at.year,
        at.month,
        at.day,
        at.hour,
        at.minute,
      ).subtract(nairobi).toIso8601String(),
    });
    for (final (i, line) in lines.indexed) {
      insert(db, 'sale_items', {
        'id': '$id-$i',
        'sale_id': id,
        'tenant_id': tenant,
        'quantity': line.quantity,
        'cost_price': line.cost,
        'total': line.price * line.quantity,
      });
    }
  }

  List<Map<String, Object?>> weeks({
    String? branchId,
    DateTime? from,
    DateTime? to,
  }) {
    final q = weeklyProfitQuery(
      tenantId: 't1',
      branchId: branchId,
      startDate: from ?? start,
      endDate: to ?? end,
      utcOffset: nairobi,
    );
    return db.select(q.sql, q.args);
  }

  List<Map<String, Object?>> days({String? branchId}) {
    final q = dailySalesQuery(
      tenantId: 't1',
      branchId: branchId,
      startDate: start,
      endDate: end,
      utcOffset: nairobi,
    );
    return db.select(q.sql, q.args);
  }

  test('a cost of 0 or nothing counts as missing, and spoils no profit', () {
    sale(
      's',
      DateTime(2026, 12, 15, 9),
      lines: [
        (price: 100, cost: 60, quantity: 2),
        (price: 50, cost: 0, quantity: 1),
        (price: 30, cost: null, quantity: 1),
      ],
    );
    sale(
      'only missing',
      DateTime(2026, 12, 15, 10),
      lines: [(price: 20, cost: null, quantity: 1)],
    );
    final week = weeks().single;
    expect(week['items_sold'], 4);
    expect(week['items_without_cost'], 3);
    expect(week['profit'], 80 + 50 + 30 + 20);
  });

  test('a week that lost money says so', () {
    sale(
      's',
      DateTime(2026, 12, 15, 9),
      discount: 500,
      lines: [(price: 1000, cost: 2500, quantity: 1)],
    );
    expect(weeks().single['profit'], -2000);
  });

  test('weeks run Monday to Sunday, across the new year too', () {
    for (final (i, day) in [
      DateTime(2026, 12, 27, 23), // Sunday
      DateTime(2026, 12, 28, 1), // Monday
      DateTime(2027, 1, 3, 23), // Sunday
      DateTime(2027, 1, 4, 1), // Monday
    ].indexed) {
      sale('s$i', day, lines: [(price: 10, cost: 5, quantity: 1)]);
    }
    expect(
      [
        for (final w in weeks(
          from: DateTime(2026, 12, 21),
          to: DateTime(2027, 1, 10),
        ))
          (w['week_start'], w['invoice_count']),
      ],
      [('2027-01-04', 1), ('2026-12-28', 2), ('2026-12-21', 1)],
    );
  });

  test('a snapshot of 0 does not hide the real sales', () {
    sale('s', DateTime(2026, 12, 15, 9), total: 1500);
    insert(db, 'daily_kpi_snapshots', {
      'id': 'k',
      'tenant_id': 't1',
      'branch_id': 'b1',
      'snapshot_date': '2026-12-15',
      'gross_sales': 0,
      'total_expenses': 200,
    });
    expect(days(), [
      {'day': '2026-12-15', 'revenue': 1500, 'order_count': 1},
    ]);
  });

  test('a sale counts on its day in the shop', () {
    sale('early', DateTime(2026, 12, 16, 1), total: 100);
    sale('late', DateTime(2026, 12, 16, 23, 30), total: 200);
    expect(days(), [
      {'day': '2026-12-16', 'revenue': 300, 'order_count': 2},
    ]);
  });

  test('the first and last day are whole days', () {
    sale('before', DateTime(2026, 12, 13, 23, 59));
    sale('first', DateTime(2026, 12, 14, 0, 1));
    sale('last', DateTime(2026, 12, 20, 23, 59));
    sale('after', DateTime(2026, 12, 21, 0, 1));
    expect([for (final d in days()) d['day']], ['2026-12-14', '2026-12-20']);
  });

  test('only approved sales of this shop and branch', () {
    const line = [(price: 10.0, cost: 5.0, quantity: 1.0)];
    final at = DateTime(2026, 12, 15, 9);
    sale('ok', at, lines: line);
    sale('b2', at, branch: 'b2', lines: line);
    sale('t2', at, tenant: 't2', lines: line);
    for (final s in ['draft', 'voided', 'rejected', 'pending_approval']) {
      sale(s, at, status: s, lines: line);
    }
    expect(days().single['order_count'], 2);
    expect(days(branchId: 'all').single['order_count'], 2);
    expect(days(branchId: 'b1').single['order_count'], 1);
    expect(weeks().single['invoice_count'], 2);
    expect(weeks(branchId: 'b1').single['invoice_count'], 1);
  });
}
