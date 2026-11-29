import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/core/theme/stock_theme.dart';
import 'package:smart_stock/features/expiry/domain/expiry_entry.dart';
import 'package:smart_stock/features/expiry/domain/expiry_repository.dart';
import 'package:smart_stock/features/expiry/data/sqlite_expiry_repository.dart';
import 'package:smart_stock/features/expiry/presentation/expiry_providers.dart';
import 'package:smart_stock/features/expiry/presentation/unified_catalog_screen.dart';
import 'package:smart_stock/features/expiry/presentation/catalog_sync.dart';

import 'expiry_workspace_test.dart' show Remote, scope, entry;

// Presentation fixtures only. Real persistence and sync are tested separately.
class UiRepository extends SqliteExpiryRepository {
  UiRepository() : super(() => throw UnimplementedError(), Remote());
  final items = [entry(1), entry(2, name: 'تمر المدينة')];
  List<CatalogProduct> index = [];
  @override
  Future<List<ExpiryEntry>> entries(ExpiryScope scope) async => items;
  @override
  Future<List<CatalogProduct>> products(ExpiryScope scope) async => index;
  @override
  Future<void> remember(ExpiryScope scope) async {}
  @override
  Future<void> sync(ExpiryScope scope) async {
    throw StateError('offline');
  }

  @override
  Future<List<int>> notificationDays(ExpiryScope scope) async => [30, 15, 7, 0];
  @override
  Future<void> close() async {}
}

class LocalNotifications implements ExpiryNotificationAdapter {
  @override
  Future<bool> permitted() async => false;
  @override
  Future<bool> enabled(ExpiryScope scope) async => false;
  @override
  Future<void> update(
    ExpiryScope scope,
    List<ExpiryEntry> entries,
    List<int> days,
    bool enabled,
  ) async {}
  @override
  Future<void> clear() async {}
}

class SimpleTools extends StockToolsController {
  @override
  bool build() => false;
}

class AdvancedTools extends StockToolsController {
  @override
  bool build() => true;
}

class IdleCatalogSync extends CatalogSyncController {
  IdleCatalogSync() : super(scope);
  @override
  CatalogSyncState build() =>
      const CatalogSyncState(message: 'محفوظة على الجهاز');
  @override
  Future<void> sync() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUpAll(() async {
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    final loader = FontLoader('Cairo')
      ..addFont(rootBundle.load('assets/fonts/Cairo.ttf'));
    await loader.load();
    await Directory('.local/design').create(recursive: true);
  });
  testWidgets(
    'offline expiry screen filters stored rows and opens populated editor',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = UiRepository();
      final boundary = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authUserIdProvider.overrideWithValue(scope.user),
            stockToolsProvider.overrideWith(SimpleTools.new),
            catalogSyncProvider.overrideWith2((_) => IdleCatalogSync()),
            expiryRepositoryProvider.overrideWithValue(repo),
            expiryNotificationsProvider.overrideWithValue(LocalNotifications()),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: StockTheme.build(Brightness.light),
            home: RepaintBoundary(
              key: boundary,
              child: const UnifiedCatalogScreen(scope: scope, offline: true),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();
      expect(find.text('دفتر الصلاحية'), findsNothing);
      expect(find.text('المنتجات'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.enterText(find.byType(TextField).first, '6281');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('حليب'), findsOneWidget);
      expect(find.text('تمر المدينة'), findsNothing);
      await tester.ensureVisible(find.text('حليب'));
      await tester.pumpAndSettle();
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await render.toImage(pixelRatio: 1.5);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('.local/design/expiry-offline.png')
            .writeAsBytes(png!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('حليب'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('حليب'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('تعديل الدفعة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تعديل الدفعة'));
      await tester.pumpAndSettle();
      expect(find.text('تعديل الدفعة'), findsOneWidget);
      expect(find.text('حفظ'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(repo.close);
    },
  );
}
