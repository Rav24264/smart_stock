import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/features/auth/domain/member.dart';
import 'package:smart_stock/features/sales/domain/sales_repository.dart';
import 'package:smart_stock/features/sales/presentation/cart_controller.dart';

import 'support/fakes.dart';

class HeldCurrencySales extends FakeSales {
  final currencyGate = Completer<String>();
  @override
  Future<String> currency(String store) => currencyGate.future;
}

void main() {
  late ProviderContainer container;
  late MemoryPending memory;
  late FakeSales sales;
  String? session;
  Member? member;

  Future<void> open(FakeSales repository) async {
    session = testMember.userId;
    member = testMember;
    memory = MemoryPending();
    sales = repository;
    container = ProviderContainer(
      overrides: [
        authUserIdProvider.overrideWith((ref) => session),
        memberProvider.overrideWith((ref) async => member),
        salesRepositoryProvider.overrideWithValue(sales),
        pendingSaleStoreProvider.overrideWithValue(memory),
      ],
    );
    addTearDown(container.dispose);
    await container.read(memberProvider.future);
    await container.read(cartProvider.future);
    container
        .read(cartProvider.notifier)
        .add(CartLine.product(testProduct, 2, null));
  }

  test(
    'removing a line is blocked while checkout is still fetching currency',
    () async {
      final held = HeldCurrencySales();
      await open(held);
      final controller = container.read(cartProvider.notifier);
      final checkout = controller.checkout();
      expect(memory.value, isNull);
      expect(() => controller.remove(testProduct.id), throwsStateError);
      expect(container.read(cartProvider).requireValue.units, 2);
      held.currencyGate.complete('SAR');
      expect(await checkout, 'receipt-1');
      expect(sales.requests.single.single.quantity, 2);
    },
  );

  test(
    'logout before currency returns never saves or sends the old basket',
    () async {
      final held = HeldCurrencySales();
      await open(held);
      final result = expectLater(
        container.read(cartProvider.notifier).checkout(),
        throwsStateError,
      );
      session = null;
      container.invalidate(authUserIdProvider);
      expect((await container.read(cartProvider.future)).lines, isEmpty);
      held.currencyGate.complete('SAR');
      await result;
      expect(sales.keys, isEmpty);
      expect(memory.value, isNull);
    },
  );

  test('late server response cannot overwrite logged out state or discard recovery', () async {
    await open(FakeSales());
    final gate = Completer<void>();
    sales.wait = gate.future;
    final result = expectLater(
      container.read(cartProvider.notifier).checkout(),
      throwsStateError,
    );
    await Future<void>.delayed(Duration.zero);
    final pending = memory.value!;
    session = null;
    container.invalidate(authUserIdProvider);
    expect((await container.read(cartProvider.future)).lines, isEmpty);
    gate.complete();
    await result;
    expect(container.read(cartProvider).requireValue.receipt, isNull);
    expect(memory.value!.key, pending.key);
    session = testMember.userId;
    container.invalidate(authUserIdProvider);
    expect(
      (await container.read(cartProvider.future)).pending!.key,
      pending.key,
    );
    expect(sales.keys, [pending.key]);
  });

  test(
    'a pending sale for a different store is kept and never resubmitted',
    () async {
      await open(FakeSales());
      memory.value = PendingSale(
        key: 'keep',
        user: testMember.userId,
        store: 'other-store',
        lines: [CartLine.product(testProduct, 1, null)],
      );
      container.invalidate(cartProvider);
      await expectLater(container.read(cartProvider.future), throwsStateError);
      expect(memory.value!.key, 'keep');
      expect(sales.keys, isEmpty);
    },
  );

  test(
    'store changes invalidate an in-flight checkout even for the same user',
    () async {
      final held = HeldCurrencySales();
      await open(held);
      final result = expectLater(
        container.read(cartProvider.notifier).checkout(),
        throwsStateError,
      );
      member = const Member(
        id: 'second-membership',
        storeId: 'second-store',
        userId: 'user',
        name: 'مالك آخر',
        email: 'owner@example.test',
        owner: true,
        active: true,
        permissions: {},
      );
      container.invalidate(memberProvider);
      await container.read(memberProvider.future);
      expect((await container.read(cartProvider.future)).lines, isEmpty);
      held.currencyGate.complete('SAR');
      await result;
      expect(sales.keys, isEmpty);
    },
  );

  test('a disposed cart does not issue a delayed sale', () async {
    final held = HeldCurrencySales();
    await open(held);
    final result = expectLater(
      container.read(cartProvider.notifier).checkout(),
      throwsStateError,
    );
    container.dispose();
    held.currencyGate.complete('SAR');
    await result;
    expect(sales.keys, isEmpty);
  });
}
