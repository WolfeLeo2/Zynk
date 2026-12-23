import 'dart:io';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/providers/profile_provider.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:uuid/uuid.dart';

part 'add_product_controller.g.dart';

@Riverpod(keepAlive: true)
class AddProductController extends _$AddProductController {
  @override
  // Keep alive to prevent disposal during async operations like save
  bool updateShouldNotify(AsyncValue<void> previous, AsyncValue<void> next) =>
      previous != next;

  @override
  FutureOr<void> build() {
    // No initial state implementation needed for now
  }

  Future<void> saveProduct({
    String? id, // For update mode
    Product? existing, // The item being edited or copied
    required List<String> targetBranchIds,
    required String name,
    String? existingImageUrl, // For update mode
    required String? categoryId,
    required String? itemGroupId,
    required String? uomId, // Added
    String? pricingUnit,
    double? coveragePerBox,

    double? price,
    double? costPrice, // Added
    double? weight,
    double? length,
    double? width,
    double? height,
    required String sku,
    required String barcode,
    required File? imageFile,
    int? initialStock, // Added for new products
    List<CompositeItemComponent>? components, // Added for composite items
    String? commissionType,
    double? commissionValue,
    String? parentId,
  }) async {
    state = const AsyncLoading();

    try {
      final repository = ref.read(repositoryProvider);
      final profile = ref.read(currentUserProfileProvider).value;
      final tenantId = profile?.tenantId ?? 'tenant_1';

      String? imageUrl = existingImageUrl;
      if (imageFile != null) {
        final bytes = await imageFile.readAsBytes();
        final fileExt = imageFile.path.split('.').last;
        final fileName = '${DateTime.now().millisecondsSinceEpoch}.$fileExt';
        final path = 'products/$tenantId/$fileName';

        await Supabase.instance.client.storage
            .from('product-images')
            .uploadBinary(
              path,
              bytes,
              fileOptions: const FileOptions(
                contentType: 'image/jpeg',
              ), // Adjust based on ext if needed
            );

        imageUrl = Supabase.instance.client.storage
            .from('product-images')
            .getPublicUrl(path);
      }

      if (id != null) {
        final updatedProduct = Product(
          id: id,
          tenantId: tenantId,
          branchId: null,
          itemGroupId: itemGroupId,
          categoryId: categoryId,
          uomId: uomId, // Added
          name: name,
          sku: sku.isNotEmpty ? sku : null,
          barcode: barcode.isNotEmpty ? barcode : null,
          description: existing?.description,
          imageUrl: imageUrl,
          basePrice: price,
          costPrice: costPrice,
          weight: weight,
          length: length,
          width: width,
          height: height,
          pricingUnit: pricingUnit,
          coveragePerBox: coveragePerBox,
          taxCategory: existing?.taxCategory ?? 'standard',
          isService: existing?.isService ?? false,
          commissionType: commissionType ?? existing?.commissionType,
          commissionValue: commissionValue ?? existing?.commissionValue,
          parentId: parentId ?? existing?.parentId,
          createdAt: DateTime.now(), // Will be ignored by DB
          updatedAt: DateTime.now(),
        );
        await repository.updateProduct(updatedProduct);
      } else {
        // Products are a shared, tenant-wide catalog — guard against
        // recreating one that already exists under the same name (the usual
        // cause: a staffer couldn't find an existing product in a branch's
        // filtered view and used Add Product instead of the existing entry).
        final products = await repository.watchProducts().first;
        final normalizedName = name.trim().toLowerCase();
        final duplicate = products
            .where((p) => p.name.trim().toLowerCase() == normalizedName)
            .firstOrNull;
        if (duplicate != null) {
          throw Exception(
            'A product named "$name" already exists. Edit it instead of creating a duplicate.',
          );
        }

        final newProductId = const Uuid().v4();
        final newProduct = Product(
          id: newProductId,
          tenantId: tenantId,
          branchId: null,
          itemGroupId: itemGroupId,
          categoryId: categoryId,
          uomId: uomId, // Added
          name: name,
          sku: sku.isNotEmpty ? sku : null,
          barcode: barcode.isNotEmpty ? barcode : null,
          description: existing?.description,
          imageUrl: imageUrl,
          basePrice: price,
          costPrice: costPrice, // Added
          weight: weight,
          length: length,
          width: width,
          height: height,
          pricingUnit: pricingUnit,
          coveragePerBox: coveragePerBox,
          taxCategory: existing?.taxCategory ?? 'standard',
          isService: existing?.isService ?? false,
          commissionType: commissionType ?? existing?.commissionType,
          commissionValue: commissionValue ?? existing?.commissionValue,
          parentId: parentId,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        if (components != null && components.isNotEmpty) {
          await repository.createCompositeProduct(newProduct, components);
        } else {
          // Products are global, but createProduct still needs every branch
          // id to seed a zero stock row per branch (see its doc comment) —
          // without that seed row, the first Inventory Adjustment for this
          // product silently no-ops instead of creating real stock. CSV
          // import already does this; Add Product previously didn't.
          final branches = await repository.getBranches(tenantId);
          final allBranchIds = branches
              .map((b) => b.id)
              .where((id) => id != 'all')
              .toList();
          await repository.createProduct(
            newProduct,
            targetBranchIds: allBranchIds,
          );
        }

        // Initial stock quantity is not set at creation time (starts at 0 for
        // every branch) — use Inventory Adjustments to add real stock.
      }

      state = const AsyncData(null);
    } catch (e, st) {
      state = AsyncError(e, st);
    }
  }
}
