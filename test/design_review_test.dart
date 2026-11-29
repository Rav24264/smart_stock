import 'package:smart_stock/features/records/presentation/record_providers.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_stock/features/expiry/presentation/expiry_providers.dart';
import 'package:smart_stock/features/expiry/presentation/catalog_sync.dart';
import 'package:smart_stock/features/expiry/domain/expiry_entry.dart';

import 'expiry_ui_test.dart' show UiRepository, IdleCatalogSync;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_stock/app/app.dart';
import 'package:smart_stock/core/config/app_config.dart';
import 'package:smart_stock/core/domain/money.dart';
import 'package:smart_stock/core/domain/store_clock.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/features/auth/domain/member.dart';
import 'package:smart_stock/features/auth/domain/registration.dart';
import 'package:smart_stock/features/catalog/domain/product.dart';
import 'package:smart_stock/features/sales/domain/sales_repository.dart';
import 'package:smart_stock/features/reports/domain/report_repository.dart';
import 'package:smart_stock/features/sales/presentation/cart_controller.dart';
import 'package:smart_stock/features/settings/domain/settings_repository.dart';

import 'registration_test.dart' show FakePlatform;
import 'support/fakes.dart';

// All fixtures live in tests. Production screens always use their repositories.
const staff = Member(
  id: 'cashier-member',
  storeId: 'store',
  userId: 'cashier-user',
  name: 'أحمد محمد',
  email: 'cashier@example.test',
  owner: false,
  active: true,
  permissions: {'products.view', 'sales.create', 'sales.view'},
);
const longNameStaff = Member(
  id: 'inventory-member',
  storeId: 'store',
  userId: 'inventory-user',
  name: 'عبد الرحمن محمد عبد الله',
  email: 'inventory-staff@example.test',
  owner: false,
  active: false,
  permissions: {'products.view', 'batches.add'},
);
const designProducts = [
  Product(
    id: 'milk',
    barcode: '628000100001',
    name: 'حليب طازج كامل الدسم',
    category: 'ألبان ومشتقاتها',
    price: Money(750, currency: 'YER'),
    minimumStock: 10,
    status: 'active',
  ),
  Product(
    id: 'rice',
    barcode: '628000100002',
    name: 'أرز بسمتي فاخر طويل الحبة',
    category: 'أرز وحبوب',
    price: Money(4250, currency: 'YER'),
    minimumStock: 8,
    status: 'active',
  ),
  Product(
    id: 'oil',
    barcode: '628000100003',
    name: 'زيت دوار الشمس',
    category: 'زيوت ومعلبات',
    price: Money(1895, currency: 'YER'),
    minimumStock: 5,
    status: 'active',
  ),
  Product(
    id: 'old',
    barcode: '628000100004',
    name: 'عصير برتقال طبيعي',
    category: 'مشروبات',
    price: Money(600, currency: 'YER'),
    minimumStock: 5,
    status: 'archived',
  ),
];

class AdvancedTools extends StockToolsController {
  @override
  bool build() => true;
}

class VisualReports extends FakeReports {
  @override
  Future<List<Map<String, dynamic>>> sales(
    String store,
    DateTime from,
    DateTime to,
  ) async => [
    {
      'id': 'receipt-visual',
      'created_at': '2026-11-25T12:00:00Z',
      'currency_code': 'YER',
      'total': 1500,
      'sale_items': [
        {
          'product_name': 'حليب',
          'quantity': 3,
          'unit_price': 500,
          'line_total': 1500,
        },
      ],
    },
  ];

  @override
  Future<DashboardData> dashboard(String store) async => DashboardData({
    'currency': 'YER',
    'products': 4,
    'stock': 84,
    'today_sales': 1248.5,
    'week_sales': 8642,
    'month_sales': 28470,
    'near_expiry': 2,
    'expired': 1,
    'low_stock': 1,
    'out_of_stock': 1,
    'daily_sales': [
      for (var i = 0; i < 7; i++)
        {
          'day': '2026-11-${16 + i}',
          'total': [820, 1460, 1040, 1680, 950, 1443.5, 1248.5][i],
        },
    ],
  });
}

