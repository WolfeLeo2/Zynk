import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zynk/core/models/schema_models.dart';
import 'package:zynk/core/services/sales_service.dart';
import 'package:zynk/features/pos/domain/pos_cart_item.dart';

void main() {
  const user = {
    'id': 'u',
    'aud': 'authenticated',
    'app_metadata': <String, Object>{},
    'user_metadata': <String, Object>{},
    'created_at': '2026-01-01T00:00:00Z',
  };
  final sent = <Map<String, dynamic>>[];
  var lost = false;

  Future<SalesService> service() async {
    sent.clear();
    final client = SupabaseClient(
      'http://localhost',
      'key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        const headers = {'content-type': 'application/json'};
        if (!request.url.path.endsWith('create-invoice')) {
          return http.Response(jsonEncode(user), 200, headers: headers);
        }
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        // The server got it, but its answer never came back.
        if (lost) throw http.ClientException('Connection closed');
        return http.Response('{"sale_id": "s"}', 200, headers: headers);
      }),
    );
    addTearDown(client.dispose);
    final later = DateTime.now().add(const Duration(hours: 1));
    await client.auth.recoverSession(
      jsonEncode({
        'access_token': 'token',
        'refresh_token': 'refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'expires_at': later.millisecondsSinceEpoch ~/ 1000,
        'user': user,
      }),
    );
    return SalesService(client);
  }

  Future<void> create(SalesService service, {num quantity = 1}) =>
      service.createPendingApprovalInvoiceLocal(
        tenantId: 't',
        branchId: 'b',
        customerId: 'c',
        cartItems: [
          PosCartItem(
            product: Product(id: 'p', tenantId: 't', name: 'Cement'),
            quantity: quantity,
          ),
        ],
      );
  List<Object?> ids() => [for (final body in sent) body['sale_id']];

  test('sending again after a lost answer is the same invoice', () async {
    final sales = await service();
    lost = true;
    await expectLater(create(sales), throwsA(anything));
    lost = false;
    await create(sales);
    expect(ids().first, isNotNull);
    expect(ids().toSet(), hasLength(1));
  });

  test('a changed invoice, or the next one, is new', () async {
    final sales = await service();
    lost = true;
    await expectLater(create(sales), throwsA(anything));
    lost = false;
    await create(sales, quantity: 2);
    await create(sales, quantity: 2);
    expect(ids().toSet(), hasLength(3));
  });
}
