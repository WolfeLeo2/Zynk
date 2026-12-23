import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynk/core/utils/currency.dart';

void main() {
  String typed(String text) {
    var value = TextEditingValue.empty;
    for (var i = 1; i <= text.length; i++) {
      final next = value.text + text[i - 1];
      value = CurrencyInputFormatter().formatEditUpdate(
        value,
        TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        ),
      );
    }
    return value.text;
  }

  test('an amount being typed keeps its cents', () {
    expect(typed('2028.75'), '2,028.75');
    expect(typed('321.5'), '321.5');
    expect(typed('1500000'), '1,500,000');
    expect(typed('12.345'), '12.34');
    expect(typed('1.2.3'), '1.23');
  });

  test('a price shows its cents only when it has any', () {
    expect(CurrencyHelper.price(2028.75), '2,028.75');
    expect(CurrencyHelper.price(1253), '1,253');
  });
}
