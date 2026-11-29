import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:smart_stock/features/sales/data/supabase_sales_repository.dart';
import 'package:smart_stock/features/sales/domain/sales_repository.dart';
import 'package:smart_stock/features/catalog/data/supabase_catalog_repository.dart';
import 'package:smart_stock/core/domain/money.dart';
import 'package:smart_stock/features/settings/data/supabase_settings_repository.dart';

import 'support/fakes.dart';

void main() {
  test(
    'employees receive the real store alert days and their own push preference',
    () async {
      final reads = <String>[];
      final client = SupabaseClient(
        'https://example.test',
        'test-public',
        httpClient: MockClient((request) async {
          final route = request.url.path;
          reads.add(route);
          final Object data;
          if (route == '/auth/v1/token') {
            final payload = base64Url
                .encode(
                  utf8.encode(
                    jsonEncode({
                      'exp':
                          DateTime.now()
                              .add(const Duration(hours: 1))
                              .millisecondsSinceEpoch ~/
                          1000,
                    }),
                  ),
                )
                .replaceAll('=', '');
            data = {
              'access_token': 'e30.$payload.test',
              'token_type': 'bearer',
              'expires_in': 3600,
              'refresh_token': 'test-refresh',
              'user': {
                'id': 'employee',
                'aud': 'authenticated',
                'app_metadata': {},
                'user_metadata': {},
                'created_at': '2026-11-27T00:00:00Z',
              },
            };
          } else if (route == '/rest/v1/stores') {
            data = {
              'id': 'store',
              'name': 'متجر الاختبار',
              'currency': 'YER',
              'currency_revision': 1,
              'actions_revision': 1,
            };
          } else if (route == '/rest/v1/store_settings') {
            data = {
              'expiration_days': [5, 2, 0],
            };
          } else if (route == '/rest/v1/notification_preferences') {
            expect(request.url.queryParameters['user_id'], 'eq.employee');
            data = {'push_enabled': false};
          } else {
            fail('Unexpected request: $route');
          }
          return http.Response(
            jsonEncode(data),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      await client.auth.signInWithPassword(
        email: 'employee@example.test',
        password: 'test-only',
      );
      final settings = await SupabaseSettingsRepository(client)
          .read('store', owner: false);
      expect(settings.days, [5, 2, 0]);
      expect(settings.pushEnabled, isFalse);
      expect(reads, contains('/rest/v1/store_settings'));
    },
  );
  test(
    'Yemeni sale adapter declares currency without trusting client prices',
    () async {
      final calls = <String>[];
      final client = SupabaseClient(
        'https://example.test',
        'public-test',
        httpClient: MockClient((request) async {
          calls.add(request.url.path);
          if (request.url.path == '/rest/v1/stores') {
            return http.Response(
              jsonEncode({
                'id': 'store',
                'currency': 'YER',
                'currency_revision': 1,
              }),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          expect(request.url.path, '/rest/v1/rpc/submit_sale_v2');
          final body = jsonDecode(request.body);
          expect(body['p_currency'], 'YER');
          expect(body['p_items'], [
            {'product_id': 'product', 'quantity': 5},
          ]);
          expect(body.keys.toSet(), {
            'p_store',
            'p_key',
            'p_items',
            'p_currency',
          });
          return http.Response(
            jsonEncode('yer-receipt'),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      final receipt = await SupabaseSalesRepository(client)
          .submit('store', 'key', [
            const CartLine(
              productId: 'product',
              name: 'حليب',
              price: Money(50000, currency: 'YER'),
              quantity: 5,
            ),
          ]);
      expect(receipt, 'yer-receipt');
      expect(calls, ['/rest/v1/stores', '/rest/v1/rpc/submit_sale_v2']);
    },
  );
  test(
    'sales adapter sends secure RPC contract without client total',
    () async {
      final client = SupabaseClient(
        'https://example.test',
        'public-test',
        httpClient: MockClient((request) async {
          if (request.url.path == '/rest/v1/stores') {
            return http.Response(
              jsonEncode({'id': 'store', 'currency': 'SAR'}),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          expect(request.url.path, '/rest/v1/rpc/submit_sale');
          final body = jsonDecode(request.body);
          expect(body['p_key'], 'idempotency-key');
          expect(body['p_items'], [
            {'product_id': 'product', 'quantity': 2, 'batch_id': 'batch'},
          ]);
          expect(body.containsKey('total'), false);
          return http.Response(
            jsonEncode('receipt'),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      final receipt = await SupabaseSalesRepository(client).submit(
        'store',
        'idempotency-key',
        [CartLine.product(testProduct, 2, 'batch')],
      );
      expect(receipt, 'receipt');
    },
  );
  test('catalog maps actual numeric values and category', () async {
    final client = SupabaseClient(
      'https://example.test',
      'public-test',
      httpClient: MockClient(
        (request) async => http.Response(
          jsonEncode([
            {
              'id': 'p',
              'barcode': '628',
              'name': 'حليب',
              'selling_price': 4.25,
              'purchase_cost': null,
              'minimum_stock': 5,
              'status': 'active',
              'categories': {'name': 'ألبان'},
              'description': '',
              'image_path': null,
            },
          ]),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
          request: request,
        ),
      ),
    );
    addTearDown(client.dispose);
    final products = await SupabaseCatalogRepository(client).products('store');
    expect(products.single.price.cents, 425);
    expect(products.single.category, 'ألبان');
  });
  test('durable pending request is scoped to authenticated user', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferencesPendingSaleStore();
    final pending = PendingSale(
      key: 'key',
      store: 's',
      user: 'u1',
      lines: [CartLine.product(testProduct, 1, null)],
    );
    await store.write(pending);
    expect(await store.read('u2'), null);
    expect((await store.read('u1'))!.key, 'key');
    await store.clear('u1');
    expect(await store.read('u1'), null);
  });
}
