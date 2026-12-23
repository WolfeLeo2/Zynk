import 'package:flutter_test/flutter_test.dart';
import 'package:zynk/features/dashboard/domain/day_money.dart';

void main() {
  final now = DateTime(2026, 12, 22, 10); // a Tuesday
  final today = DateTime(2026, 12, 22);
  final monday = DateTime(2026, 12, 21);

  MoneyEntry entry(DateTime at, double amount, [String method = 'cash']) =>
      (at: at, amount: amount, method: method);

  List<DayMoney> days(
    List<MoneyEntry> payments, [
    List<MoneyEntry> expenses = const [],
  ]) => summariseDays(payments: payments, expenses: expenses, now: now);

  test('seven days, with today against last week at the same time', () {
    final result = days(
      [
        entry(DateTime(2026, 12, 22, 8), 90000, 'mpesa'),
        entry(DateTime(2026, 12, 22, 9), 3258),
        entry(DateTime(2026, 12, 15, 9), 5000),
        entry(DateTime(2026, 12, 15, 16), 40000),
      ],
      [
        entry(DateTime(2026, 12, 22, 9), 500),
        entry(DateTime(2026, 12, 15, 9), 100),
        entry(DateTime(2026, 12, 15, 16), 900),
      ],
    );
    expect(result.length, 7);
    expect(result.first.day, DateTime(2026, 12, 16));
    final last = result.last;
    expect(last.day, today);
    expect(last.collected, 93258);
    expect(last.expenses, 500);
    expect(last.afterExpenses, 92758);
    expect(last.byMethod, {'mpesa': 90000, 'cash': 3258});
    expect(last.previousCollected, 5000);
    expect(last.previousExpenses, 100);
    expect(last.previousAfterExpenses, 4900);
  });

  test('a finished day is compared with the whole day a week before', () {
    final result = days([
      entry(DateTime(2026, 12, 14, 9), 10),
      entry(DateTime(2026, 12, 14, 23, 30), 20),
      entry(DateTime(2026, 12, 13, 23, 59), 40),
    ]);
    expect(result[5].day, monday);
    expect(result[5].previousCollected, 30);
  });

  test('days are cut at local midnight', () {
    final result = days([
      entry(DateTime(2026, 12, 22, 0, 30).toUtc(), 1),
      entry(DateTime(2026, 12, 21, 23, 30).toUtc(), 2),
    ]);
    expect(result.last.collected, 1);
    expect(result[5].collected, 2);
  });

  test('credit notes are not money collected', () {
    final result = days([
      entry(DateTime(2026, 12, 22, 9), 100),
      entry(DateTime(2026, 12, 22, 9), 700, 'credit_note'),
      entry(DateTime(2026, 12, 15, 9), 700, 'credit_note'),
    ]);
    expect(result.last.collected, 100);
    expect(result.last.byMethod, {'cash': 100});
    expect(result.last.previousCollected, 0);
  });

  test('compareText', () {
    String compare(double value, double previous, DateTime day) =>
        compareText(value: value, previous: previous, day: day, now: now);
    expect(
      compare(93258, 71900, today),
      '21,358 more than last Tuesday by this time',
    );
    expect(compare(100, 300, monday), '200 less than last Monday');
    expect(compare(100, 100, monday), 'Same as last Monday');
    expect(compare(100.2, 100, monday), 'Same as last Monday');
    expect(compare(100, 0, monday), 'Nothing collected last Monday');
    expect(compare(100, -50, monday), '150 more than last Monday');
  });
}