void main() {
  final boundary = GlobalKey();
  setUpAll(() async {
    final arabic = FontLoader('Cairo')
      ..addFont(rootBundle.load('assets/fonts/Cairo.ttf'));
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait([arabic.load(), icons.load()]);
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> mount(
    WidgetTester tester, {
    double width = 390,
    double height = 844,
    double scale = 1,
    bool login = false,
    bool admin = false,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = FakeAuth(signedIn: !login, member: admin ? null : testMember)
      ..status = AccountStatus(platformAdmin: admin);
    final catalog = FakeCatalog()
      ..items.clear()
      ..items.addAll(designProducts);
    catalog.stock.addAll([
      Batch(
        id: 'milk-batch',
        productId: 'milk',
        productName: designProducts[0].name,
        expiration: storeDate().add(const Duration(days: 10)),
        received: 100,
        remaining: 80,
      ),
      Batch(
        id: 'rice-batch',
        productId: 'rice',
        productName: designProducts[1].name,
        expiration: storeDate().add(const Duration(days: 60)),
        received: 20,
        remaining: 4,
      ),
    ]);
    final c = ProviderContainer(
      overrides: [
        recordActionsProvider.overrideWithValue(FakeRecordActions()),
        stockToolsProvider.overrideWith(AdvancedTools.new),
        catalogSyncProvider.overrideWith2((_) => IdleCatalogSync()),
        expiryRepositoryProvider.overrideWithValue(
          UiRepository()
            ..items.clear()
            ..items.addAll(
              catalog.stock.map(
                (b) => ExpiryEntry(
                  id: b.id,
                  productId: b.productId,
                  origin: 'stock',
                  barcode: designProducts
                      .firstWhere((p) => p.id == b.productId)
                      .barcode,
                  name: b.productName,
                  expiration: b.expiration,
                  quantity: b.remaining,
                ),
              ),
            )
            ..index = designProducts
                .map(
                  (p) => CatalogProduct(
                    id: p.id,
                    barcode: p.barcode,
                    name: p.name,
                    archived: p.status == 'archived',
                    hasBatches: catalog.stock.any((b) => b.productId == p.id),
                  ),
                )
                .toList(),
        ),
        configProvider.overrideWithValue(
          const AppConfig(
            supabaseUrl: 'https://example.test',
            publishableKey: 'test-public',
          ),
        ),
        authRepositoryProvider.overrideWithValue(auth),
        catalogRepositoryProvider.overrideWithValue(catalog),
        reportRepositoryProvider.overrideWithValue(VisualReports()),
        salesRepositoryProvider.overrideWithValue(
          FakeSales()..storeCurrency = 'YER',
        ),
        pendingSaleStoreProvider.overrideWithValue(MemoryPending()),
        employeesProvider.overrideWithBuild(
          (ref, _) async => [testMember, staff, longNameStaff],
        ),
        settingsProvider.overrideWithBuild(
          (ref, _) async => const StoreSettings(
            name: 'متجر الاختبار',
            currency: 'YER',
            currencyRevision: 1,
            days: [30, 7, 0],
            pushEnabled: false,
          ),
        ),
        platformRepositoryProvider.overrideWithValue(FakePlatform()),
      ],
    );
    addTearDown(() async {
      c.dispose();
      await auth.signals.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: RepaintBoundary(
          key: boundary,
          child: MediaQuery.fromView(
            view: tester.view,
            child: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: const SmartStockApp(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> capture(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull, reason: name);
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await render.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = Directory('.local/design')..createSync(recursive: true);
      await File('${directory.path}/$name.png')
          .writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('phone routes, more navigation and real product filtering', (
    tester,
  ) async {
    final c = await mount(tester);
    await capture(tester, 'dashboard-phone');
    c.read(routerProvider).go('/overview');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('حركة المبيعات'));
    await tester.pumpAndSettle();
    await capture(tester, 'dashboard-chart-phone');
    final router = c.read(routerProvider);
    router.go('/products');
    await tester.pumpAndSettle();
    await capture(tester, 'products-phone');
    await tester.tap(find.text('حليب طازج كامل الدسم'));
    await tester.pumpAndSettle();
    await capture(tester, 'organized-product-phone');
    Navigator.of(tester.element(find.text('استلام دفعة'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تصفية الصلاحية'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('خلال 15 يومًا'));
    await tester.pumpAndSettle();
    expect(find.text('زيت دوار الشمس'), findsNothing);
    expect(find.text('حليب طازج كامل الدسم'), findsOneWidget);
    await tester.tap(find.text('المزيد'));
    await tester.pumpAndSettle();
    await capture(tester, 'more-phone');
    expect(find.text('أسعار البيع بالريال اليمني'), findsNothing);
    await tester.tap(find.text('إدارة الموظفين'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/team');
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      3,
    );
    await capture(tester, 'team-phone');
    await tester.tap(find.text('إضافة موظف'));
    await tester.pumpAndSettle();
    await capture(tester, 'employee-editor-phone');
    await tester.tap(find.text('كاشير'));
    await tester.pumpAndSettle();
    final boxes = tester.widgetList<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(boxes.where((b) => b.value == true).length, 3);
    await tester.tap(find.text('رجوع'));
    await tester.pumpAndSettle();
    router.go('/sales');
    await tester.pumpAndSettle();
    await c.read(cartProvider.future);
    c
        .read(cartProvider.notifier)
        .add(CartLine.product(designProducts[0], 2, null));
    c
        .read(cartProvider.notifier)
        .add(CartLine.product(designProducts[1], 1, null));
    await tester.pumpAndSettle();
    await capture(tester, 'sales-phone');
    await tester.tap(find.text('مراجعة الطلب'));
    await tester.pumpAndSettle();
    expect(find.text('تأكيد البيع'), findsOneWidget);
    expect(find.text('57.50 ر.ي'), findsOneWidget);
    expect(find.textContaining('ر.س'), findsNothing);
    await capture(tester, 'sales-review-phone');
    await tester.tap(find.text('تأكيد البيع'));
    await tester.pumpAndSettle();
    expect(find.text('تم تأكيد البيع'), findsOneWidget);
    expect(c.read(cartProvider).requireValue.lines, isEmpty);
    await tester.tap(find.text('بيع جديد'));
    await tester.pumpAndSettle();
    router.go('/reports');
    await tester.pumpAndSettle();
    await capture(tester, 'reports-phone');
    router.go('/alerts');
    await tester.pumpAndSettle();
    await capture(tester, 'alerts-phone');
    router.go('/settings');
    await tester.pumpAndSettle();
    await capture(tester, 'settings-phone');
    await tester.ensureVisible(find.text('تسجيل الخروج'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تسجيل الخروج'));
    await tester.pumpAndSettle();
    await capture(tester, 'sign-out-confirmation-phone');
    await tester.tap(find.byKey(const ValueKey('cancel-sign-out')));
    await tester.pumpAndSettle();
    expect(c.read(authRepositoryProvider).currentUserId, isNotNull);
    router.go('/products/milk');
    await tester.pumpAndSettle();
    await capture(tester, 'product-detail-phone');
    expect(find.byType(NavigationBar), findsNothing);
    await c.read(themeProvider.notifier).set(ThemeMode.dark);
    router.go('/dashboard');
    await tester.pumpAndSettle();
    await capture(tester, 'dashboard-dark-phone');
  });

  testWidgets('legacy product and cart prices stay out of Yemeni UI', (
    tester,
  ) async {
    final c = await mount(tester);
    final catalog = c.read(catalogRepositoryProvider) as FakeCatalog;
    catalog.items
      ..clear()
      ..add(testProduct);
    c.invalidate(productsProvider);
    c.read(routerProvider).go('/products');
    await tester.pumpAndSettle();
    await c.read(productsProvider.notifier).revalidated;
    await tester.pumpAndSettle();
    expect(find.textContaining('ر.س'), findsNothing);
    expect(find.text('4.25 ر.ي'), findsNothing);
    expect(find.text('حدّد السعر اليمني'), findsOneWidget);
    await c.read(cartProvider.future);
    c.read(cartProvider.notifier).add(CartLine.product(testProduct, 2, null));
    c.read(routerProvider).go('/sales?stage=review');
    await tester.pumpAndSettle();
    expect(find.textContaining('ر.س'), findsNothing);
    expect(find.text('8.50 ر.ي'), findsNothing);
    await tester.tap(find.text('تعديل العدد أو اختيار دفعة'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ر.س'), findsNothing);
    expect(find.text('4.25 ر.ي'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'product deletion requires confirmation and keeps recovery visible',
    (tester) async {
      final c = await mount(tester);
      c.read(routerProvider).go('/products');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('خيارات المنتج').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('حذف المنتج'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('رجوع'));
      await tester.pumpAndSettle();
      final records = c.read(recordActionsProvider) as FakeRecordActions;
      expect(records.calls, isEmpty);
      await tester.tap(find.byTooltip('خيارات المنتج').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('حذف المنتج'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تأكيد الحذف'));
      await tester.pumpAndSettle();
      expect(records.calls.length, 1);
      expect(records.calls.single, startsWith('product:'));
      expect(find.text('المنتجات المحذوفة'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sale cancellation asks for a reason before returning stock', (
    tester,
  ) async {
    final c = await mount(tester);
    c.read(routerProvider).go('/reports');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('1,500 ر.ي').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('1,500 ر.ي').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('إلغاء البيع وإرجاع المخزون'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إلغاء البيع وإرجاع المخزون'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إلغاء البيع وإرجاع الكميات'));
    await tester.pumpAndSettle();
    final records = c.read(recordActionsProvider) as FakeRecordActions;
    expect(records.calls, isEmpty);
    expect(find.text('اكتب سببًا واضحًا'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'السبب'),
      'العميل ألغى الطلب',
    );
    await tester.tap(find.text('إلغاء البيع وإرجاع الكميات'));
    await tester.pumpAndSettle();
    expect(records.calls, ['sale:receipt-visual:العميل ألغى الطلب']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('login, registration and system owner layouts', (tester) async {
    await mount(tester, login: true);
    await capture(tester, 'login-phone');
    await tester.ensureVisible(find.text('تسجيل متجر جديد'));
    await tester.tap(find.text('تسجيل متجر جديد'));
    await tester.pumpAndSettle();
    await capture(tester, 'registration-phone');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await mount(tester, admin: true);
    await capture(tester, 'platform-phone');
  });

  testWidgets('large Arabic text fits phone routes and employee editor', (
    tester,
  ) async {
    final c = await mount(tester, width: 360, height: 740, scale: 1.6);
    for (final path in [
      '/dashboard',
      '/products',
      '/team',
      '/reports',
      '/alerts',
      '/settings',
      '/sales',
      '/products/new',
    ]) {
      c.read(routerProvider).go(path);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'large text $path');
    }
    c.read(routerProvider).go('/team');
    await tester.pumpAndSettle();
    await tester.tap(find.text('إضافة موظف'));
    await tester.pumpAndSettle();
    await capture(tester, 'employee-large-text');
    expect(find.text('إنشاء الحساب'), findsOneWidget);
  });

  testWidgets(
    'employee save stays accessible above the keyboard on a small phone',
    (tester) async {
      final c = await mount(tester, width: 320, height: 700);
      c.read(routerProvider).go('/team');
      await tester.pumpAndSettle();
      await tester.tap(find.text('إضافة موظف'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('إنشاء الحساب')).bottom, lessThan(400));
      await capture(tester, 'employee-keyboard-phone');
    },
  );

  testWidgets('tablet uses sidebar navigation', (tester) async {
    await mount(tester, width: 1180, height: 900);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('المزيد'), findsOneWidget);
    await capture(tester, 'dashboard-tablet');
  });
}
