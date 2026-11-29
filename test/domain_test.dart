import 'package:flutter_test/flutter_test.dart';
import 'package:smart_stock/core/domain/money.dart';
import 'package:smart_stock/features/auth/domain/auth_repository.dart';
import 'package:smart_stock/features/auth/domain/member.dart';
import 'package:smart_stock/features/catalog/domain/catalog_repository.dart';
import 'package:smart_stock/features/catalog/domain/product.dart';
import 'package:smart_stock/features/sales/domain/sales_repository.dart';

import 'support/fakes.dart';

void main() {
  test('money avoids floating point rounding', () {
    expect((Money.parse('0.10') + Money.parse('0.20')).decimal, '0.30');
    expect((Money.parse('4.25') * 12).decimal, '51.00');
  });
  test('Arabic keyboard prices preserve exact minor units', () {
    expect(Money.parse('٥٠٠٫٢٥', currency: 'YER').cents, 50025);
    expect(Money.parse('۱۲۵۰.۵۰', currency: 'YER').decimal, '1250.50');
    expect(() => Money.parse('1,500'), throwsFormatException);
  });
  test('large monetary inputs are rejected before native integer overflow', () {
    expect(Money.parse('999999999999.99').cents, 99999999999999);
    expect(() => Money.parse('1000000000000'), throwsFormatException);
    expect(() => Money.parse('18446744073709551616'), throwsFormatException);
  });
  test('money rejects invalid precision and negative values', () {
    for (final v in ['1.999', '-2', 'NaN', '1e5', '']) {
      expect(() => Money.parse(v), throwsFormatException);
    }
  });
  test('disabled owner has no permissions', () {
    const m = Member(
      id: '1',
      storeId: 's',
      userId: 'u',
      name: 'Owner',
      email: 'e',
      owner: true,
      active: false,
      permissions: {},
    );
    expect(m.can('sales.create'), false);
  });
  test('employee receives only assigned permissions', () {
    const m = Member(
      id: '1',
      storeId: 's',
      userId: 'u',
      name: 'Employee',
      email: 'e',
      owner: false,
      active: true,
      permissions: {'products.view'},
    );
    expect(m.can('products.view'), true);
    expect(m.can('products.edit'), false);
  });
  test('product validates barcode and minimum stock', () {
    expect(
      () => const ProductDraft(
        barcode: '',
        name: 'Milk',
        price: Money(10),
        minimumStock: 0,
      ).validate(),
      throwsFormatException,
    );
  });
  test('batch expiry uses date boundary', () {
    final b = Batch(
      id: 'b',
      productId: 'p',
      productName: 'Milk',
      expiration: DateTime(2026, 12, 10),
      received: 3,
      remaining: 3,
    );
    expect(b.expiredAt(DateTime(2026, 12, 10, 23)), false);
    expect(b.expiredAt(DateTime(2026, 12, 11)), true);
  });
  test('login use case rejects missing credentials', () {
    expect(() => Login(FakeAuth())('bad', ''), throwsFormatException);
  });
  test('add batch use case rejects zero quantity', () {
    expect(
      () => AddBatch(FakeCatalog())('s', 'p', 0, DateTime(2027), null),
      throwsFormatException,
    );
  });
  test('sale use case rejects duplicate products', () {
    const l = CartLine(
      productId: 'p',
      name: 'Milk',
      price: Money(1),
      quantity: 1,
    );
    expect(
      () => SubmitSale(FakeSales())(
        const PendingSale(key: 'k', store: 's', user: 'u', lines: [l, l]),
      ),
      throwsFormatException,
    );
  });
  test('pending sale round trip preserves actual batch and request', () {
    const p = PendingSale(
      key: 'k',
      store: 's',
      user: 'u',
      lines: [
        CartLine(
          productId: 'p',
          name: 'Milk',
          price: Money(425),
          quantity: 3,
          batchId: 'batch',
        ),
      ],
    );
    final restored = PendingSale.fromJson(p.toJson());
    expect(restored.lines.single.request, {
      'product_id': 'p',
      'quantity': 3,
      'batch_id': 'batch',
    });
    expect(restored.lines.single.total.cents, 1275);
  });
}
