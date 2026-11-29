import 'dart:async';

import 'package:smart_stock/core/domain/money.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/features/sales/domain/sales_repository.dart';
import 'package:smart_stock/features/sales/presentation/cart_controller.dart';

import 'support/fakes.dart';

void main() {
  late ProviderContainer container;
  late FakeSales sales;
  late MemoryPending memory;
  setUp(() async {
    sales = FakeSales();
    memory = MemoryPending();
    container = ProviderContainer(
      overrides: [
        authUserIdProvider.overrideWithValue(testMember.userId),
        memberProvider.overrideWith((ref) async => testMember),
        salesRepositoryProvider.overrideWithValue(sales),
        pendingSaleStoreProvider.overrideWithValue(memory),
      ],
    );
    await container.read(memberProvider.future);
    await container.read(cartProvider.future);
  });
  tearDown(() => container.dispose());
  test('cart merges quantity and computes exact total', () {
    final c = container.read(cartProvider.notifier);
    c.add(CartLine.product(testProduct, 2, null));
    c.add(CartLine.product(testProduct, 1, null));
    expect(container.read(cartProvider).requireValue.total.cents, 1275);
  });
  test('bulk add and quantity editing preserve all other basket lines', () {
    final c = container.read(cartProvider.notifier);
    c.addMany([
      CartLine.product(testProduct, 5, null),
      const CartLine(
        productId: 'juice',
        name: 'عصير',
        price: Money(300),
        quantity: 5,
      ),
      const CartLine(
        productId: 'cheese',
        name: 'جبن',
        price: Money(1200),
        quantity: 1,
      ),
    ]);
    expect(container.read(cartProvider).requireValue.units, 11);
    c.replace(CartLine.product(testProduct, 3, null));
    expect(
      container.read(cartProvider).requireValue.lines.map((l) => l.quantity),
      [3, 5, 1],
    );
  });
  test('network retry preserves idempotency key and locked payload', () async {
    final c = container.read(cartProvider.notifier);
    c.add(CartLine.product(testProduct, 2, 'batch'));
    sales.error = StateError('network');
    await expectLater(c.checkout(), throwsStateError);
    final key = memory.value!.key;
    expect(
      () => c.add(CartLine.product(testProduct, 1, null)),
      throwsStateError,
    );
    sales.error = null;
    expect(await c.checkout(), 'receipt-1');
    expect(sales.keys, [key, key]);
    expect(memory.value, null);
    expect(container.read(cartProvider).requireValue.lines, isEmpty);
  });
  test('pending request restored after app restart', () async {
    final c = container.read(cartProvider.notifier);
    c.add(CartLine.product(testProduct, 1, null));
    sales.error = StateError('network');
    await expectLater(c.checkout(), throwsStateError);
    final pending = memory.value!;
    container.invalidate(cartProvider);
    final restored = await container.read(cartProvider.future);
    expect(restored.pending!.key, pending.key);
    expect(restored.lines.single.quantity, 1);
  });
  test(
    'uncertain request remains saved when retry permission is revoked',
    () async {
      final c = container.read(cartProvider.notifier);
      c.add(CartLine.product(testProduct, 1, null));
      sales.error = StateError('network');
      await expectLater(c.checkout(), throwsStateError);
      final key = memory.value!.key;
      sales.error = const PostgrestException(
        message: 'Permission revoked',
        code: '42501',
      );
      await expectLater(c.checkout(), throwsA(isA<PostgrestException>()));
      expect(memory.value!.key, key);
      expect(container.read(cartProvider).requireValue.pending!.key, key);
    },
  );
  test('storage failure never issues a sale', () async {
    final c = container.read(cartProvider.notifier);
    c.add(CartLine.product(testProduct, 1, null));
    memory.failWrite = true;
    await expectLater(c.checkout(), throwsStateError);
    expect(sales.keys, isEmpty);
  });
  test('definitive server rollback unlocks cart', () async {
    final c = container.read(cartProvider.notifier);
    c.add(CartLine.product(testProduct, 1, null));
    sales.error = const PostgrestException(
      message: 'Insufficient stock',
      code: 'P0001',
    );
    await expectLater(c.checkout(), throwsA(isA<PostgrestException>()));
    expect(memory.value, null);
    expect(container.read(cartProvider).requireValue.pending, null);
  });
  test('concurrent checkout sends one request', () async {
    final c = container.read(cartProvider.notifier);
    c.add(CartLine.product(testProduct, 1, null));
    final gate = Completer<void>();
    sales.wait = gate.future;
    final first = c.checkout();
    await Future<void>.delayed(Duration.zero);
    await expectLater(c.checkout(), throwsStateError);
    gate.complete();
    await first;
    expect(sales.keys.length, 1);
  });
  test('cart survives member permission refresh', () async {
    final c = container.read(cartProvider.notifier);
    c.add(CartLine.product(testProduct, 2, null));
    container.invalidate(memberProvider);
    await container.read(memberProvider.future);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(cartProvider).requireValue.lines.single.quantity, 2);
  });
  test('products provider exposes repository error', () async {
    final catalog = FakeCatalog()..fail = true;
    final other = ProviderContainer(
      overrides: [
        authUserIdProvider.overrideWithValue(testMember.userId),
        memberProvider.overrideWith((ref) async => testMember),
        catalogRepositoryProvider.overrideWithValue(catalog),
      ],
    );
    addTearDown(other.dispose);
    await other.read(memberProvider.future);
    await expectLater(other.read(productsProvider.future), throwsStateError);
  });
}
