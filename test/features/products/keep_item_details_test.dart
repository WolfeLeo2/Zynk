import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/providers/profile_provider.dart';
import 'package:zynk/data/local/repository.dart';
import 'package:zynk/features/products/presentation/providers/add_product_controller.dart';

class _Repo extends Fake implements PowerSyncRepository {
  Product? saved;

  @override
  Future<void> updateProduct(
    Product product, {
    List<String>? targetBranchIds,
  }) async => saved = product;

  @override
  Future<void> createProduct(
    Product product, {
    List<String>? targetBranchIds,
  }) async => saved = product;

  @override
  Stream<List<Product>> watchProducts({String? branchId}) =>
      Stream.value(const []);

  @override
  Future<List<Branch>> getBranches(String tenantId) async => const [];
}

/// Everything the item form doesn't show.
final _fitting = Product(
  id: 'fitting',
  tenantId: 't',
  name: 'Tile fitting',
  basePrice: 500,
  description: 'Per square metre',
  taxCategory: 'exempt',
  isService: true,
  commissionType: 'fixed',
  commissionValue: 50,
  parentId: 'parent',
);

void main() {
  late _Repo repo;
  late ProviderContainer container;

  setUp(() {
    repo = _Repo();
    container = ProviderContainer(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        currentUserProfileProvider.overrideWith((ref) => const Stream.empty()),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<Product> save({String? id}) async {
    await container
        .read(addProductControllerProvider.notifier)
        .saveProduct(
          id: id,
          existing: _fitting,
          targetBranchIds: const [],
          name: 'Tile fitting',
          categoryId: null,
          itemGroupId: null,
          uomId: null,
          price: 600,
          costPrice: null,
          sku: '',
          barcode: '',
          imageFile: null,
        );
    expect(container.read(addProductControllerProvider).hasError, isFalse);
    return repo.saved!;
  }

  void expectKept(Product item) {
    expect(item.basePrice, 600);
    expect(item.description, 'Per square metre');
    expect(item.taxCategory, 'exempt');
    expect(item.isService, isTrue);
    expect(item.commissionType, 'fixed');
    expect(item.commissionValue, 50);
  }

  test('changing a price keeps what the form does not show', () async {
    final item = await save(id: 'fitting');
    expectKept(item);
    expect(item.id, 'fitting');
    expect(item.parentId, 'parent');
  });

  test('a copy keeps them too, as an item of its own', () async {
    final item = await save();
    expectKept(item);
    expect(item.id, isNot('fitting'));
    expect(item.parentId, isNull);
  });
}
