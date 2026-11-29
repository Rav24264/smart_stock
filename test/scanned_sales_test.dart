import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_stock/core/domain/money.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/core/theme/stock_theme.dart';
import 'package:smart_stock/core/domain/store_clock.dart';
import 'package:smart_stock/core/domain/quantity.dart';
import 'package:smart_stock/features/catalog/domain/product.dart';
import 'package:smart_stock/features/sales/domain/scanned_sale.dart';
import 'package:smart_stock/features/sales/domain/sales_repository.dart';
import 'package:smart_stock/features/sales/presentation/cart_controller.dart';
import 'package:smart_stock/features/sales/presentation/scan_review_screen.dart';

import 'support/fakes.dart';

const scannedProducts = [
  Product(
    id: 'milk',
    barcode: '100',
    name: 'حليب',
    price: Money(400, currency: 'YER'),
    minimumStock: 0,
    status: 'active',
  ),
  Product(
    id: 'juice',
    barcode: '200',
    name: 'عصير',
    price: Money(300, currency: 'YER'),
    minimumStock: 0,
    status: 'active',
  ),
  Product(
    id: 'cheese',
    barcode: '300',
    name: 'جبن',
    price: Money(1200, currency: 'YER'),
    minimumStock: 0,
    status: 'active',
  ),
];
List<Batch> testStock() => [
  for (final p in scannedProducts)
    Batch(
      id: 'batch-${p.id}',
      productId: p.id,
      productName: p.name,
      expiration: storeDate().add(const Duration(days: 30)),
      received: 10,
      remaining: 10,
    ),
];
void main() {
  setUpAll(() async {
    await (FontLoader(
      'Cairo',
    )..addFont(rootBundle.load('assets/fonts/Cairo.ttf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'Arabic and Persian quantities are integers without decimal truncation',
    () {
      expect(parseWholeQuantity('٥'), 5);
      expect(parseWholeQuantity('۱۲'), 12);
      expect(parseWholeQuantity('1.5'), null);
    },
  );
  test('stock and sales stay enabled despite old hidden tools preference', () {
    SharedPreferences.setMockInitialValues({'stock.tools.enabled': false});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(stockToolsProvider), true);
  });
  test('continuous frames and simultaneous barcodes never infer duplicate quantities', () {
    final basket = BarcodeBasket();
    expect(basket.capture(['100', '100', '200', '']), true);
    expect(basket.capture(['100', '200']), false);
    basket.capture(['300']);
    expect(basket.codes, ['100', '200', '300']);
    basket.remove('200');
    basket.capture(['200']);
    expect(basket.codes, ['100', '300']);
  });
  test('capture is bounded to server basket limit', () {
    final basket = BarcodeBasket();
    basket.capture(List.generate(120, (i) => '$i'));
    expect(basket.codes.length, 100);
    expect(basket.full, true);
  });
  test('unknown expired and archived products are excluded from scanning additions', () {
    final stock = testStock();
    final rows = resolveScannedProducts(
      ['100', '100', '404', 'old'],
      [
        ...scannedProducts,
        const Product(
          id: 'old',
          barcode: 'old',
          name: 'Archived',
          price: Money(0, currency: 'YER'),
          minimumStock: 0,
          status: 'archived',
        ),
      ],
      stock,
      [],
      storeDate(),
    );
    expect(rows.length, 3);
    expect(rows.first.available, 10);
    expect(rows.where((r) => r.selectable).length, 1);
    final expired = Batch(
      id: 'expired',
      productId: 'milk',
      productName: 'حليب',
      expiration: storeDate().subtract(const Duration(days: 1)),
      received: 50,
      remaining: 50,
    );
    expect(
      resolveScannedProducts(
        ['100'],
        scannedProducts,
        [expired],
        [],
        storeDate(),
      ).single.selectable,
      false,
    );
  });
  test('specific physical batch selection is retained by scan lookup', () {
    final line = CartLine.product(scannedProducts.first, 2, 'batch-milk');
    final row = resolveScannedProducts(
      ['100'],
      scannedProducts,
      testStock(),
      [line],
      storeDate(),
    ).single;
    expect(row.existing!.batchId, 'batch-milk');
    expect(row.available, 10);
  });
  test('bulk merge is atomic when a later line conflicts', () {
    final original = [CartLine.product(scannedProducts.first, 2, 'batch-milk')];
    expect(
      () => mergeCartLines(original, [
        CartLine.product(scannedProducts[1], 5, null),
        CartLine.product(scannedProducts.first, 1, null),
      ]),
      throwsStateError,
    );
    expect(original.length, 1);
    expect(original.first.quantity, 2);
  });
  test('quantity validation matches the SQL limit and stock boundary', () {
    expect(() => validateSaleQuantity(11, 10), throwsFormatException);
    expect(() => validateSaleQuantity(1000001, 2000000), throwsFormatException);
    expect(() => validateSaleQuantity(0, 10), throwsFormatException);
    validateSaleQuantity(10, 10);
  });
  testWidgets(
    'employee reviews 5 milk 5 juice 1 cheese as one 11 unit basket',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = FakeCatalog()
        ..items.clear()
        ..items.addAll(scannedProducts)
        ..stock.addAll(testStock());
      final c = ProviderContainer(
        overrides: [
          authUserIdProvider.overrideWithValue(testMember.userId),
          memberProvider.overrideWith((_) async => testMember),
          catalogRepositoryProvider.overrideWithValue(catalog),
          pendingSaleStoreProvider.overrideWithValue(MemoryPending()),
          salesRepositoryProvider.overrideWithValue(
            FakeSales()..storeCurrency = 'YER',
          ),
        ],
      );
      addTearDown(c.dispose);
      await c.read(memberProvider.future);
      await c.read(cartProvider.future);
      final preview = GlobalKey();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: StockTheme.build(Brightness.light),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => RepaintBoundary(
                        key: preview,
                        child: const ScanReviewScreen(
                          codes: ['100', '200', '300'],
                        ),
                      ),
                    ),
                  ),
                  child: const Text('ابدأ'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ابدأ'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(3));
      await tester.enterText(find.byType(TextField).at(0), '5');
      await tester.enterText(find.byType(TextField).at(1), '5');
      await tester.enterText(find.byType(TextField).at(2), '1');
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await Directory('.local/design').create(recursive: true);
        final render =
            preview.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final shot = await render.toImage(pixelRatio: 1.5);
        final png = await shot.toByteData(format: ui.ImageByteFormat.png);
        await File('.local/design/sales-quantity-review.png')
            .writeAsBytes(png!.buffer.asUint8List());
        shot.dispose();
      });
      await tester.tap(find.text('متابعة إلى السلة'));
      await tester.pumpAndSettle();
      final cart = c.read(cartProvider).requireValue;
      expect(cart.lines.map((l) => l.quantity), [5, 5, 1]);
      expect(cart.units, 11);
      expect(cart.total.cents, 4700);
      expect(cart.pending, null);
      expect(tester.takeException(), isNull);
    },
  );
}
