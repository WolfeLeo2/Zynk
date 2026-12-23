import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/services/product_pricing_service.dart';

class PosCartItem {
  static final _pricing = ProductPricingService();

  final Product product;
  final ItemGroup? itemGroup;
  num quantity;
  String? overrideName;
  double? overridePrice;

  PosCartItem({
    required this.product,
    this.itemGroup,
    this.quantity = 1,
    this.overrideName,
    this.overridePrice,
  });

  String get effectiveName => overrideName ?? product.name;

  bool get isSqmBased {
    final unit =
        product.pricingUnit ?? itemGroup?.defaultPricingUnit ?? 'piece';
    return unit == 'sqm';
  }

  double get coveragePerBox {
    if (!isSqmBased) return 1.0;
    final cov = product.coveragePerBox ?? itemGroup?.defaultCoveragePerBox;
    if (cov != null && cov > 0) return cov;
    return 1.0;
  }

  /// Effective unit price charged: per box for sqm items, per piece otherwise.
  /// A manual per-line [overridePrice] (also per box / per piece) wins.
  double get effectivePrice =>
      overridePrice ?? _pricing.resolvePricePerBox(product, itemGroup);

  /// Per-sqm equivalent, for display only. The set price unless the box price
  /// was typed in, as a rounded box price divides back to 750.3.
  double get pricePerSqm => switch (overridePrice) {
    final typed? => typed / coveragePerBox,
    null => _pricing.resolvePricePerSqm(product, itemGroup),
  };

  double get totalSqm => isSqmBased ? quantity * coveragePerBox : 0.0;

  double get total => effectivePrice * quantity;
}
