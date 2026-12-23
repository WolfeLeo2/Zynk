import 'package:flutter_test/flutter_test.dart';
import 'package:zynk/shared/widgets/phone_field.dart';

void main() {
  test('builds E.164 from national and international input', () {
    expect(toE164('254', '0700 123 456'), '+254700123456');
    expect(toE164('254', '700123456'), '+254700123456');
    expect(toE164('254', '+233 24 123 4567'), '+233241234567');
    expect(toE164('254', ''), '');
    expect(toE164('254', '+'), '');
  });

  test('rejects numbers that are too short or too long', () {
    expect(isPlausiblePhone('254', '0700123456'), isTrue);
    expect(isPlausiblePhone('254', '+233241234567'), isTrue);
    expect(isPlausiblePhone('254', ''), isFalse);
    expect(isPlausiblePhone('254', '12345'), isFalse);
    expect(isPlausiblePhone('254', '7001234567890'), isFalse);
  });
}
