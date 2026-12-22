import 'package:intl/intl.dart';
import 'package:zynk/core/utils/currency.dart';

typedef MoneyEntry = ({DateTime at, double amount, String method});

/// One day's money, with the same weekday a week earlier to compare against.
class DayMoney {
  final DateTime day;
  final double collected, expenses;
  final Map<String, double> byMethod;
  final double previousCollected, previousExpenses;

  const DayMoney({
    required this.day,
    this.collected = 0,
    this.expenses = 0,
    this.byMethod = const {},
    this.previousCollected = 0,
    this.previousExpenses = 0,
  });

  double get afterExpenses => collected - expenses;
  double get previousAfterExpenses => previousCollected - previousExpenses;
}

/// The last seven local days, oldest first. Today is compared with last week
/// only up to the same time of day, or every morning would look like a bad one.
List<DayMoney> summariseDays({
  required List<MoneyEntry> payments,
  required List<MoneyEntry> expenses,
  required DateTime now,
}) {
  // Applied credit notes are stored as payments, but no money came in.
  final money = payments.where((p) => p.method != 'credit_note').toList();

  // DateTime(y, m, d - n) rather than subtracting hours, so a clock change
  // doesn't move midnight.
  DateTime day(int ago) => DateTime(now.year, now.month, now.day - ago);
  Iterable<MoneyEntry> between(
    List<MoneyEntry> entries,
    DateTime from,
    DateTime to,
  ) => entries.where((e) => !e.at.isBefore(from) && e.at.isBefore(to));
  double sum(Iterable<MoneyEntry> entries) =>
      entries.fold(0, (total, e) => total + e.amount);

  return [
    for (var ago = 6; ago >= 0; ago--)
      () {
        final (from, to) = (day(ago), day(ago - 1));
        final previousFrom = day(ago + 7);
        final previousTo = ago == 0
            ? DateTime(
                now.year,
                now.month,
                now.day - 7,
                now.hour,
                now.minute,
                now.second,
              )
            : day(ago + 6);
        final collected = between(money, from, to);
        final byMethod = <String, double>{};
        for (final p in collected) {
          byMethod[p.method] = (byMethod[p.method] ?? 0) + p.amount;
        }
        return DayMoney(
          day: from,
          collected: sum(collected),
          expenses: sum(between(expenses, from, to)),
          byMethod: byMethod,
          previousCollected: sum(between(money, previousFrom, previousTo)),
          previousExpenses: sum(between(expenses, previousFrom, previousTo)),
        );
      }(),
  ];
}

/// "21,358 more than last Tuesday by this time".
String compareText({
  required double value,
  required double previous,
  required DateTime day,
  required DateTime now,
}) {
  final isToday =
      day.year == now.year && day.month == now.month && day.day == now.day;
  final last =
      'last ${DateFormat.EEEE().format(day)}${isToday ? ' by this time' : ''}';
  if (previous == 0) return 'Nothing collected $last';
  final difference = (value - previous).round();
  if (difference == 0) return 'Same as $last';
  final amount = CurrencyHelper.plain(difference.abs());
  return '$amount ${difference > 0 ? 'more' : 'less'} than $last';
}
