import 'package:flutter_test/flutter_test.dart';
import 'package:zynk/core/models/customer_model.dart';
import 'package:zynk/core/models/sales_models.dart';
import 'package:zynk/core/services/sales_service.dart';
import 'package:zynk/data/local/repository.dart';
import 'package:zynk/features/pos/domain/pos_cart_item.dart';

/// A repository with stock and customers but no database.
class FakeSalesRepository extends Fake implements PowerSyncRepository {
  final stock = <String, num>{};
  final savedCustomers = <Customer>[];

  @override
  Future<num> getProductStockValue(String productId, String branchId) async =>
      stock[productId] ?? 100;

  @override
  Future<num?> getProductStockOrNull(String productId, String branchId) async =>
      stock[productId] ?? 100;

  @override
  Future<void> updateCustomer(Customer customer) async =>
      savedCustomers.add(customer);
}

/// Records what the invoice screens send.
class FakeSalesService extends Fake implements SalesService {
  final created = <List<PosCartItem>>[];
  final updated = <List<SaleItem>>[];

  @override
  Future<void> createPendingApprovalInvoiceLocal({
    required String tenantId,
    required String branchId,
    required String customerId,
    required List<PosCartItem> cartItems,
    String? salespersonId,
    String? notes,
    String? dueDate,
  }) async => created.add(cartItems);

  @override
  Future<Map<String, dynamic>> updateDraftInvoice({
    required String saleId,
    required String tenantId,
    required String customerId,
    required List<SaleItem> items,
    String? salespersonId,
    String? notes,
    String? dueDate,
  }) async {
    updated.add(items);
    return {};
  }

  /// What was done, as 'action reason'.
  final done = <String>[];

  @override
  Future<Map<String, dynamic>> unapproveSale(
    String saleId, {
    required String tenantId,
  }) async => _did('unapprove');

  @override
  Future<Map<String, dynamic>> rejectSale(
    String saleId, {
    required String tenantId,
    String? reason,
  }) async => _did('reject $reason');

  @override
  Future<Map<String, dynamic>> voidSale(
    String saleId, {
    required String tenantId,
    String? reason,
  }) async => _did('void $reason');

  @override
  Future<void> recordPayment({
    required String saleId,
    required String tenantId,
    required double amount,
    required String paymentMethod,
    String? referenceNumber,
    String? notes,
    bool allowOverpayment = false,
  }) async => _did('pay $amount');

  Map<String, dynamic> _did(String what) {
    done.add(what);
    return {};
  }
}
