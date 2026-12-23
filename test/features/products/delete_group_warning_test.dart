import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/features/products/presentation/item_groups_screen.dart';
import 'package:zynk/features/products/presentation/providers/product_providers.dart';

void main() {
  Product item(String id, {double? price}) => Product(
    id: id,
    tenantId: 't',
    name: id,
    basePrice: price,
    itemGroupId: 'g',
  );

  Future<void> openDelete(
    WidgetTester tester, {
    double? groupPrice = 750,
    required Stream<List<Product>> items,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          allItemGroupsProvider.overrideWith(
            (ref) => Stream.value([
              ItemGroup(
                id: 'g',
                tenantId: 't',
                name: 'Tiles',
                defaultSellingPrice: groupPrice,
              ),
            ]),
          ),
          allProductsProvider.overrideWith((ref) => Stream.value(const [])),
          productsByGroupProvider.overrideWith((ref, id) => items),
        ],
        child: const MaterialApp(home: ItemGroupsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Delete').last);
    await tester.pumpAndSettle();
    expect(find.text('Delete "Tiles"'), findsOne);
  }

  bool mayKeep(WidgetTester tester) => tester
      .widget<TextButton>(
        find.widgetWithText(TextButton, 'Delete group, keep items'),
      )
      .enabled;

  testWidgets('says which items will cost KES 0', (tester) async {
    await openDelete(
      tester,
      items: Stream.value([
        item('a'),
        item('b', price: 0),
        item('c', price: 9),
      ]),
    );
    expect(
      find.text(
        "2 items use this group's price. If you keep them, they will be at "
        'KES 0 until you give them a price.',
      ),
      findsOne,
    );
    // Only a warning.
    expect(mayKeep(tester), isTrue);
  });

  testWidgets('one item', (tester) async {
    await openDelete(tester, items: Stream.value([item('a')]));
    expect(
      find.text(
        "1 item uses this group's price. If you keep it, it will be at KES 0 "
        'until you give it a price.',
      ),
      findsOne,
    );
  });

  testWidgets('no warning when nothing changes', (tester) async {
    await openDelete(tester, items: Stream.value([item('a', price: 9)]));
    expect(find.textContaining('at KES 0'), findsNothing);
    expect(mayKeep(tester), isTrue);
  });

  testWidgets('a group without a price takes none away', (tester) async {
    await openDelete(
      tester,
      groupPrice: null,
      items: Stream.value([item('a')]),
    );
    expect(find.textContaining('at KES 0'), findsNothing);
  });

  testWidgets('waits for the items before they can be kept', (tester) async {
    await openDelete(tester, items: const Stream.empty());
    expect(mayKeep(tester), isFalse);
  });
}
