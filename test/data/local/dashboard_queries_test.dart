import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:zynk/core/utils/quantity.dart';
import 'package:zynk/data/local/dashboard_queries.dart';
import 'package:zynk/features/dashboard/domain/day_money.dart';
import 'package:zynk/features/expenses/data/expenses_repository.dart';
import 'package:zynk/features/expenses/models/expense.dart';

import '../../support/test_db.dart';

void main() {
  late Database db;
  final now = DateTime(2026, 12, 22, 23);
  final today = DateTime(2026, 12, 22);

  setUp(() => db = openTestDb());
  tearDown(() => db.close());

  void payment(
    String id,
    DateTime at,
    double amount, {
    String tenant = 't1',
    String branch = 'b1',
  }) => insert(db, 'sale_payments', {
    'id': id,
    'tenant_id': tenant,
    'branch_id': branch,
    'amount': amount,
    'payment_method': 'cash',
    'created_at': at.toUtc().toIso8601String(),
  });

  void expense(DateTime at, double amount) => insert(
    db,
    'expenses',
    expenseValues(
      Expense(
        id: 'e$amount',
        tenantId: 't1',
        branchId: 'b1',
        categoryId: 'c1',
        amount: amount,
        expenseDate: at,
      ),
      now: at,
    ),
  );

  List<DayMoney> days({String? branchId}) {
    final q = dashboardMoneyQuery(
      tenantId: 't1',
      branchId: branchId,
      today: today,
    );
    final rows = dashboardMoney(db.select(q.sql, q.args));
    return summariseDays(
      payments: rows.payments,
      expenses: rows.expenses,
      now: now,
    );
  }

  test('a snapshot row of 0 collected does not hide the real payments', () {
    payment('p', DateTime(2026, 12, 22, 9), 1500);
    expense(DateTime(2026, 12, 22, 9), 200);
    insert(db, 'daily_kpi_snapshots', {
      'id': 's',
      'tenant_id': 't1',
      'branch_id': 'b1',
      'snapshot_date': '2026-12-22',
      'payments_collected': 0,
      'total_expenses': 200,
    });
    expect(days().last.collected, 1500);
    expect(days().last.expenses, 200);
  });

  test('covers fourteen local days for this business and branch', () {
    payment('first', DateTime(2026, 12, 9, 0, 30), 1);
    payment('tooOld', DateTime(2026, 12, 8, 23, 30), 2);
    payment('b2', DateTime(2026, 12, 22, 9), 4, branch: 'b2');
    payment('t2', DateTime(2026, 12, 22, 9), 8, tenant: 't2');
    expect(days().first.previousCollected, 1);
    expect(days().last.collected, 4);
    expect(days(branchId: 'all').last.collected, 4);
    expect(days(branchId: 'b1').last.collected, 0);
  });

  test('a late expense is stored in UTC and counted on its local day', () {
    expense(DateTime(2026, 12, 22, 22), 500);
    final row = db.select('SELECT * FROM expenses').single;
    for (final column in ['expense_date', 'created_at', 'updated_at']) {
      expect(row[column], endsWith('Z'), reason: column);
    }
    expect(days().last.expenses, 500);
    expect(Expense.fromMap(row).expenseDate, DateTime(2026, 12, 22, 22));
  });

  test('the expense list covers the whole local month', () {
    for (final (i, at) in [
      DateTime(2026, 11, 30, 23, 30),
      DateTime(2026, 12, 1, 0, 30),
      DateTime(2026, 12, 31, 23, 59, 59, 900),
      DateTime(2027, 1, 1, 0, 30),
    ].indexed) {
      insert(db, 'expenses', {
        'id': '$i',
        'tenant_id': 't1',
        'amount': 1,
        // The format PowerSync writes, with a space.
        'expense_date': at.toUtc().toIso8601String().replaceFirst('T', ' '),
      });
    }
    final q = expensesQuery(tenantId: 't1', month: DateTime(2026, 12, 5));
    expect([for (final r in db.select(q.sql, q.args)) r['id']], ['2', '1']);
  });

  test('sales today counts approved invoices since local midnight', () {
    void sale(String id, DateTime at, String status) => insert(db, 'sales', {
      'id': id,
      'tenant_id': 't1',
      'branch_id': 'b1',
      'status': status,
      'created_at': at.toUtc().toIso8601String(),
    });
    sale('a', DateTime(2026, 12, 22, 0, 30), 'approved');
    sale('b', DateTime(2026, 12, 22, 9), 'completed');
    sale('c', DateTime(2026, 12, 21, 23, 30), 'approved');
    sale('d', DateTime(2026, 12, 22, 9), 'voided');
    sale('e', DateTime(2026, 12, 22, 9), 'pending_approval');
    final q = salesSinceQuery(tenantId: 't1', since: today);
    expect(db.select(q.sql, q.args).single['count'], 2);
  });

  test('running low: at or under the level, worst first, no services', () {
    void item(String id, num quantity, int level, {int service = 0}) {
      insert(db, 'products', {
        'id': id,
        'tenant_id': 't1',
        'name': id,
        'category_id': 'cat',
        'uom_id': 'u1',
        'base_price': 750,
        'is_service': service,
      });
      insert(db, 'stock', {
        'id': 's$id',
        'tenant_id': 't1',
        'branch_id': 'b1',
        'product_id': id,
        'quantity': quantity,
        'reorder_level': level,
      });
    }

    insert(db, 'categories', {'id': 'cat', 'name': 'Building'});
    insert(db, 'branches', {'id': 'b1', 'name': 'Downtown'});
    insert(db, 'units_of_measurement', {'id': 'u1', 'abbreviation': 'bag'});
    item('plenty', 50, 10);
    item('atLevel', 10, 10);
    item('oversold', -2, 0);
    item('half', 0.5, 5);
    item('service', 0, 0, service: 1);
    for (var i = 0; i < 4; i++) {
      item('nine$i', 9, 9);
    }
    final q = lowStockQuery(tenantId: 't1');
    final low = db.select(q.sql, q.args).map(lowStockItem).toList();
    expect(low.map((i) => i.name).take(2), ['oversold', 'half']);
    expect(low, hasLength(5));
    expect(low.first, (
      id: 'oversold',
      name: 'oversold',
      imageUrl: null,
      categoryName: 'Building',
      branchName: 'Downtown',
      unit: 'bag',
      quantity: -2.0,
      price: 750.0,
    ));
  });

  test('low means the level when one is set, otherwise 5', () {
    const cases = <(num, int?, bool)>[
      (4, 0, true),
      (5, null, true),
      (5.5, 0, false),
      (6, 0, false),
      (8, 10, true),
      (4, 3, false),
      (0, 0, true),
    ];
    for (final (i, (quantity, level, _)) in cases.indexed) {
      insert(db, 'products', {'id': 'i$i', 'tenant_id': 't1', 'name': 'i$i'});
      insert(db, 'stock', {
        'id': 's$i',
        'tenant_id': 't1',
        'product_id': 'i$i',
        'quantity': quantity,
        'reorder_level': level,
      });
    }
    final q = lowStockQuery(tenantId: 't1', limit: 10);
    final listed = db.select(q.sql, q.args).map((row) => row['id']).toSet();
    for (final (i, (quantity, level, low)) in cases.indexed) {
      expect(isLow(quantity, level), low, reason: '$quantity of $level');
      expect(listed.contains('i$i'), low, reason: '$quantity of $level in SQL');
    }
  });
}
