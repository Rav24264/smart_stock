import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_stock/app/app.dart';
import 'package:smart_stock/core/config/app_config.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/features/sales/presentation/cart_controller.dart';
import 'package:smart_stock/features/sales/domain/sales_repository.dart';

import '../test/support/fakes.dart';
import '../test/expiry_ui_test.dart'
    show UiRepository, IdleCatalogSync, SimpleTools;

import 'package:smart_stock/features/expiry/presentation/expiry_providers.dart';
import 'package:smart_stock/features/expiry/presentation/catalog_sync.dart';
import 'package:smart_stock/features/expiry/domain/expiry_entry.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('repository-driven product, batch, cart and receipt workflow', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final auth = FakeAuth();
    final catalog = FakeCatalog();
    final sales = FakeSales();
    final container = ProviderContainer(
      overrides: [
        configProvider.overrideWithValue(
          const AppConfig(
            supabaseUrl: 'https://example.test',
            publishableKey: 'test-public',
          ),
        ),
        authRepositoryProvider.overrideWithValue(auth),
        catalogRepositoryProvider.overrideWithValue(catalog),
        stockToolsProvider.overrideWith(SimpleTools.new),
        catalogSyncProvider.overrideWith2((_) => IdleCatalogSync()),
        expiryRepositoryProvider.overrideWithValue(
          UiRepository()
            ..items.clear()
            ..index = [
              CatalogProduct(
                id: testProduct.id,
                barcode: testProduct.barcode,
                name: testProduct.name,
              ),
            ],
        ),
        salesRepositoryProvider.overrideWithValue(sales),
        pendingSaleStoreProvider.overrideWithValue(MemoryPending()),
        reportRepositoryProvider.overrideWithValue(FakeReports()),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await auth.signals.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SmartStockApp(),
      ),
    );
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.text('ماذا تريد أن تنجز الآن؟')))
        .go('/products');
    await tester.pumpAndSettle();
    expect(find.text('حليب'), findsOneWidget);
    await catalog.addBatch(
      'store',
      'product',
      20,
      DateTime.now().add(const Duration(days: 30)),
      null,
    );
    container.invalidate(batchesProvider);
    await container.read(batchesProvider.future);
    await tester.pumpAndSettle();
    await container.read(batchesProvider.notifier).revalidated;
    expect(container.read(batchesProvider).requireValue.single.remaining, 20);
    await container.read(cartProvider.future);
    container
        .read(cartProvider.notifier)
        .add(CartLine.product(testProduct, 2, null));
    expect(container.read(cartProvider).requireValue.total.cents, 850);
    expect(await container.read(cartProvider.notifier).checkout(), 'receipt-1');
    expect(sales.requests.single.single.quantity, 2);
    expect(container.read(cartProvider).requireValue.lines, isEmpty);
  });
}
