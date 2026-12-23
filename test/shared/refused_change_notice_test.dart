import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zynk/core/config/powersync.dart';
import 'package:zynk/shared/widgets/refused_change_notice.dart';

void main() {
  testWidgets('says how many changes could not be saved', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => RefusedChangeNotice(child: child!),
        home: const Scaffold(),
      ),
    );
    reportRefused(1);
    await tester.pumpAndSettle();
    expect(find.text('One change could not be saved'), findsOne);
    reportRefused(3);
    await tester.pumpAndSettle();
    expect(find.text('3 changes could not be saved'), findsOne);
  });
}
