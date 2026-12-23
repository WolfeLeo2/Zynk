import 'package:zynk/data/local/invoice_queries.dart' show SqlQuery;

/// From the first moment of [first]'s day to the first moment after [last]'s,
/// in UTC. Compare with `>=` and `<`, inside `julianday()`, because the server
/// writes times in another format.
(String, String) wholeDays(DateTime first, DateTime last) => (
  DateTime(first.year, first.month, first.day).toUtc().toIso8601String(),
  DateTime(last.year, last.month, last.day + 1).toUtc().toIso8601String(),
);

/// The sales both charts count, from the start of [startDate] to the end of
/// [endDate], in the shop's own days. `day` is the day in the shop.
SqlQuery _countedSales({
  required String tenantId,
  required String? branchId,
  required DateTime startDate,
  required DateTime endDate,
  required Duration utcOffset,
}) {
  final minutes = utcOffset.inMinutes;
  final day = "date(created_at, '${minutes < 0 ? '' : '+'}$minutes minutes')";
  final all = branchId == null || branchId == 'all';
  return (
    sql:
        '''
SELECT id, grand_total, COALESCE(discount_amount, 0) AS discount, $day AS day
FROM sales
WHERE tenant_id = ?${all ? '' : ' AND branch_id = ?'}
  AND $day BETWEEN ? AND ?
  AND status NOT IN ('draft', 'voided', 'rejected', 'pending_approval')''',
    args: [tenantId, if (!all) branchId, _day(startDate), _day(endDate)],
  );
}

String _day(DateTime at) =>
    DateTime.utc(at.year, at.month, at.day).toIso8601String().substring(0, 10);

/// `day`, `revenue` and `order_count` for each day with sales, oldest first.
SqlQuery dailySalesQuery({
  required String tenantId,
  String? branchId,
  required DateTime startDate,
  required DateTime endDate,
  required Duration utcOffset,
}) {
  final sales = _countedSales(
    tenantId: tenantId,
    branchId: branchId,
    startDate: startDate,
    endDate: endDate,
    utcOffset: utcOffset,
  );
  return (
    sql:
        '''
SELECT day, COALESCE(SUM(grand_total), 0) AS revenue, COUNT(*) AS order_count
FROM (${sales.sql})
GROUP BY day ORDER BY day''',
    args: sales.args,
  );
}

/// One row for each week with sales, newest first. `week_start` is its Monday.
/// `items_sold` counts invoice lines, and `items_without_cost` those with no
/// buying price. They were saved as 0, so they look like pure profit.
SqlQuery weeklyProfitQuery({
  required String tenantId,
  String? branchId,
  required DateTime startDate,
  required DateTime endDate,
  required Duration utcOffset,
}) {
  final sales = _countedSales(
    tenantId: tenantId,
    branchId: branchId,
    startDate: startDate,
    endDate: endDate,
    utcOffset: utcOffset,
  );
  return (
    sql:
        '''
WITH invoice_profit AS (
  SELECT s.id, s.day, s.discount,
    SUM(COALESCE(i.total, 0)) AS revenue,
    SUM(COALESCE(i.cost_price, 0) * i.quantity) AS cost,
    COUNT(*) AS items_sold,
    SUM(COALESCE(i.cost_price, 0) = 0) AS items_without_cost
  FROM (${sales.sql}) s JOIN sale_items i ON i.sale_id = s.id
  GROUP BY s.id
)
SELECT date(day, 'weekday 0', '-6 days') AS week_start,
  SUM(revenue - discount - cost) AS profit,
  SUM(revenue - discount) AS revenue,
  COUNT(*) AS invoice_count,
  SUM(items_sold) AS items_sold,
  SUM(items_without_cost) AS items_without_cost
FROM invoice_profit
GROUP BY week_start ORDER BY week_start DESC''',
    args: sales.args,
  );
}
