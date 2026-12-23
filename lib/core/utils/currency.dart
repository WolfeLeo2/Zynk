import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

class CurrencyHelper {
  static final _formatter = NumberFormat.currency(
    locale: 'en_KE',
    symbol: "KES",
    decimalDigits: 0,
  );

  static String format(num amount) {
    if (amount.abs() < 0.01) amount = 0;
    return _formatter.format(amount);
  }

  static final _plain = NumberFormat('#,##0', 'en_KE');

  /// The amount without KES, for rows where the currency is already clear.
  static String plain(num amount) => _plain.format(amount.abs() < 0.01 ? 0 : amount);

  static final _cents = NumberFormat('#,##0.00', 'en_KE');

  /// An amount with its cents when it has any, without KES.
  static String price(num amount) {
    final cents = (amount * 100).round();
    return cents % 100 == 0
        ? _plain.format(cents ~/ 100)
        : _cents.format(cents / 100);
  }
}

/// Adds commas while an amount is typed, and allows two decimals.
class CurrencyInputFormatter extends TextInputFormatter {
  static final _valid = RegExp(r'^\d{1,12}(\.\d{0,2})?$');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final raw = newValue.text.replaceAll(',', '');
    if (raw.isEmpty) return TextEditingValue.empty;
    if (!_valid.hasMatch(raw)) return oldValue;
    final [whole, ...cents] = raw.split('.');
    final text = [CurrencyHelper.plain(int.parse(whole)), ...cents].join('.');
    // The cursor keeps its place, counted from the end.
    final after = newValue.text.length - newValue.selection.end;
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: (text.length - after).clamp(0, text.length),
      ),
    );
  }
}
