import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/core/domain/money.dart';
import 'package:smart_stock/core/theme/stock_theme.dart';
import 'package:smart_stock/features/catalog/domain/product.dart';
import 'package:smart_stock/features/catalog/presentation/product_form_screen.dart';
import 'package:smart_stock/features/notifications/presentation/alerts_screen.dart';
import 'package:smart_stock/features/records/presentation/record_providers.dart';
import 'package:smart_stock/features/settings/domain/settings_repository.dart';

import 'support/fakes.dart';

class SavedCatalog extends FakeCatalog {
  ProductDraft? saved;
  @override
  Future<String> save(
    String store,
    ProductDraft draft, {
    String? product,
  }) async {
    saved = draft;
    return product ?? 'new';
  }
}

void main() {
  testWidgets(
    'four essential fields and no image picker; save preserves old hidden metadata',
    (tester) async {
      final repo = SavedCatalog();
      const old = Product(
        id: 'p',
        barcode: '123',
        name: 'حليب',
        price: Money(1200, currency: 'YER'),
        minimumStock: 5,
        status: 'active',
        cost: Money(600, currency: 'YER'),
        category: 'ألبان',
        description: 'Old description',
        imagePath: 'store/old.jpg',
        details: {'brand': 'Old brand'},
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            memberProvider.overrideWith((_) async => testMember),
            catalogRepositoryProvider.overrideWithValue(repo),
            settingsProvider.overrideWithBuild(
              (ref, _) async => const StoreSettings(
                name: 'متجر',
                currency: 'YER',
                currencyRevision: 1,
                days: [7, 0],
                pushEnabled: true,
              ),
            ),
          ],
          child: MaterialApp(
            theme: StockTheme.build(Brightness.light),
            home: const ProductFormScreen(product: old),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNWidgets(4));
      expect(find.text('اختيار صورة'), findsNothing);
      expect(find.text('تفاصيل إضافية'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'التنبيه عند انخفاض المخزون إلى'),
        '7',
      );
      await tester.tap(find.text('حفظ المنتج'));
      await tester.pumpAndSettle();
      expect(repo.saved!.minimumStock, 7);
      expect(repo.saved!.imagePath, old.imagePath);
      expect(repo.saved!.cost, old.cost);
      expect(repo.saved!.details, old.details);
      expect(repo.saved!.category, old.category);
      expect(repo.saved!.description, old.description);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'expiry and stock alerts are separated and resolved stock can be reviewed',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            visibleAlertsProvider.overrideWith(
              (_) async => [
                {
                  'id': 'e',
                  'title': 'صلاحية الحليب',
                  'body': 'بعد يومين',
                  'inventory_batches': {'remaining_quantity': 2},
                },
                {
                  'id': 's',
                  'kind': 'low_stock',
                  'title': 'انخفاض العصير',
                  'body': 'متبقي 4',
                  'resolved_at': null,
                },
                {
                  'id': 'o',
                  'kind': 'out_of_stock',
                  'title': 'نفد الجبن سابقًا',
                  'body': 'صفر',
                  'resolved_at': '2026-11-29',
                },
              ],
            ),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: StockTheme.build(Brightness.light),
            home: const Scaffold(body: AlertsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('صلاحية الحليب'), findsOneWidget);
      expect(find.text('انخفاض العصير'), findsNothing);
      await tester.tap(find.text('تنبيهات نفاذ المخزون'));
      await tester.pumpAndSettle();
      expect(find.text('انخفاض العصير'), findsOneWidget);
      expect(find.text('صلاحية الحليب'), findsNothing);
      expect(find.text('نفد الجبن سابقًا'), findsNothing);
      await tester.tap(find.text('كل التنبيهات'));
      await tester.pumpAndSettle();
      expect(find.text('نفد الجبن سابقًا'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
