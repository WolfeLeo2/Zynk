import 'package:powersync/powersync.dart';
import 'package:zynk/data/local/invoice_queries.dart' show SqlQuery;
import 'package:zynk/features/expenses/models/expense.dart';
import 'package:zynk/features/expenses/models/expense_category.dart';

SqlQuery expensesQuery({
  required String tenantId,
  String? branchId,
  DateTime? month,
}) {
  final where = ['e.tenant_id = ?'];
  final args = <Object?>[tenantId];
  if (branchId != null && branchId != 'all') {
    where.add('e.branch_id = ?');
    args.add(branchId);
  }
  if (month != null) {
    where.add(
      'julianday(e.expense_date) >= julianday(?) '
      'AND julianday(e.expense_date) < julianday(?)',
    );
    args
      ..add(DateTime(month.year, month.month).toUtc().toIso8601String())
      ..add(DateTime(month.year, month.month + 1).toUtc().toIso8601String());
  }
  return (
    sql:
        '''
SELECT
  e.*,
  b.name as branch_name,
  COALESCE(s.name, sp.display_name) as staff_name,
  ec.name as category_name
FROM expenses e
LEFT JOIN branches b ON e.branch_id = b.id
LEFT JOIN staff_members s ON e.staff_member_id = s.id
LEFT JOIN profiles sp ON sp.id = e.staff_member_id
LEFT JOIN expense_categories ec ON e.category_id = ec.id
WHERE ${where.join(' AND ')}
ORDER BY julianday(e.expense_date) DESC''',
    args: args,
  );
}

/// The columns saved for an expense. Dates are UTC with a `Z`: a local time
/// without one would be read back as UTC, up to a day away.
Map<String, Object?> expenseValues(Expense e, {required DateTime now}) => {
  'id': e.id,
  'tenant_id': e.tenantId,
  'branch_id': e.branchId,
  'category_id': e.categoryId,
  'staff_member_id': e.staffMemberId,
  'amount': e.amount,
  'description': e.description,
  'payment_method': e.paymentMethod,
  'expense_date': (e.expenseDate ?? now).toUtc().toIso8601String(),
  'created_at': now.toUtc().toIso8601String(),
  'updated_at': now.toUtc().toIso8601String(),
};

class ExpensesRepository {
  final PowerSyncDatabase _db;

  ExpensesRepository(this._db);

  Stream<List<ExpenseCategory>> watchExpenseCategories(String tenantId) {
    return _db
        .watch(
          'SELECT * FROM expense_categories WHERE tenant_id = ? ORDER BY name ASC',
          parameters: [tenantId],
        )
        .map(
          (rows) => rows.map((row) => ExpenseCategory.fromMap(row)).toList(),
        );
  }

  Stream<List<Expense>> watchExpenses({
    required String tenantId,
    String? branchId,
    DateTime? month,
  }) {
    final q = expensesQuery(
      tenantId: tenantId,
      branchId: branchId,
      month: month,
    );
    return _db
        .watch(q.sql, parameters: q.args)
        .map((rows) => rows.map((row) => Expense.fromMap(row)).toList());
  }

  Future<void> insertExpense(Expense expense) async {
    final row = expenseValues(expense, now: DateTime.now());
    await _db.execute(
      'INSERT INTO expenses (${row.keys.join(', ')}) '
      'VALUES (${List.filled(row.length, '?').join(', ')})',
      row.values.toList(),
    );
  }

  Future<void> insertCategory(ExpenseCategory category) async {
    await _db.execute(
      'INSERT INTO expense_categories (id, tenant_id, name, created_at, updated_at) VALUES (?, ?, ?, ?, ?)',
      [
        category.id,
        category.tenantId,
        category.name,
        DateTime.now().toUtc().toIso8601String(),
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }
}
