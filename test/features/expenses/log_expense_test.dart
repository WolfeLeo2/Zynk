import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/providers/profile_provider.dart';
import 'package:zynk/features/expenses/data/expenses_repository.dart';
import 'package:zynk/features/expenses/models/expense.dart';
import 'package:zynk/features/expenses/models/expense_category.dart';
import 'package:zynk/features/expenses/presentation/widgets/log_expense_sheet.dart';
import 'package:zynk/features/expenses/providers/expenses_provider.dart';

class _Expenses extends Fake implements ExpensesRepository {
  final saved = <Expense>[];

  @override
  Stream<List<ExpenseCategory>> watchExpenseCategories(String tenantId) =>
      Stream.value([ExpenseCategory(id: 'fuel', tenantId: 't', name: 'Fuel')]);

  @override
  Future<void> insertExpense(Expense expense) async => saved.add(expense);
}

void main() {
  testWidgets('money paid from the bank is saved, to the cent', (tester) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final expenses = _Expenses();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tenantIdProvider.overrideWithValue('t'),
          currentBranchIdProvider.overrideWithValue('b'),
          currentUserProfileProvider.overrideWith((_) => Stream.value(null)),
          branchesProvider.overrideWith(
            (_) => Stream.value([Branch(id: 'b', tenantId: 't', name: 'Main')]),
          ),
          expensesRepositoryProvider.overrideWithValue(expenses),
        ],
        child: const MaterialApp(home: Scaffold(body: LogExpenseSheet())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '1500.50');
    await tester.tap(find.text('Category'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fuel').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cash'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bank').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Expense'));
    await tester.pumpAndSettle();
    expect(expenses.saved.single.amount, 1500.50);
    // The server only takes its own names for ways to pay.
    expect(expenses.saved.single.paymentMethod, 'bank_transfer');
  });
}
