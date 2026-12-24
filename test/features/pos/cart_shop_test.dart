import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/features/pos/providers/cart_provider.dart';

final _shop = NotifierProvider<_Shop, String?>(_Shop.new);

class _Shop extends Notifier<String?> {
  @override
  String? build() => 'a';
  void signIn(String? shop) => state = shop;
}

void main() {
  late ProviderContainer container;
  setUp(() {
    container = ProviderContainer(
      overrides: [tenantIdProvider.overrideWith((ref) => ref.watch(_shop))],
    );
    addTearDown(container.dispose);
    container.listen(cartProvider, (_, _) {});
    container
        .read(cartProvider.notifier)
        .addItem(Product(id: 'p', tenantId: 'a', name: 'Cement'));
  });

  Future<void> signIn(String? shop) async {
    container.read(_shop.notifier).signIn(shop);
    await container.pump();
  }

  test('someone else in the shop can go on with the cart', () async {
    await signIn(null);
    await signIn('a');
    expect(container.read(cartProvider).items, hasLength(1));
  });

  test("another shop never sees the last shop's cart", () async {
    await signIn(null);
    await signIn('b');
    expect(container.read(cartProvider).isEmpty, isTrue);
  });
}
