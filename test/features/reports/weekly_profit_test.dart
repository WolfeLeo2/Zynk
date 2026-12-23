import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/providers/profile_provider.dart';
import 'package:zynk/core/theme/app_theme.dart';
import 'package:zynk/features/reports/presentation/reports_screen.dart';


Map<String, dynamic> week(
  String start,
  double profit, {
  int sold = 20,
  int missing = 0,
}) => {
  'week_start': start,
  'profit': profit,
  'revenue': 5000.0,
  'invoice_count': 1,
  'items_sold': sold,
  'items_without_cost': missing,
};

void main() {
  Future<void> open(
    WidgetTester tester,
    List<Map<String, dynamic>> weeks, {
    double width = 390,
  }) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tenantIdProvider.overrideWithValue('t'),
          currentUserProfileProvider.overrideWith((_) => Stream.value(null)),
          branchesProvider.overrideWith((_) => Stream.value(const <Branch>[])),
          reportsSummaryProvider.overrideWith((_) => Stream.value(const {})),
          reportsDailySalesProvider.overrideWith((_) => Stream.value(const [])),
          reportsWeeklyProfitProvider.overrideWith((_) => Stream.value(weeks)),
          reportsPaymentBreakdownProvider.overrideWith(
            (_) => Stream.value(const []),
          ),
          reportsTopProductsProvider.overrideWith(
            (_) => Stream.value(const []),
          ),
          reportsInvoiceStatusProvider.overrideWith(
            (_) => Stream.value(const []),
          ),
          reportsCommissionSummaryProvider.overrideWith(
            (_) => Stream.value(const []),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const ReportsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  BarChartData chart(WidgetTester tester) =>
      tester.widget<BarChart>(find.byType(BarChart)).data;

  testWidgets('a loss is drawn below the zero line, in red', (
    tester,
  ) async {
    // Newest first, as the query gives them.
    await open(tester, [week('2026-12-14', -2000), week('2026-12-07', 3000)]);
    final data = chart(tester);
    final bars = [for (final g in data.barGroups) g.barRods.single];
    expect([for (final b in bars) b.toY], [3000, -2000]);
    final red = Theme.of(
      tester.element(find.byType(BarChart)),
    ).colorScheme.error;
    expect(bars.last.color, red);
    expect(bars.first.color, isNot(red));
    expect(data.minY, lessThan(-2000));
    expect(data.maxY, greaterThan(3000));
    expect(data.extraLinesData.horizontalLines.single.y, 0);
  });

  testWidgets('only losses, or only profit, still show the zero line', (
    tester,
  ) async {
    await open(tester, [week('2026-12-14', -2000)]);
    expect(chart(tester).minY, lessThan(-2000));
    expect(chart(tester).maxY, 0);
    await tester.pumpWidget(const SizedBox());
    await open(tester, [week('2026-12-14', 2000)]);
    expect(chart(tester).minY, 0);
  });

  testWidgets('says how many items had no buying price', (tester) async {
    await open(tester, [
      week('2026-12-14', 100, sold: 30, missing: 10),
      week('2026-12-07', 100, sold: 10, missing: 2),
    ]);
    expect(
      find.text(
        '12 of 40 items sold had no buying price, so real profit is lower.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('says nothing when every item had one', (tester) async {
    await open(tester, [week('2026-12-14', 100)]);
    expect(find.textContaining('buying price'), findsNothing);
  });
}
