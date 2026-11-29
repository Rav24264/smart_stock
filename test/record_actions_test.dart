import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/features/dashboard/presentation/dashboard_screen.dart';
import 'package:smart_stock/features/reports/data/supabase_report_repository.dart';
import 'package:smart_stock/features/records/presentation/record_providers.dart';
import 'package:smart_stock/features/expiry/data/android_adapters.dart';
import 'package:smart_stock/features/sales/domain/sales_repository.dart';
import 'package:smart_stock/features/sales/presentation/cart_controller.dart';

import 'support/fakes.dart';

void main() {
  test('recent activity resolves product through batch FK and retains both sources', () async {
    final client = SupabaseClient(
      'https://example.test',
      'public-test',
      httpClient: MockClient((request) async {
        final sales = request.url.path.endsWith('/sales');
        if (!sales) {
          expect(request.url.path, '/rest/v1/inventory_movements');
          expect(
            request.url.queryParameters['select'],
            '*,inventory_batches(products(name))',
          );
        }
        return http.Response(
          jsonEncode(
            sales
                ? [
                    {
                      'id': 'sale',
                      'total': 1500,
                      'currency_code': 'YER',
                      'created_at': '2026-11-25T11:00:00Z',
                    },
                  ]
                : [
                    {
                      'id': 'move',
                      'quantity': -1,
                      'created_at': '2026-11-25T12:00:00Z',
                      'inventory_batches': {
                        'products': {'name': 'حليب'},
                      },
                    },
                  ],
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
          request: request,
        );
      }),
    );
    addTearDown(client.dispose);
    final c = ProviderContainer(
      overrides: [
        authUserIdProvider.overrideWithValue(testMember.userId),
        memberProvider.overrideWith((_) async => testMember),
        reportRepositoryProvider.overrideWithValue(
          SupabaseReportRepository(client),
        ),
        hiddenRecordsProvider.overrideWith((_) async => <String>{}),
      ],
    );
    addTearDown(c.dispose);
    await c.read(memberProvider.future);
    final rows = await c.read(recentActivityProvider.future);
    expect(rows.map((r) => r['id']), ['move', 'sale']);
    expect(rows.first['products']['name'], 'حليب');
  });
  test('cancellation response resolves pending request without offering a duplicate sale', () async {
    final memory = MemoryPending()
      ..value = PendingSale(
        key: 'pending',
        store: testMember.storeId,
        user: testMember.userId,
        lines: [CartLine.product(testProduct, 2, null)],
      );
    final sales = FakeSales()
      ..error = const PostgrestException(
        message: 'هذه العملية ملغاة',
        code: 'P0002',
      );
    final c = ProviderContainer(
      overrides: [
        authUserIdProvider.overrideWithValue(testMember.userId),
        memberProvider.overrideWith((_) async => testMember),
        pendingSaleStoreProvider.overrideWithValue(memory),
        salesRepositoryProvider.overrideWithValue(sales),
      ],
    );
    addTearDown(c.dispose);
    await c.read(memberProvider.future);
    await c.read(cartProvider.future);
    await expectLater(
      c.read(cartProvider.notifier).checkout(),
      throwsA(isA<PostgrestException>()),
    );
    expect(memory.value, isNull);
    expect(c.read(cartProvider).requireValue.lines, isEmpty);
    await expectLater(
      c.read(cartProvider.notifier).checkout(),
      throwsStateError,
    );
    expect(sales.requests.length, 1);
  });
  test(
    'cart can be cleared before submission but cannot erase a pending request',
    () async {
      final memory = MemoryPending();
      final c = ProviderContainer(
        overrides: [
          authUserIdProvider.overrideWithValue(testMember.userId),
          memberProvider.overrideWith((_) async => testMember),
          pendingSaleStoreProvider.overrideWithValue(memory),
        ],
      );
      addTearDown(c.dispose);
      await c.read(memberProvider.future);
      await c.read(cartProvider.future);
      c.read(cartProvider.notifier).add(CartLine.product(testProduct, 2, null));
      c.read(cartProvider.notifier).clear();
      expect(c.read(cartProvider).requireValue.lines, isEmpty);
      memory.value = PendingSale(
        key: 'keep-key',
        store: 'store',
        user: 'user',
        lines: [CartLine.product(testProduct, 2, null)],
      );
      c.invalidate(cartProvider);
      await c.read(cartProvider.future);
      expect(() => c.read(cartProvider.notifier).clear(), throwsStateError);
      expect(memory.value!.key, 'keep-key');
    },
  );
  test(
    'backup removal deletes only a JSON backup inside the application folder',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'smart-stock-backup-test-',
      );
      addTearDown(() => root.delete(recursive: true));
      final backups = await Directory('${root.path}/Backup').create();
      final backup = await File('${backups.path}/backup.json')
          .writeAsString('{}');
      final outside = await File('${root.path}/outside.json')
          .writeAsString('keep');
      final other = await File('${backups.path}/keep.txt')
          .writeAsString('keep');
      await expectLater(
        AndroidDocuments.deleteBackupFile(backups, outside.path),
        throwsFormatException,
      );
      await expectLater(
        AndroidDocuments.deleteBackupFile(backups, other.path),
        throwsFormatException,
      );
      await AndroidDocuments.deleteBackupFile(backups, backup.path);
      expect(await backup.exists(), false);
      expect(await outside.readAsString(), 'keep');
      expect(await other.readAsString(), 'keep');
    },
  );
}
