import 'package:zynk/data/local/invoice_queries.dart' show SqlQuery;
import 'package:zynk/features/dashboard/domain/day_money.dart';

typedef LowStockItem = ({
  String id,
  String name,
  String? imageUrl,
  String? categoryName,
  String? branchName,
  String unit,
  double quantity,
  double price,
});

String _utc(DateTime at) => at.toUtc().toIso8601String();

({String sql, List<Object?> args}) _scope(
  String tenantId,
  String? branchId, [
  String prefix = '',
]) => branchId == null || branchId == 'all'
    ? (sql: '${prefix}tenant_id = ?', args: [tenantId])
    : (
        sql: '${prefix}tenant_id = ? AND ${prefix}branch_id = ?',
        args: [tenantId, branchId],
      );

/// Every payment and expense in the fourteen local days ending [today], as
/// they were recorded. summariseDays does all the grouping.
SqlQuery dashboardMoneyQuery({
  required String tenantId,
  String? branchId,
  required DateTime today,
}) {
  final scope = _scope(tenantId, branchId);
  final from = _utc(DateTime(today.year, today.month, today.day - 13));
  return (
    sql:
        '''
SELECT 'payment' AS kind, created_at AS at, amount, payment_method AS method
FROM sale_payments
WHERE ${scope.sql} AND julianday(created_at) >= julianday(?)
UNION ALL
SELECT 'expense', expense_date, amount, ''
FROM expenses
WHERE ${scope.sql} AND julianday(expense_date) >= julianday(?)''',
    args: [...scope.args, from, ...scope.args, from],
  );
}

({List<MoneyEntry> payments, List<MoneyEntry> expenses}) dashboardMoney(
  Iterable<Map<String, dynamic>> rows,
) {
  final payments = <MoneyEntry>[], expenses = <MoneyEntry>[];
  for (final r in rows) {
    (r['kind'] == 'payment' ? payments : expenses).add((
      at: DateTime.parse(r['at'] as String),
      amount: (r['amount'] as num?)?.toDouble() ?? 0,
      method: (r['method'] as String?) ?? 'other',
    ));
  }
  return (payments: payments, expenses: expenses);
}

/// `count` of approved invoices made since [since].
SqlQuery salesSinceQuery({
  required String tenantId,
  String? branchId,
  required DateTime since,
}) {
  final scope = _scope(tenantId, branchId);
  return (
    sql:
        '''
SELECT COUNT(*) AS count FROM sales
WHERE ${scope.sql} AND julianday(created_at) >= julianday(?)
  AND status IN ('approved', 'partially_paid', 'paid', 'completed')''',
    args: [...scope.args, _utc(since)],
  );
}

/// `isLow` from `quantity.dart`, for a stock table named by [prefix].
String lowStockSql(String prefix) =>
    '${prefix}quantity <= CASE WHEN ${prefix}reorder_level > 0 '
    'THEN ${prefix}reorder_level ELSE 5 END';

SqlQuery lowStockQuery({
  required String tenantId,
  String? branchId,
  int limit = 5,
}) {
  final scope = _scope(tenantId, branchId, 'st.');
  return (
    sql:
        '''
SELECT p.id, p.name, p.image_url, p.base_price, c.name AS category_name,
  b.name AS branch_name, u.abbreviation AS unit, st.quantity
FROM stock st
JOIN products p ON p.id = st.product_id
LEFT JOIN categories c ON c.id = p.category_id
LEFT JOIN branches b ON b.id = st.branch_id
LEFT JOIN units_of_measurement u ON u.id = p.uom_id
WHERE ${scope.sql} AND ${lowStockSql('st.')}
  AND COALESCE(p.is_service, 0) = 0 AND p.deleted_at IS NULL
ORDER BY st.quantity, p.name
LIMIT ?''',
    args: [...scope.args, limit],
  );
}

LowStockItem lowStockItem(Map<String, dynamic> row) => (
  id: row['id'] as String,
  name: (row['name'] as String?) ?? '',
  imageUrl: row['image_url'] as String?,
  categoryName: row['category_name'] as String?,
  branchName: row['branch_name'] as String?,
  unit: (row['unit'] as String?) ?? '',
  quantity: (row['quantity'] as num?)?.toDouble() ?? 0,
  price: (row['base_price'] as num?)?.toDouble() ?? 0,
);
