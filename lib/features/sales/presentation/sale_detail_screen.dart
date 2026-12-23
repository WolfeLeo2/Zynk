import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/widgets.dart' as pw;
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:printing/printing.dart';
import 'package:zynk/core/models/sales_models.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/models/user_role.dart';
import 'package:zynk/core/providers/app_providers.dart';
import 'package:zynk/core/providers/user_provider.dart';
import 'package:zynk/core/theme/app_tokens.dart';
import 'package:zynk/features/customers/providers/customer_providers.dart';
import 'package:zynk/features/products/presentation/providers/product_providers.dart';
import 'package:zynk/features/pos/domain/pos_cart_item.dart';
import 'package:zynk/features/sales/presentation/printing/invoice_image_export.dart';
import 'package:zynk/features/sales/presentation/printing/invoice_template.dart';
import 'package:zynk/features/sales/presentation/printing/receipt_template.dart';
import 'package:zynk/features/sales/presentation/printing/delivery_note_template.dart';
import 'package:zynk/features/sales/providers/sales_providers.dart';
import 'package:shimmer/shimmer.dart';
import 'package:zynk/core/utils/currency.dart';
import 'package:zynk/core/utils/responsive_modal.dart';
import 'package:zynk/core/utils/quantity.dart';
import 'package:zynk/shared/widgets/app_bottom_sheet.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Providers
// ─────────────────────────────────────────────────────────────────────────────

final _saleActionLoadingNotifier =
    NotifierProvider<_SaleActionLoadingNotifier, String?>(
      _SaleActionLoadingNotifier.new,
    );

class _SaleActionLoadingNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? action) => state = action;
}

/// Asks why. Null when the person changes their mind.
Future<String?> _askReason(
  BuildContext context, {
  required String title,
  required String body,
  required String button,
}) {
  var reason = '';
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(body),
              const SizedBox(height: 16),
              TextField(
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Reason'),
                onChanged: (text) => setState(() => reason = text.trim()),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: reason.isEmpty
                ? null
                : () => Navigator.pop(context, reason),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(button),
          ),
        ],
      ),
    ),
  );
}

class _PrintablePayload {
  final pw.Document document;
  final String fileName;

  const _PrintablePayload({required this.document, required this.fileName});
}

