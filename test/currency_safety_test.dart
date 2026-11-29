import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_stock/core/domain/money.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/core/cache/read_codecs.dart';
import 'package:smart_stock/features/catalog/domain/product.dart';
import 'package:smart_stock/features/sales/domain/sales_repository.dart';
import 'package:smart_stock/features/sales/domain/scanned_sale.dart';
import 'package:smart_stock/features/sales/presentation/cart_controller.dart';

import 'support/fakes.dart';

void main() {
  test('money never mixes currencies and formats Yemeni integers clearly', () {
    expect(
      () => const Money(100, currency: 'YER') + const Money(100),
      throwsFormatException,
    );
    expect(const Money(150000, currency: 'YER').display, '1,500 ر.ي');
    expect(const Money(150, currency: 'YER').display, '1.50 ر.ي');
    expect(const Money(150).display, '1.50 ر.س');
  });
  test('legacy stored pending lines retain their actual Saudi currency', () {
    final restored = CartLine.fromJson({
      'product_id': 'p',
      'name': 'Legacy',
      'price': '4.25',
      'quantity': 2,
    });
    expect(restored.price.currency, 'SAR');
    expect(restored.toJson()['currency'], 'SAR');
  });
  test('product cache preserves current and archived price currencies', () {
    final p = Product(
      id: 'p',
      barcode: '1',
      name: 'صنف',
      price: const Money(50000, currency: 'YER'),
      cost: const Money(200),
      minimumStock: 0,
      status: 'active',
      previousSaudiPrice: const Money(400),
    );
    final raw = productCodec.encode([p]);
    final restored = productCodec.decode(raw).single;
    expect(restored.price.currency, 'YER');
    expect(restored.cost!.currency, 'SAR');
    expect(restored.previousSaudiPrice!.cents, 400);
  });
  test(
    'Saudi and unconfirmed prices cannot enter a new Yemeni scanned sale',
    () {
      final rows = resolveScannedProducts(
        ['1'],
        const [
          Product(
            id: 'p',
            barcode: '1',
            name: 'قديم',
            price: Money(400),
            minimumStock: 0,
            status: 'active',
          ),
        ],
        [],
        [],
        DateTime(2026),
      );
      expect(rows.single.selectable, false);
      expect(
        () => mergeCartLines(
          [
            const CartLine(
              productId: 'a',
              name: 'A',
              price: Money(1, currency: 'YER'),
              quantity: 1,
            ),
          ],
          [
            const CartLine(
              productId: 'b',
              name: 'B',
              price: Money(1),
              quantity: 1,
            ),
          ],
        ),
        throwsStateError,
      );
    },
  );
  for (final known in [false, true]) {
    test(
      'old pending request ${known ? 'recovers receipt' : 'resolves missing'} without another sale',
      () async {
        final memory = MemoryPending()
          ..value = PendingSale(
            key: 'old',
            store: testMember.storeId,
            user: testMember.userId,
            lines: [CartLine.product(testProduct, 2, null)],
          );
        final sales = FakeSales()
          ..storeCurrency = 'YER'
          ..knownReceipt = known ? 'old-receipt' : null;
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
        if (known) {
          expect(await c.read(cartProvider.notifier).checkout(), 'old-receipt');
          expect(c.read(cartProvider).requireValue.lines, isEmpty);
        } else {
          await expectLater(
            c.read(cartProvider.notifier).checkout(),
            throwsStateError,
          );
          expect(c.read(cartProvider).requireValue.lines.single.quantity, 2);
          expect(c.read(cartProvider).requireValue.pending, null);
        }
        expect(memory.value, null);
        expect(sales.keys, isEmpty);
      },
    );
  }
}
