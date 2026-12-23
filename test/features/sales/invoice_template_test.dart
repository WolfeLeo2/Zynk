import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:zynk/core/models/sales_models.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/features/sales/presentation/printing/invoice_template.dart';
import 'package:zynk/features/sales/presentation/printing/receipt_template.dart';

/// The words drawn on every page.
Future<String> words(pw.Document pdf) async {
  final Uint8List bytes = await pdf.save();
  final raw = latin1.decode(bytes);
  final text = StringBuffer();
  for (final match in RegExp(r'stream\r?\n').allMatches(raw)) {
    final end = raw.indexOf('endstream', match.end);
    if (raw.startsWith('end', match.start - 3) || end < 0) continue;
    try {
      text.write(latin1.decode(zlib.decode(bytes.sublist(match.end, end))));
    } on FormatException {
      // A picture or a font.
    }
  }
  return RegExp(
    r'\(((?:[^()\\]|\\.)*)\)',
  ).allMatches('$text').map((m) => m[1]).join(' ');
}

void main() {
  final tenant = Tenant(id: 't', name: 'Acme');
  Sale sale(String method) => Sale(
    id: 's',
    tenantId: 't',
    branchId: 'b',
    invoiceNumber: 'INV-1',
    grandTotal: 100,
    amountPaid: 100,
    paymentMethod: method,
    createdAt: DateTime(2026, 12, 23),
  );

  test('payments are named the way people say them', () async {
    final invoice = await words(
      InvoiceTemplate.generate(
        sale: sale('bank_transfer'),
        items: [],
        payments: [
          Payment(
            id: 'p',
            tenantId: 't',
            saleId: 's',
            amount: 100,
            paymentMethod: PaymentMethod.mpesa,
            referenceNumber: 'TLM7Q2K9XD',
          ),
        ],
        tenant: tenant,
      ),
    );
    expect(invoice, contains('TLM7Q2K9XD'));
    expect(invoice, contains('M-Pesa'));
    expect(invoice, contains('Bank Transfer'));
    expect(invoice, isNot(contains('PaymentMethod')));

    final receipt = await words(
      ReceiptTemplate.generate(sale: sale('mpesa'), items: [], tenant: tenant),
    );
    expect(receipt, contains('M-Pesa'));
  });
}
