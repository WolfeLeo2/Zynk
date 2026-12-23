import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

  group('in a form', () {
    Future<bool> check(
      WidgetTester tester, {
      String? stored,
      String? typed,
    }) async {
      final form = GlobalKey<FormState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Form(
              key: form,
              child: PhoneField(initialValue: stored, onChanged: (_, _) {}),
            ),
          ),
        ),
      );
      if (typed != null) await tester.enterText(find.byType(TextField), typed);
      final ok = form.currentState!.validate();
      await tester.pump();
      return ok;
    }

    testWidgets('a number that is too short is refused', (tester) async {
      expect(await check(tester, typed: '12'), isFalse);
      expect(find.text('This number is too short or too long'), findsOne);
    });

    testWidgets('a whole number, or none, is fine', (tester) async {
      expect(await check(tester, typed: '0722 333 444'), isTrue);
      expect(await check(tester), isTrue);
    });

    testWidgets('an old one that was not touched does not block the rest', (
      tester,
    ) async {
      expect(await check(tester, stored: '+25412'), isTrue);
    });
  });
}