/// Zoho-inspired sale detail screen with sections for items, payments,
/// timeline, and action buttons (approve / void / record payment / credit note).
class SaleDetailScreen extends ConsumerWidget {
  final String saleId;
  const SaleDetailScreen({super.key, required this.saleId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saleAsync = ref.watch(saleDetailProvider(saleId));
    // These are watched to keep the providers alive and warmed up for async actions like cloning
    // ignore: unused_local_variable
    final productsAsync = ref.watch(allProductsProvider);
    // ignore: unused_local_variable
    final itemsAsync = ref.watch(saleItemsProvider(saleId));

    final canApprove = ref.watch(
      hasPermissionProvider(Permission.approveInvoices),
    );
    final canEdit = ref.watch(hasPermissionProvider(Permission.editSales));
    final canDelete = ref.watch(hasPermissionProvider(Permission.deleteSales));
    final canPay = ref.watch(hasPermissionProvider(Permission.recordPayments));
    final canVoid = ref.watch(hasPermissionProvider(Permission.voidSales));
    final canCreateInvoices = ref.watch(
      hasPermissionProvider(Permission.createInvoices),
    );

    // Dual-approval eligibility is derived in a provider (authz, not UI).
    final eligibility = ref.watch(saleApprovalEligibilityProvider(saleId));
    final canSubmitApproval = eligibility.canSubmitApproval;
    final hasCurrentUserApproved = eligibility.hasCurrentUserApproved;

    return saleAsync.when(
      data: (sale) {
        if (sale == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Invoice')),
            body: const Center(child: Text('Sale not found')),
          );
        }
        return Scaffold(
          appBar: AppBar(
            title: Text(
              sale.saleType == 'pos_sale'
                  ? sale.invoiceNumber ?? ""
                  : sale.invoiceNumber ?? "",
            ),
            actions: [
              PopupMenuButton<String>(
                icon: const PhosphorIcon(
                  PhosphorIconsRegular.printer,
                  size: 22,
                ),
                tooltip: 'Print',
                onSelected: (value) {
                  _handlePrint(context, ref, sale, documentType: value);
                },
                itemBuilder: (_) => [
                  if (sale.saleType != 'pos_sale') ...[
                    const PopupMenuItem(
                      value: 'print_invoice',
                      child: Text('Print Invoice'),
                    ),
                    const PopupMenuItem(
                      value: 'print_delivery_note',
                      child: Text('Print Delivery Note'),
                    ),
                  ],
                  const PopupMenuItem(
                    value: 'print_receipt',
                    child: Text('Print Receipt'),
                  ),
                ],
              ),
              IconButton(
                icon: const PhosphorIcon(
                  PhosphorIconsRegular.imageSquare,
                  size: 22,
                ),
                tooltip: 'Save as Image',
                onPressed: () => _handleSaveAsImage(context, ref, sale),
              ),
              Builder(
                builder: (ctx) {
                  final items = <PopupMenuEntry<String>>[
                    if (sale.status == InvoiceStatus.pendingApproval && canEdit)
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text('Edit Invoice'),
                      ),
                    if (sale.status == InvoiceStatus.approved &&
                        canApprove &&
                        canEdit)
                      const PopupMenuItem(
                        value: 'edit_approved',
                        child: Text('Edit Approved Invoice'),
                      ),
                    if (canCreateInvoices && sale.saleType != 'pos_sale')
                      const PopupMenuItem(
                        value: 'clone_invoice',
                        child: Text('Clone Invoice'),
                      ),
                    if (sale.status == InvoiceStatus.pendingApproval &&
                        canSubmitApproval)
                      const PopupMenuItem(
                        value: 'approve',
                        child: Text('Approve'),
                      ),
                    if (sale.status == InvoiceStatus.pendingApproval &&
                        canApprove)
                      const PopupMenuItem(
                        value: 'final_approve',
                        child: Text('Final Approve (Fast-Track)'),
                      ),
                    if (sale.status == InvoiceStatus.pendingApproval &&
                        sale.amountPaid <= 0 &&
                        canSubmitApproval)
                      const PopupMenuItem(
                        value: 'reject',
                        child: Text('Reject'),
                      ),
                    if (sale.status == InvoiceStatus.approved && canApprove)
                      const PopupMenuItem(
                        value: 'unapprove',
                        child: Text('Unapprove Invoice'),
                      ),
                    if (sale.canBeVoided && canVoid)
                      const PopupMenuItem(
                        value: 'void',
                        child: Text('Void Sale'),
                      ),
                    if (sale.canBeReleased && (canApprove || canPay))
                      const PopupMenuItem(
                        value: 'fulfill',
                        child: Text('Release Goods'),
                      ),
                    if (canDelete && sale.amountPaid <= 0)
                      const PopupMenuItem(
                        value: 'delete_sale',
                        child: Text(
                          'Delete Invoice',
                          style: TextStyle(color: Colors.red),
                        ),
                      ),
                  ];

                  if (items.isEmpty) {
                    return const SizedBox.shrink();
                  }

                  return PopupMenuButton<String>(
                    onSelected: (action) =>
                        _handleAction(context, ref, sale, action),
                    itemBuilder: (_) => items,
                  );
                },
              ),
            ],
          ),
          body: ListView(
            padding: EdgeInsets.zero,
            children: [
              // ── Status Hero (edge-to-edge, no padding) ──
              _StatusHero(sale: sale),
              const SizedBox(height: 20),

              // ── Details Section ──
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _DetailsSection(sale: sale),
              ),
              const SizedBox(height: 20),

              // ── Approval Timeline ──
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SectionTitle(title: 'Approval Timeline'),
                    const SizedBox(height: 8),
                    _ApprovalTimeline(sale: sale),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // ── Items Section ──
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SectionTitle(title: 'Items'),
                    const SizedBox(height: 8),
                    _ItemsList(saleId: sale.id),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // ── Totals ──
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _TotalsCard(sale: sale),
              ),
              const SizedBox(height: 20),

              // ── Transaction History ──
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SectionTitle(title: 'Transaction History'),
                    const SizedBox(height: 8),
                    _PaymentsList(saleId: sale.id),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // ── Credit Notes ──
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SectionTitle(title: 'Credit Notes'),
                    const SizedBox(height: 8),
                    _CreditNotesList(saleId: sale.id),
                  ],
                ),
              ),
              const SizedBox(height: 100),
            ],
          ),

          // ── Bottom Action Buttons ──
          bottomNavigationBar: _buildBottomActions(
            context,
            ref,
            sale,
            canApprove,
            canPay,
            canSubmitApproval,
            hasCurrentUserApproved,
          ),
        );
      },
      loading: () => _SaleDetailSkeleton(),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('Error: $e')),
      ),
    );
  }

  Widget? _buildBottomActions(
    BuildContext context,
    WidgetRef ref,
    Sale sale,
    bool canApprove,
    bool canPay,
    bool canSubmitApproval,
    bool hasCurrentUserApproved,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final actions = <Widget>[];
    final canCreditNote = ref.watch(
      hasPermissionProvider(Permission.issueCreditNotes),
    );
    final loadingAction = ref.watch(_saleActionLoadingNotifier);

    // Approve button (for pending approval invoices)
    if (sale.status == InvoiceStatus.pendingApproval && canSubmitApproval) {
      final isLoading = loadingAction == 'approve';
      actions.add(
        Expanded(
          child: FilledButton.icon(
            onPressed: canSubmitApproval && !isLoading
                ? () => _handleAction(context, ref, sale, 'approve')
                : null,
            icon: isLoading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        canSubmitApproval ? cs.onPrimary : cs.onSurfaceVariant,
                      ),
                    ),
                  )
                : const PhosphorIcon(PhosphorIconsBold.checkCircle, size: 18),
            label: isLoading
                ? const Text('Approving...')
                : Text(
                    hasCurrentUserApproved
                        ? 'Already Approved'
                        : (!canSubmitApproval && canApprove
                              ? 'Slot Filled'
                              : 'Approve (${sale.approvalCount}/${sale.requiredApprovals})'),
                  ),
            style: FilledButton.styleFrom(
              backgroundColor: canSubmitApproval && !isLoading
                  ? cs.primary
                  : cs.surfaceContainerHighest,
              foregroundColor: canSubmitApproval && !isLoading
                  ? cs.onPrimary
                  : cs.onSurfaceVariant,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      );
    }

    if (sale.canAcceptPayment && canPay) {
      actions.add(
        Expanded(
          child: FilledButton.icon(
            onPressed: () => _showRecordPayment(context, ref, sale),
            icon: const PhosphorIcon(PhosphorIconsBold.money, size: 18),
            label: const Text('Record Payment'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      );
    }

    if (sale.isOperationallyCompleted && canCreditNote) {
      actions.add(
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _showCreateCreditNote(context, ref, sale),
            icon: const PhosphorIcon(
              PhosphorIconsRegular.arrowUUpLeft,
              size: 18,
            ),
            label: const Text('Credit Note'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      );
    }

    if (actions.isEmpty) return null;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(
          top: BorderSide(color: cs.outline.withValues(alpha: 0.15)),
        ),
      ),
      child: Row(
        children: actions.expand((w) => [w, const SizedBox(width: 12)]).toList()
          ..removeLast(),
      ),
    );
  }

  Future<void> _handlePrint(
    BuildContext context,
    WidgetRef ref,
    Sale sale, {
    required String documentType,
  }) async {
    final payload = await _preparePrintablePayload(
      context,
      ref,
      sale,
      documentType: documentType,
    );
    if (payload == null) {
      return;
    }

    await Printing.layoutPdf(
      onLayout: (_) => payload.document.save(),
      name: payload.fileName,
    );
  }

  Future<void> _handleSaveAsImage(
    BuildContext context,
    WidgetRef ref,
    Sale sale,
  ) async {
    final payload = await _preparePrintablePayload(
      context,
      ref,
      sale,
      documentType: sale.saleType == 'pos_sale'
          ? 'print_receipt'
          : 'print_invoice',
    );
    if (payload == null) {
      return;
    }

    try {
      final imagePath = await InvoiceImageExport.saveFirstPageAsPng(
        document: payload.document,
        fileName: payload.fileName,
        share: true,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Saved image: $imagePath')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to save image: $e')));
      }
    }
  }

  Future<_PrintablePayload?> _preparePrintablePayload(
    BuildContext context,
    WidgetRef ref,
    Sale sale, {
    required String documentType,
  }) async {
    final itemsAsync = ref.read(saleItemsProvider(sale.id));
    final paymentsAsync = ref.read(salePaymentsProvider(sale.id));
    final tenantAsync = ref.read(currentTenantProvider);
    final customersAsync = ref.read(allCustomersProvider);
    final salespersonNames = ref.read(salespersonNamesProvider);

    final items = itemsAsync.value ?? [];
    final payments = paymentsAsync.value ?? [];
    final tenant = tenantAsync.value;

    if (tenant == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Business info not loaded yet')),
        );
      }
      return null;
    }

    String? customerName;
    String? customerAddress;
    String? customerPhone;
    if (sale.customerId != null && customersAsync.hasValue) {
      try {
        final customer = customersAsync.value!.firstWhere(
          (c) => c.id == sale.customerId,
        );
        customerName = customer.name;
        customerAddress = null;
        customerPhone = customer.phone;
      } catch (_) {}
    }

    final salespersonName = sale.salespersonId != null
        ? salespersonNames[sale.salespersonId]
        : null;

    Branch? branch;
    final branchesAsync = ref.read(branchesProvider);
    if (branchesAsync.hasValue) {
      try {
        branch = branchesAsync.value!.firstWhere((b) => b.id == sale.branchId);
      } catch (_) {}
    }

    pw.MemoryImage? logoImage;
    if (tenant.logoUrl != null && tenant.logoUrl!.isNotEmpty) {
      try {
        final response = await http.get(Uri.parse(tenant.logoUrl!));
        if (response.statusCode == 200) {
          logoImage = pw.MemoryImage(response.bodyBytes);
        }
      } catch (e) {
        debugPrint('Failed to load logo for PDF: $e');
      }
    }

    final pw.Document document;
    if (documentType == 'print_delivery_note') {
      document = DeliveryNoteTemplate.generate(
        sale: sale,
        items: items,
        tenant: tenant,
        branch: branch,
        customerName: customerName,
        customerAddress: customerAddress,
        customerPhone: customerPhone,
        salespersonName: salespersonName,
        logoImage: logoImage,
      );
    } else if (documentType == 'print_receipt' || sale.saleType == 'pos_sale') {
      document = ReceiptTemplate.generate(
        sale: sale,
        items: items,
        tenant: tenant,
        branch: branch,
        customerName: customerName,
        salespersonName: salespersonName,
        logoImage: logoImage,
      );
    } else {
      document = InvoiceTemplate.generate(
        sale: sale,
        items: items,
        payments: payments,
        tenant: tenant,
        branch: branch,
        customerName: customerName,
        customerAddress: customerAddress,
        customerPhone: customerPhone,
        salespersonName: salespersonName,
        logoImage: logoImage,
      );
    }

    final fileName = documentType == 'print_delivery_note'
        ? 'delivery_note_${sale.invoiceNumber ?? 'draft'}'
        : documentType == 'print_receipt' || sale.saleType == 'pos_sale'
        ? 'receipt_${sale.invoiceNumber ?? 'draft'}'
        : 'invoice_${sale.invoiceNumber ?? 'draft'}';

    return _PrintablePayload(document: document, fileName: fileName);
  }

  void _handleAction(
    BuildContext context,
    WidgetRef ref,
    Sale sale,
    String action,
  ) async {
    final service = ref.read(salesServiceProvider);
    ref.read(_saleActionLoadingNotifier.notifier).set(action);
    try {
      switch (action) {
        case 'edit':
          if (context.mounted) {
            context.push('/sales/${sale.id}/edit');
          }
          return;
        case 'edit_approved':
          // Unapprove first (reverses stock), then navigate to edit
          final confirmedEdit = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Edit Approved Invoice?'),
              content: const Text(
                'This will revert the invoice to Pending Approval. Payments stay on it. Released goods go back in stock, and need releasing again. You will need to re-approve after editing.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Unapprove & Edit'),
                ),
              ],
            ),
          );
          if (confirmedEdit == true) {
            await service.unapproveSale(sale.id, tenantId: sale.tenantId);
            ref.invalidate(saleDetailProvider(sale.id));
            ref.invalidate(saleApprovalsProvider(sale.id));
            ref.invalidate(salePaymentsProvider(sale.id));
            if (context.mounted) {
              context.push(
                '/sales/${sale.id}/edit',
                extra: {'wasApproved': true},
              );
            }
          }
          return;
        case 'clone_invoice':
          // These are autoDispose stream providers. Awaiting `.future` off a
          // bare `read` gives them no listener, so one that nothing else on
          // this screen watches (item groups) gets disposed mid-load and
          // throws "disposed during loading state". Hold a subscription for
          // the duration of the read.
          final keepAlive = [
            ref.listenManual(saleItemsProvider(sale.id), (_, _) {}),
            ref.listenManual(allProductsProvider, (_, _) {}),
            ref.listenManual(allItemGroupsProvider, (_, _) {}),
          ];
          try {
            // Ensure all data is loaded before proceeding
            final items = await ref.read(saleItemsProvider(sale.id).future);
            final allProducts = await ref.read(allProductsProvider.future);
            final allCustomers = await ref.read(allCustomersProvider.future);
            final allItemGroups = await ref.read(allItemGroupsProvider.future);

            final customer = allCustomers.firstWhere(
              (c) => c.id == sale.customerId,
              orElse: () => throw Exception('Customer not found for cloning'),
            );

            final cartItems = items.map((item) {
              final product = allProducts
                  .where((p) => p.id == item.productId)
                  .firstOrNull;

              if (product == null) {
                throw Exception(
                  'Product "${item.productName ?? 'Unknown'}" no longer exists in inventory',
                );
              }

              final itemGroup = product.itemGroupId != null
                  ? allItemGroups
                        .where((g) => g.id == product.itemGroupId)
                        .firstOrNull
                  : null;

              // Stored unit_price and quantity are already per-box; the
              // override is the effective per-box / per-piece price directly.
              return PosCartItem(
                product: product,
                itemGroup: itemGroup,
                quantity: item.quantity,
                overrideName: item.productName,
                overridePrice: item.unitPrice,
              );
            }).toList();

            if (context.mounted) {
              context.push(
                '/sales/create-invoice',
                extra: {
                  'cartItems': cartItems,
                  'customer': customer,
                  'salespersonId': sale.salespersonId,
                  'branchId': sale.branchId,
                },
              );
            }
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Failed to clone: ${e.toString().replaceAll('Exception: ', '')}',
                  ),
                  backgroundColor: Theme.of(context).colorScheme.error,
                ),
              );
            }
          } finally {
            for (final sub in keepAlive) {
              sub.close();
            }
          }
          return;
        case 'submit_for_approval':
          await service.submitForApproval(sale.id, tenantId: sale.tenantId);
          ref.invalidate(saleDetailProvider(sale.id));
          break;
        case 'approve':
          await service.approveSale(sale.id, tenantId: sale.tenantId);
          ref.invalidate(saleDetailProvider(sale.id));
          ref.invalidate(saleApprovalsProvider(sale.id));
          if (context.mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Invoice approved')));
          }
          break;

        case 'final_approve':
          final confirmedFinal = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Final Approve?'),
              content: const Text(
                'This will immediately approve the invoice, bypassing the normal dual-approval requirement. This action is recorded in the audit trail.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Final Approve'),
                ),
              ],
            ),
          );
          if (confirmedFinal == true) {
            await service.finalApproveSale(sale.id, tenantId: sale.tenantId);
            ref.invalidate(saleDetailProvider(sale.id));
            ref.invalidate(saleApprovalsProvider(sale.id));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Invoice fast-track approved ✓')),
              );
            }
          }
          break;

        case 'unapprove':
          final confirmedUnapprove = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Unapprove Invoice?'),
              content: const Text(
                'This will revert the invoice to Pending Approval. Payments stay on it. Released goods go back in stock, and need releasing again.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: const Text('Unapprove'),
                ),
              ],
            ),
          );
          if (confirmedUnapprove == true) {
            await service.unapproveSale(sale.id, tenantId: sale.tenantId);
            ref.invalidate(saleDetailProvider(sale.id));
            ref.invalidate(saleApprovalsProvider(sale.id));
            ref.invalidate(salePaymentsProvider(sale.id));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Invoice reverted to Pending Approval'),
                ),
              );
            }
          }
          break;

        case 'reject':
          final reason = await _askReason(
            context,
            title: 'Reject Invoice?',
            body: 'The invoice is marked as rejected. This cannot be undone.',
            button: 'Reject',
          );
          if (reason == null) return;
          await service.rejectSale(
            sale.id,
            tenantId: sale.tenantId,
            reason: reason,
          );
          ref.invalidate(saleDetailProvider(sale.id));
          if (context.mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Invoice rejected')));
          }
          break;
        case 'fulfill':
          await service.fulfillSale(sale.id, tenantId: sale.tenantId);
          ref.invalidate(saleDetailProvider(sale.id));
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Goods released and stock adjusted'),
              ),
            );
          }
          break;
        case 'void':
          final reason = await _askReason(
            context,
            title: 'Void Sale?',
            body:
                'This will reverse stock and void the invoice. This action cannot be undone.',
            button: 'Void',
          );
          if (reason == null) return;
          await service.voidSale(
            sale.id,
            tenantId: sale.tenantId,
            reason: reason,
          );
          ref.invalidate(saleDetailProvider(sale.id));
          if (context.mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Invoice voided')));
          }
          break;
        case 'delete_sale':
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Delete Invoice?'),
              content: const Text(
                'This will permanently delete the invoice and put released goods back in stock. This action cannot be undone.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  style: FilledButton.styleFrom(backgroundColor: Colors.red),
                  child: const Text('Delete'),
                ),
              ],
            ),
          );
          if (confirmed == true) {
            await service.deleteSale(saleId: sale.id, tenantId: sale.tenantId);
            ref.invalidate(saleDetailProvider(sale.id));
            if (context.mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('Invoice deleted')));
              Navigator.pop(context);
            }
          }
          break;
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      ref.read(_saleActionLoadingNotifier.notifier).set(null);
    }
  }

  void _showRecordPayment(BuildContext context, WidgetRef ref, Sale sale) {
    showResponsiveModal(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _RecordPaymentSheet(sale: sale),
    );
  }

  void _showCreateCreditNote(BuildContext context, WidgetRef ref, Sale sale) {
    showResponsiveModal(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CreateCreditNoteSheet(saleId: sale.id),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// STATUS HERO  (Banking-style, edge-to-edge)
// ─────────────────────────────────────────────────────────────────────────────

class _StatusHero extends ConsumerWidget {
  final Sale sale;
  const _StatusHero({required this.sale});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final statusColor = _colorForStatus(sale.status);

    // Resolve branch name
    final branchName = ref
        .watch(branchesProvider)
        .value
        ?.where((b) => b.id == sale.branchId)
        .firstOrNull
        ?.name;

    // Overdue detection
    final now = DateTime.now();
    final isOverdue =
        sale.dueDate != null &&
        sale.dueDate!.isBefore(now) &&
        sale.paymentStatus != PaymentStatus.paid &&
        sale.status != InvoiceStatus.voided &&
        sale.status != InvoiceStatus.rejected;
    final daysOverdue = sale.dueDate != null
        ? now.difference(sale.dueDate!).inDays
        : 0;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            statusColor.withValues(alpha: 0.22),
            statusColor.withValues(alpha: 0.06),
            cs.surface.withValues(alpha: 0.0),
          ],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.6, 1.0],
        ),
        borderRadius: const BorderRadius.only(
          bottomLeft: Radius.circular(28),
          bottomRight: Radius.circular(28),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // ── Top metadata row ──────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Row(
              children: [
                // Invoice type label + number
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sale.saleType == 'pos_sale' ? 'POS RECEIPT' : 'INVOICE',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                        letterSpacing: 1.2,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (sale.invoiceNumber != null)
                      Text(
                        sale.invoiceNumber!,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.85),
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                          letterSpacing: 0.5,
                        ),
                      ),
                  ],
                ),
                const Spacer(),
                // Branch chip
                if (branchName != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: cs.outline.withValues(alpha: 0.35),
                      ),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        PhosphorIcon(
                          PhosphorIconsRegular.buildings,
                          size: 11,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          branchName,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // ── Giant centered amount ─────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              CurrencyHelper.format(sale.grandTotal),
              style: theme.textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: cs.onSurface,
                letterSpacing: -1,
              ),
              textAlign: TextAlign.center,
            ),
          ),

          const SizedBox(height: 12),

          // ── Status pill ──────────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: statusColor.withValues(alpha: 0.4),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(
                  _iconForStatus(sale.status),
                  size: 14,
                  color: statusColor,
                ),
                const SizedBox(width: 6),
                Text(
                  sale.status.displayName,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: statusColor,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.3,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // ── Divider ──────────────────────────────────────────────────────
          Divider(
            height: 1,
            indent: 20,
            endIndent: 20,
            color: cs.outline.withValues(alpha: 0.15),
          ),

          const SizedBox(height: 16),

          // ── 3-column stat row (Total / Paid / Due) ───────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: IntrinsicHeight(
              child: Row(
                children: [
                  _StatColumn(
                    label: 'Total',
                    value: CurrencyHelper.format(sale.grandTotal),
                    theme: theme,
                    cs: cs,
                  ),
                  VerticalDivider(
                    width: 1,
                    color: cs.outline.withValues(alpha: 0.2),
                  ),
                  _StatColumn(
                    label: 'Paid',
                    value: CurrencyHelper.format(sale.amountPaid),
                    theme: theme,
                    cs: cs,
                    valueColor: sale.amountPaid > 0 ? Colors.green : null,
                  ),
                  VerticalDivider(
                    width: 1,
                    color: cs.outline.withValues(alpha: 0.2),
                  ),
                  _StatColumn(
                    label: 'Due',
                    value: CurrencyHelper.format(sale.remainingBalance),
                    theme: theme,
                    cs: cs,
                    valueColor:
                        sale.remainingBalance > 0
                        ? (isOverdue ? Colors.red : const Color(0xFFFFA726))
                        : Colors.green,
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          // ── Divider ──────────────────────────────────────────────────────
          Divider(
            height: 1,
            indent: 20,
            endIndent: 20,
            color: cs.outline.withValues(alpha: 0.15),
          ),

          const SizedBox(height: 16),

          // ── Lifecycle stepper ────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _LifecycleStepper(sale: sale, statusColor: statusColor),
          ),

          const SizedBox(height: 16),

          // ── Bottom row: badges + date ────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Row(
              children: [
                // Fulfillment badge
                _StatusChip(
                  label: sale.fulfillmentStatus.displayName,
                  color:
                      sale.fulfillmentStatus == FulfillmentStatus.released
                      ? Colors.green
                      : cs.onSurfaceVariant.withValues(alpha: 0.6),
                ),
                const SizedBox(width: 6),
                // Payment badge
                _StatusChip(
                  label: sale.paymentStatus.displayName,
                  color: _paymentBadgeColorStatic(sale),
                ),
                // Overdue badge
                if (isOverdue) ...[
                  const SizedBox(width: 6),
                  _StatusChip(
                    label: daysOverdue > 0
                        ? '$daysOverdue d overdue'
                        : 'Overdue today',
                    color: Colors.red,
                    icon: PhosphorIconsFill.warning,
                  ),
                ],
                const Spacer(),
                // Date
                Text(
                  _formatFull(sale.createdAt),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color _paymentBadgeColorStatic(Sale sale) {
    switch (sale.paymentStatus) {
      case PaymentStatus.paid:
        return Colors.green;
      case PaymentStatus.partiallyPaid:
        return const Color(0xFFFFA726);
      case PaymentStatus.unpaid:
        return Colors.red;
    }
  }
}

// ── Stat column helper ────────────────────────────────────────────────────────

class _StatColumn extends StatelessWidget {
  final String label;
  final String value;
  final ThemeData theme;
  final ColorScheme cs;
  final Color? valueColor;

  const _StatColumn({
    required this.label,
    required this.value,
    required this.theme,
    required this.cs,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant.withValues(alpha: 0.7),
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: valueColor ?? cs.onSurface,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

// ── Status chip helper ────────────────────────────────────────────────────────

class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;
  final PhosphorIconData? icon;

  const _StatusChip({required this.label, required this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            PhosphorIcon(icon!, size: 10, color: color),
            const SizedBox(width: 3),
          ],
          Text(
            label.toUpperCase(),
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.4,
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Lifecycle stepper ─────────────────────────────────────────────────────────

class _LifecycleStepper extends StatelessWidget {
  final Sale sale;
  final Color statusColor;

  const _LifecycleStepper({
    required this.sale,
    required this.statusColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    // Steps: (label, isDone, isActive)
    final isPending = sale.status == InvoiceStatus.pendingApproval;
    final isApproved =
        sale.status == InvoiceStatus.approved ||
        sale.status == InvoiceStatus.completed;
    final isReleased = sale.fulfillmentStatus == FulfillmentStatus.released;
    final isPaid = sale.paymentStatus == PaymentStatus.paid;
    final isVoided = sale.status == InvoiceStatus.voided;
    final isRejected = sale.status == InvoiceStatus.rejected;

    // Build step list
    final steps = [
      _Step(
        label: 'Submitted',
        isDone: true, // always done — invoice exists
        isActive: isPending && !isVoided && !isRejected,
      ),
      _Step(
        label: isRejected ? 'Rejected' : (isVoided ? 'Voided' : 'Approved'),
        isDone: isApproved || isPaid || isRejected || isVoided,
        isActive: isApproved && !isReleased && !isPaid,
        isError: isRejected || isVoided,
      ),
      _Step(
        label: 'Released',
        isDone: isReleased,
        isActive: isApproved && isReleased && !isPaid,
        isSkipped: isRejected || isVoided,
      ),
      _Step(
        label: 'Paid',
        isDone: isPaid,
        isActive: isPaid,
        isSkipped: isRejected || isVoided,
      ),
    ];

    return Row(
      children: steps.asMap().entries.map((entry) {
        final i = entry.key;
        final step = entry.value;
        final isFirst = i == 0;
        final isLast = i == steps.length - 1;

        final nodeColor = step.isError
            ? Colors.red
            : step.isDone
            ? statusColor
            : step.isSkipped
            ? cs.outline.withValues(alpha: 0.3)
            : cs.outline.withValues(alpha: 0.4);

        return Expanded(
          child: Column(
            children: [
              Row(
                children: [
                  // Left line
                  Expanded(
                    child: Container(
                      height: 2,
                      color: isFirst
                          ? Colors.transparent
                          : (steps[i - 1].isDone && step.isDone
                              ? statusColor.withValues(alpha: 0.6)
                              : cs.outline.withValues(alpha: 0.2)),
                    ),
                  ),
                  // Node
                  Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: step.isDone || step.isError
                          ? nodeColor
                          : nodeColor.withValues(alpha: 0.15),
                      border: Border.all(
                        color: nodeColor,
                        width: step.isActive ? 2 : 1.5,
                      ),
                    ),
                    child: Center(
                      child: step.isDone
                          ? PhosphorIcon(
                              step.isError
                                  ? PhosphorIconsBold.x
                                  : PhosphorIconsBold.check,
                              size: 10,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ),
                  // Right line
                  Expanded(
                    child: Container(
                      height: 2,
                      color: isLast
                          ? Colors.transparent
                          : (step.isDone && steps[i + 1].isDone
                              ? statusColor.withValues(alpha: 0.6)
                              : cs.outline.withValues(alpha: 0.2)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              // Label
              Text(
                step.label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: step.isDone
                      ? (step.isError ? Colors.red : statusColor)
                      : cs.onSurfaceVariant.withValues(alpha: 0.5),
                  fontWeight:
                      step.isActive ? FontWeight.bold : FontWeight.normal,
                  fontSize: 9.5,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _Step {
  final String label;
  final bool isDone;
  final bool isActive;
  final bool isError;
  final bool isSkipped;

  const _Step({
    required this.label,
    required this.isDone,
    required this.isActive,
    this.isError = false,
    this.isSkipped = false,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// ITEMS LIST
// ─────────────────────────────────────────────────────────────────────────────

class _ItemsList extends ConsumerWidget {
  final String saleId;
  const _ItemsList({required this.saleId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final itemsAsync = ref.watch(saleItemsProvider(saleId));
    final products = ref.watch(allProductsProvider).value ?? [];

    return itemsAsync.when(
      data: (items) {
        if (items.isEmpty) {
          return _emptyHint(theme, 'No items');
        }
        return Container(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14)),
          child: Column(
            children: items.asMap().entries.map((e) {
              final i = e.key;
              final item = e.value;

              // Resolve product & item group to check sqm details
              final product = products
                  .where((p) => p.id == item.productId)
                  .firstOrNull;
              final itemGroup = (product != null && product.itemGroupId != null)
                  ? ref.watch(itemGroupProvider(product.itemGroupId!)).value
                  : null;

              // Product's own pricing unit wins when set; only fall back to
              // the group's default when the product doesn't declare one.
              final isSqmBased =
                  product != null &&
                  (product.pricingUnit ?? itemGroup?.defaultPricingUnit) ==
                      'sqm';
              final coverage =
                  (product?.coveragePerBox ??
                      itemGroup?.defaultCoveragePerBox) ??
                  1.0;
              final sqmPrice = isSqmBased
                  ? (item.unitPrice / coverage)
                  : item.unitPrice;
              final totalSqm = isSqmBased ? (item.quantity * coverage) : 0.0;

              return Column(
                children: [
                  if (i > 0)
                    Divider(
                      height: 1,
                      color: cs.outline.withValues(alpha: 0.1),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Container(
                          height: 30,
                          constraints: const BoxConstraints(minWidth: 30),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            formatQty(item.quantity),
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.productName ??
                                    item.productId.substring(0, 8),
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              if (isSqmBased) ...[
                                Text(
                                  '@ ${CurrencyHelper.format(item.unitPrice)}/box (${CurrencyHelper.format(sqmPrice)}/sqm)',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${formatQty(item.quantity)} box${item.quantity != 1 ? 'es' : ''} · ${totalSqm.toStringAsFixed(2)} sqm coverage',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.primary.withValues(alpha: 0.8),
                                    fontSize: 10,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ] else ...[
                                Text(
                                  '@ ${CurrencyHelper.format(item.unitPrice)} each',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Text(
                          CurrencyHelper.format(item.total),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        );
      },
      loading: () => _ShimmerSection(height: 60),
      error: (e, _) => Text('Error: $e'),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TOTALS CARD
// ─────────────────────────────────────────────────────────────────────────────

class _TotalsCard extends StatelessWidget {
  final Sale sale;
  const _TotalsCard({required this.sale});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          _row(theme, 'Subtotal', sale.subtotal),
          if (sale.discountAmount > 0)
            _row(theme, 'Discount', -sale.discountAmount),
          if (sale.taxAmount > 0) _row(theme, 'Tax', sale.taxAmount),
          const Divider(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Grand Total',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                CurrencyHelper.format(sale.grandTotal),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: cs.primary,
                ),
              ),
            ],
          ),
          if (sale.amountPaid > 0) ...[
            const SizedBox(height: 8),
            _row(
              theme,
              'Paid',
              sale.amountPaid,
              color: const Color(0xFF66BB6A),
            ),
            if (sale.remainingBalance > 0)
              _row(
                theme,
                'Balance Due',
                sale.remainingBalance,
                color: const Color(0xFFFFA726),
              ),
          ],
        ],
      ),
    );
  }

  Widget _row(ThemeData theme, String label, double amount, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: theme.textTheme.bodyMedium),
          Text(
            '${amount < 0 ? "-" : ""}${CurrencyHelper.format(amount.abs())}',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAYMENTS LIST
// ─────────────────────────────────────────────────────────────────────────────

class _PaymentsList extends ConsumerWidget {
  final String saleId;
  const _PaymentsList({required this.saleId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final paymentsAsync = ref.watch(salePaymentsProvider(saleId));
    final isAdmin = ref.watch(hasPermissionProvider(Permission.deleteSales));

    return paymentsAsync.when(
      data: (payments) {
        if (payments.isEmpty) {
          return _emptyHint(theme, 'No payments recorded');
        }
        return Column(
          children: payments.map((p) {
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFF66BB6A).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Center(
                      child: PhosphorIcon(
                        _paymentIcon(p.paymentMethod),
                        color: const Color(0xFF66BB6A),
                        size: 20,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.paymentMethod.displayName,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (p.referenceNumber != null)
                          Text(
                            p.referenceNumber!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        // Audit: the collector, who may differ from whoever
                        // raised the invoice. Blank on pre-migration payments.
                        if (p.recordedByName != null)
                          Text(
                            'Recorded by ${p.recordedByName}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    CurrencyHelper.format(p.amount),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFF66BB6A),
                    ),
                  ),
                  // Admin-only delete button
                  if (isAdmin)
                    IconButton(
                      icon: PhosphorIcon(
                        PhosphorIconsRegular.trash,
                        size: 18,
                        color: cs.error,
                      ),
                      tooltip: 'Delete payment',
                      onPressed: () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (dialogContext) => AlertDialog(
                            title: const Text('Delete Payment?'),
                            content: const Text(
                              'This takes the payment off the invoice, so the amount is owed again. Released goods stay released. Continue?',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () =>
                                    Navigator.pop(dialogContext, false),
                                child: const Text('Cancel'),
                              ),
                              FilledButton(
                                onPressed: () =>
                                    Navigator.pop(dialogContext, true),
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.red,
                                ),
                                child: const Text('Delete'),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true && context.mounted) {
                          try {
                            final service = ref.read(salesServiceProvider);
                            await service.deletePayment(
                              saleId: saleId,
                              paymentId: p.id,
                              tenantId: p.tenantId,
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Payment deleted'),
                                ),
                              );
                            }
                            // Force refresh of the sale and payments list
                            ref.invalidate(salePaymentsProvider(saleId));
                            ref.invalidate(saleDetailProvider(saleId));
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Error: $e')),
                              );
                            }
                          }
                        }
                      },
                    ),
                ],
              ),
            );
          }).toList(),
        );
      },
      loading: () => _ShimmerSection(height: 50),
      error: (e, _) => Text('Error: $e'),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CREDIT NOTES LIST
// ─────────────────────────────────────────────────────────────────────────────

class _CreditNotesList extends ConsumerWidget {
  final String saleId;
  const _CreditNotesList({required this.saleId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final cnAsync = ref.watch(creditNotesForSaleProvider(saleId));

    return cnAsync.when(
      data: (notes) {
        if (notes.isEmpty) {
          return _emptyHint(theme, 'No credit notes');
        }
        return Column(
          children: notes.map((cn) {
            final color = cn.status == CreditNoteStatus.approved
                ? const Color(0xFF66BB6A)
                : cn.status == CreditNoteStatus.applied
                ? Theme.of(context).colorScheme.secondary
                : const Color(0xFFFFA726);
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _showCreditNoteDetail(context, ref, cn),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: PhosphorIcon(
                              PhosphorIconsRegular.arrowUUpLeft,
                              color: color,
                              size: 20,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                cn.creditNumber ?? 'CN',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                cn.reason,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              CurrencyHelper.format(cn.total),
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: color,
                              ),
                            ),
                            Text(
                              cn.status.displayName,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: color,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 4),
                        PhosphorIcon(
                          PhosphorIconsRegular.caretRight,
                          size: 16,
                          color: cs.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
      loading: () => _ShimmerSection(height: 50),
      error: (e, _) => Text('Error: $e'),
    );
  }

  void _showCreditNoteDetail(
    BuildContext context,
    WidgetRef ref,
    CreditNote cn,
  ) {
    showResponsiveModal(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CreditNoteDetailSheet(creditNote: cn),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CREDIT NOTE DETAIL SHEET
// ─────────────────────────────────────────────────────────────────────────────

class _CreditNoteDetailSheet extends ConsumerStatefulWidget {
  final CreditNote creditNote;
  const _CreditNoteDetailSheet({required this.creditNote});

  @override
  ConsumerState<_CreditNoteDetailSheet> createState() =>
      _CreditNoteDetailSheetState();
}

class _CreditNoteDetailSheetState
    extends ConsumerState<_CreditNoteDetailSheet> {
  bool _approving = false;

  CreditNote get cn => widget.creditNote;

  Future<void> _approve() async {
    setState(() => _approving = true);
    try {
      await ref.read(salesServiceProvider).approveCreditNote(cn.id);
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Credit note ${cn.creditNumber ?? ''} approved')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _approving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Approval failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final statusColor = cn.status == CreditNoteStatus.approved
        ? const Color(0xFF66BB6A)
        : cn.status == CreditNoteStatus.applied
        ? cs.secondary
        : cn.status == CreditNoteStatus.voided
        ? cs.error
        : const Color(0xFFFFA726);

    final canApprove = ref.watch(
      hasPermissionProvider(Permission.approveInvoices),
    );
    final showApprove =
        cn.status == CreditNoteStatus.pendingApproval && canApprove;

    return AppBottomSheet(
      title: cn.creditNumber ?? 'Credit Note',
      icon: PhosphorIconsRegular.arrowUUpLeft,
      maxHeightFactor: 0.8,
      bottomBar: showApprove
          ? Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: FilledButton.icon(
                onPressed: _approving ? null : _approve,
                icon: _approving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const PhosphorIcon(
                        PhosphorIconsBold.checkCircle,
                        size: 18,
                      ),
                label: Text(_approving ? 'Approving...' : 'Approve Credit Note'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            )
          : null,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Status + date
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    cn.status.displayName,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: statusColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  _formatFull(cn.createdAt),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Reason
            Text(
              'Reason',
              style: theme.textTheme.labelMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(cn.reason, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 8),
            Row(
              children: [
                PhosphorIcon(
                  cn.restockItems
                      ? PhosphorIconsRegular.package
                      : PhosphorIconsRegular.prohibit,
                  size: 14,
                  color: cs.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(
                  cn.restockItems
                      ? 'Items returned to stock'
                      : 'Items not restocked',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Returned items
            Text(
              'Returned items',
              style: theme.textTheme.labelMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            ...cn.items.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.productName ?? 'Item',
                            style: theme.textTheme.bodyMedium,
                          ),
                          Text(
                            '${formatQty(item.quantity)} × ${CurrencyHelper.format(item.unitPrice)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      CurrencyHelper.format(item.total),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 24),

            // Totals
            _cnTotalRow(theme, 'Subtotal', cn.subtotal),
            _cnTotalRow(theme, 'Tax', cn.taxAmount),
            const SizedBox(height: 4),
            _cnTotalRow(theme, 'Total refund', cn.total, emphasize: true),
          ],
        ),
      ),
    );
  }

  Widget _cnTotalRow(
    ThemeData theme,
    String label,
    double value, {
    bool emphasize = false,
  }) {
    final style = emphasize
        ? theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)
        : theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: style),
          Text(CurrencyHelper.format(value), style: style),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// RECORD PAYMENT SHEET
// ─────────────────────────────────────────────────────────────────────────────

class _RecordPaymentSheet extends ConsumerStatefulWidget {
  final Sale sale;
  const _RecordPaymentSheet({required this.sale});

  @override
  ConsumerState<_RecordPaymentSheet> createState() =>
      _RecordPaymentSheetState();
}

class _RecordPaymentSheetState extends ConsumerState<_RecordPaymentSheet> {
  final _amountController = TextEditingController();
  String _method = 'cash';
  final _refController = TextEditingController();
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _amountController.text = CurrencyHelper.format(widget.sale.remainingBalance)
        .replaceAll('KES ', '')
        .trim();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _refController.dispose();
    super.dispose();
  }

  Future<bool?> _confirmOverpayment(double excess) {
    final cs = Theme.of(context).colorScheme;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Overpayment'),
        content: Text(
          'This payment is ${CurrencyHelper.format(excess)} more than the '
          'outstanding balance. Record the overpayment anyway?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: cs.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Proceed'),
          ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    final amountText = _amountController.text.replaceAll(RegExp(r'[^\d.]'), '');
    final amount = double.tryParse(amountText) ?? 0;
    if (amount <= 0) return;

    if (['cash', 'mpesa', 'card', 'bank_transfer'].contains(_method)) {
      if (_refController.text.trim().isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Reference number is required for all payment methods',
              ),
            ),
          );
        }
        return;
      }
    }

    // Overpayment guard: confirm before recording more than the balance.
    // The server enforces this too (allow_overpayment flag) — the dialog is
    // the UX, the flag is what makes the server accept the deliberate excess.
    final overpaying = amount > widget.sale.remainingBalance + 0.01;
    if (overpaying) {
      final excess = amount - widget.sale.remainingBalance;
      if (excess > 0.01) {
        final proceed = await _confirmOverpayment(excess);
        if (proceed != true) return;
      }
    }

    setState(() => _loading = true);
    try {
      await ref
          .read(salesServiceProvider)
          .recordPayment(
            saleId: widget.sale.id,
            tenantId: widget.sale.tenantId,
            amount: amount,
            paymentMethod: _method,
            referenceNumber: _refController.text.trim().isEmpty
                ? null
                : _refController.text.trim(),
            allowOverpayment: overpaying,
          );

      // Force refresh
      ref.invalidate(saleDetailProvider(widget.sale.id));
      ref.invalidate(salePaymentsProvider(widget.sale.id));

      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: AppBottomSheet(
        title: 'Record Payment',
        icon: PhosphorIconsDuotone.money,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Balance: ${CurrencyHelper.format(widget.sale.remainingBalance)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _amountController,
              keyboardType: TextInputType.number,
              inputFormatters: [CurrencyInputFormatter()],
              decoration: const InputDecoration(
                labelText: 'Amount (KES)',
                prefixText: 'KES ',
              ),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _method,
              decoration: const InputDecoration(labelText: 'Payment Method'),
              items: const [
                DropdownMenuItem(value: 'cash', child: Text('Cash')),
                DropdownMenuItem(value: 'mpesa', child: Text('M-Pesa')),
                DropdownMenuItem(value: 'card', child: Text('Card')),
                DropdownMenuItem(
                  value: 'bank_transfer',
                  child: Text('Bank Transfer'),
                ),
              ],
              onChanged: (v) => setState(() => _method = v ?? 'cash'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _refController,
              decoration: const InputDecoration(
                labelText: 'Reference (Required)',
                hintText: 'M-Pesa code, Cash receipt #, etc.',
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: _loading ? null : _submit,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: _loading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text(
                        'Record Payment',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CREATE CREDIT NOTE SHEET
// ─────────────────────────────────────────────────────────────────────────────

class _CreateCreditNoteSheet extends ConsumerStatefulWidget {
  final String saleId;
  const _CreateCreditNoteSheet({required this.saleId});

  @override
  ConsumerState<_CreateCreditNoteSheet> createState() =>
      _CreateCreditNoteSheetState();
}

class _CreateCreditNoteSheetState
    extends ConsumerState<_CreateCreditNoteSheet> {
  final _reasonController = TextEditingController();
  bool _loading = false;
  bool _restockItems = false;
  final Map<String, int> _returnQuantities = {};

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_reasonController.text.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please enter a reason')));
      return;
    }

    final selectedItems = _returnQuantities.entries
        .where((e) => e.value > 0)
        .toList();

    if (selectedItems.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Select items to return')));
      return;
    }

    setState(() => _loading = true);
    try {
      // Get the items for credit note
      final saleItemsAsync = ref.read(saleItemsProvider(widget.saleId));
      final saleItems = saleItemsAsync.value ?? [];

      final cnItems = <CreditNoteItem>[];
      for (final entry in selectedItems) {
        final saleItem = saleItems.firstWhere(
          (si) => si.productId == entry.key,
        );
        final qty = entry.value;
        cnItems.add(
          CreditNoteItem(
            productId: saleItem.productId,
            productName: saleItem.productName,
            quantity: qty,
            unitPrice: saleItem.unitPrice,
            total: saleItem.unitPrice * qty,
          ),
        );
      }

      final saleDetail = ref.read(saleDetailProvider(widget.saleId)).value;

      await ref
          .read(salesServiceProvider)
          .createCreditNote(
            tenantId: saleDetail!.tenantId,
            branchId: saleDetail.branchId,
            originalSaleId: widget.saleId,
            reason: _reasonController.text,
            items: cnItems,
            restockItems: _restockItems,
          );

      // Force refresh of sale details and credit notes
      ref.invalidate(saleDetailProvider(widget.saleId));
      ref.invalidate(creditNotesForSaleProvider(widget.saleId));

      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final itemsAsync = ref.watch(saleItemsProvider(widget.saleId));

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: AppBottomSheet(
        title: 'Create Credit Note',
        icon: PhosphorIconsDuotone.receipt,
        maxHeightFactor: 0.8,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Select items being returned',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),

            // Items to return
            Flexible(
              child: itemsAsync.when(
                data: (items) => ListView.builder(
                  shrinkWrap: true,
                  itemCount: items.length,
                  itemBuilder: (_, i) {
                    final item = items[i];
                    final returnQty = _returnQuantities[item.productId] ?? 0;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.productName ??
                                      item.productId.substring(0, 8),
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Text(
                                  '${formatQty(item.quantity)} sold @ ${CurrencyHelper.format(item.unitPrice)}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Stepper
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  constraints: const BoxConstraints(
                                    minWidth: 36,
                                    minHeight: 36,
                                  ),
                                  iconSize: 16,
                                  onPressed: returnQty > 0
                                      ? () => setState(
                                          () =>
                                              _returnQuantities[item
                                                      .productId] =
                                                  returnQty - 1,
                                        )
                                      : null,
                                  icon: const PhosphorIcon(
                                    PhosphorIconsRegular.minus,
                                  ),
                                ),
                                SizedBox(
                                  width: 28,
                                  child: Text(
                                    '$returnQty',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  constraints: const BoxConstraints(
                                    minWidth: 36,
                                    minHeight: 36,
                                  ),
                                  iconSize: 16,
                                  onPressed: returnQty < item.quantity
                                      ? () => setState(
                                          () =>
                                              _returnQuantities[item
                                                      .productId] =
                                                  returnQty + 1,
                                        )
                                      : null,
                                  icon: const PhosphorIcon(
                                    PhosphorIconsRegular.plus,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                loading: () => const _ShimmerSection(height: 120),
                error: (e, _) => Text('Error: $e'),
              ),
            ),
            const SizedBox(height: 14),

            TextField(
              controller: _reasonController,
              decoration: const InputDecoration(
                labelText: 'Reason for return',
                hintText: 'e.g., Defective product, wrong item',
              ),
              maxLines: 2,
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              title: const Text('Restock returned items'),
              subtitle: const Text(
                'Increase inventory levels for returned products',
              ),
              value: _restockItems,
              onChanged: (val) => setState(() => _restockItems = val),
              contentPadding: EdgeInsets.zero,
              activeTrackColor: cs.primary,
            ),
            const SizedBox(height: 20),

            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: _loading ? null : _submit,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: _loading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text(
                        'Create Credit Note',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SECTION TITLE
// ─────────────────────────────────────────────────────────────────────────────

class _SectionTitle extends StatelessWidget {
  final String title;
  const _SectionTitle({required this.title});

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// HELPERS
// ─────────────────────────────────────────────────────────────────────────────

Widget _emptyHint(ThemeData theme, String text) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Center(
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurface,
        ),
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// DETAILS SECTION (Customer & Staff)
// ─────────────────────────────────────────────────────────────────────────────

class _DetailsSection extends ConsumerWidget {
  final Sale sale;
  const _DetailsSection({required this.sale});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final customersAsync = ref.watch(allCustomersProvider);

    // Resolve salesperson name from historic staff_members OR current profiles.
    final salespersonNames = ref.watch(salespersonNamesProvider);
    final String staffName = sale.salespersonId == null
        ? 'Not Assigned'
        : (salespersonNames[sale.salespersonId] ?? 'Unknown');

    String customerName = 'Walk-in Customer';
    String? customerPhone;
    if (customersAsync.hasValue &&
        customersAsync.value != null &&
        sale.customerId != null) {
      try {
        final customer = customersAsync.value!.firstWhere(
          (c) => c.id == sale.customerId,
        );
        customerName = customer.name;
        customerPhone = customer.phone;
      } catch (_) {}
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildRow(theme, PhosphorIconsRegular.user, 'Customer', customerName),
          if (customerPhone != null && customerPhone.isNotEmpty) ...[
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(left: 32),
              child: Text(
                customerPhone,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _buildRow(
            theme,
            PhosphorIconsRegular.identificationBadge,
            'SalesPerson',
            staffName,
          ),
        ],
      ),
    );
  }

  Widget _buildRow(
    ThemeData theme,
    PhosphorIconData icon,
    String label,
    String value,
  ) {
    return Row(
      children: [
        PhosphorIcon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                value,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ApprovalTimeline extends ConsumerWidget {
  final Sale sale;
  const _ApprovalTimeline({required this.sale});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final approvalsAsync = ref.watch(saleApprovalsProvider(sale.id));
    final profilesAsync = ref.watch(staffProvider);
    final requiredApprovals = sale.requiredApprovals < 1
        ? 1
        : sale.requiredApprovals;

    return approvalsAsync.when(
      data: (approvals) {
        final approved = approvals
            .where((a) => a.decision == SaleApprovalDecision.approved)
            .toList();

        final profiles = profilesAsync.value ?? [];
        final ownerProfile = profiles.firstWhere(
          (p) => p.role.isOwner,
          orElse: () => Profile(
            id: '',
            userId: '',
            tenantId: '',
            role: UserRole.owner,
            displayName: 'Owner',
          ),
        );

        final eligibleStaff = profiles
            .where(
              (p) =>
                  p.hasPermission(Permission.approveInvoices) &&
                  !p.role.isOwner,
            )
            .toList();
        eligibleStaff.sort(
          (a, b) => (a.createdAt ?? DateTime.now()).compareTo(
            b.createdAt ?? DateTime.now(),
          ),
        );
        final designatedStaff = eligibleStaff.isNotEmpty
            ? eligibleStaff.first
            : null;

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${approved.length}/$requiredApprovals approvals collected',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (requiredApprovals >= 2) ...[
                    _buildApprovalChip(
                      cs,
                      approved.cast<SaleApproval?>().firstWhere(
                        (a) =>
                            a?.approverRole?.toLowerCase() == 'owner' ||
                            a?.approverUserId == ownerProfile.userId,
                        orElse: () => null,
                      ),
                      pendingName:
                          ownerProfile.displayName?.trim().isNotEmpty == true
                          ? ownerProfile.displayName!.trim()
                          : 'Owner',
                    ),
                    _buildApprovalChip(
                      cs,
                      approved.cast<SaleApproval?>().firstWhere(
                        (a) =>
                            a?.approverRole?.toLowerCase() != 'owner' &&
                            a?.approverUserId != ownerProfile.userId,
                        orElse: () => null,
                      ),
                      pendingName:
                          designatedStaff?.displayName?.trim().isNotEmpty ==
                              true
                          ? designatedStaff!.displayName!.trim()
                          : 'Staff',
                    ),
                  ] else ...[
                    /* Fallback for single approval or generic setup
                    ...List.generate(requiredApprovals, (index) {
                      final approval =
                          index < approved.length ? approved[index] : null;
                      return _buildApprovalChip(
                          cs, 'Approval #${index + 1}', approval);
                    }),
                  ],*/
                  ],
                ],
              ),
            ],
          ),
        );
      },
      loading: () => _ShimmerSection(height: 60),
      error: (e, _) => Text('Error loading approvals: $e'),
    );
  }

  Widget _buildApprovalChip(
    ColorScheme cs,
    SaleApproval? approval, {
    String? pendingName,
  }) {
    if (approval != null) {
      final approverName =
          approval.approverDisplayName?.trim().isNotEmpty == true
          ? approval.approverDisplayName!.trim()
          : approval.approverUserId;
      final ts = approval.createdAt != null
          ? _formatFull(approval.createdAt)
          : 'time unavailable';

      return Chip(
        avatar: PhosphorIcon(
          PhosphorIconsRegular.checkCircle,
          size: 16,
          color: cs.onPrimaryContainer,
        ),
        label: Text('$approverName · $ts'),
        backgroundColor: cs.primaryContainer,
      );
    }

    final pendingDisplay = pendingName ?? 'Pending';
    return Chip(
      avatar: const PhosphorIcon(PhosphorIconsRegular.clock, size: 16),
      label: Text('$pendingDisplay · Pending'),
    );
  }
}

Color _colorForStatus(InvoiceStatus status) {
  switch (status) {
    case InvoiceStatus.pendingApproval:
      return const Color(0xFFFFA726);
    case InvoiceStatus.approved:
      return AppTokens.brandPrimary;
    case InvoiceStatus.rejected:
      return AppTokens.brandAccent;
    case InvoiceStatus.partiallyPaid:
      return const Color(0xFFFFA726);
    case InvoiceStatus.paid:
      return AppTokens.brandSecondary;
    case InvoiceStatus.completed:
      return const Color(0xFF66BB6A);
    case InvoiceStatus.voided:
      return const Color(0xFFEF5350);
  }
}

PhosphorIconData _iconForStatus(InvoiceStatus status) {
  switch (status) {
    case InvoiceStatus.pendingApproval:
      return PhosphorIconsDuotone.clock;
    case InvoiceStatus.approved:
      return PhosphorIconsDuotone.checkCircle;
    case InvoiceStatus.rejected:
      return PhosphorIconsDuotone.xCircle;
    case InvoiceStatus.partiallyPaid:
      return PhosphorIconsDuotone.percent;
    case InvoiceStatus.paid:
      return PhosphorIconsDuotone.currencyCircleDollar;
    case InvoiceStatus.completed:
      return PhosphorIconsDuotone.sealCheck;
    case InvoiceStatus.voided:
      return PhosphorIconsDuotone.prohibit;
  }
}

PhosphorIconData _paymentIcon(PaymentMethod method) {
  switch (method) {
    case PaymentMethod.cash:
      return PhosphorIconsRegular.money;
    case PaymentMethod.mpesa:
      return PhosphorIconsRegular.cellSignalFull;
    case PaymentMethod.card:
      return PhosphorIconsRegular.creditCard;
    case PaymentMethod.bankTransfer:
      return PhosphorIconsRegular.bank;
    case PaymentMethod.creditNote:
      return PhosphorIconsRegular.arrowUUpLeft;
  }
}

String _formatFull(DateTime? date) {
  if (date == null) return '';
  final d = date.toLocal();
  final months = [
    '',
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hour = d.hour > 12 ? d.hour - 12 : (d.hour == 0 ? 12 : d.hour);
  final min = d.minute.toString().padLeft(2, '0');
  final amPm = d.hour >= 12 ? 'PM' : 'AM';
  return '${months[d.month]} ${d.day}, ${d.year} · $hour:$min $amPm';
}

// ─────────────────────────────────────────────────────────────────────────────
// SHIMMER HELPERS
// ─────────────────────────────────────────────────────────────────────────────

class _ShimmerSection extends StatelessWidget {
  final double height;
  const _ShimmerSection({this.height = 50});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Shimmer.fromColors(
      baseColor: cs.surfaceContainerHighest.withValues(alpha: 0.4),
      highlightColor: cs.surfaceContainerHighest.withValues(alpha: 0.7),
      child: Container(
        height: height,
        margin: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }
}

class _SaleDetailSkeleton extends StatelessWidget {
  const _SaleDetailSkeleton();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(),
      body: Shimmer.fromColors(
        baseColor: cs.surfaceContainerHighest.withValues(alpha: 0.4),
        highlightColor: cs.surfaceContainerHighest.withValues(alpha: 0.7),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 120,
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                height: 200,
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                height: 100,
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
