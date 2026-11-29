import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_stock/app/app.dart';
import 'package:smart_stock/core/config/app_config.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/core/theme/stock_theme.dart';
import 'package:smart_stock/features/expiry/domain/expiry_entry.dart';
import 'package:smart_stock/features/expiry/domain/expiry_repository.dart';
import 'package:smart_stock/features/expiry/presentation/catalog_sync.dart';
import 'package:smart_stock/features/expiry/presentation/expiry_providers.dart';
import 'package:smart_stock/features/expiry/presentation/expiry_screen.dart';
import 'package:smart_stock/features/settings/domain/settings_repository.dart';

import 'expiry_ui_test.dart'
    show UiRepository, IdleCatalogSync, LocalNotifications;
import 'support/fakes.dart';

const backupScope = ExpiryScope(
  project: 'https://example.test',
  user: 'user',
  store: 'store',
  name: 'متجر الاختبار',
);

class BackupDocuments implements DocumentAdapter {
  BackupDocuments(this.contents);
  final Uint8List contents;
  Future<Uint8List?>? selection;
  Future<Uint8List>? localSelection;
  Object? readError;
  bool? lastDrive;
  bool failSafetyBackup = false;
  int safetyBackups = 0;
  @override
  Future<Uint8List?> open({bool drive = false}) async {
    lastDrive = drive;
    if (readError != null) throw readError!;
    return selection == null ? contents : await selection;
  }

  @override
  Future<List<String>> localBackups() async => ['/backups/SmartStock.json'];
  @override
  Future<Uint8List> readLocal(String path) async {
    if (readError != null) throw readError!;
    return localSelection == null ? contents : await localSelection!;
  }

  @override
  Future<String?> save(
    Uint8List bytes,
    String name,
    String mime, {
    bool drive = false,
  }) async => '/backups/$name';
  @override
  Future<String> saveLocal(Uint8List bytes, String name) async {
    safetyBackups++;
    if (failSafetyBackup) throw StateError('تعذر إنشاء نسخة الأمان');
    return '/backups/$name';
  }
}

class RestoreRepository extends UiRepository {
  int restores = 0;
  @override
  Future<void> restore(
    ExpiryScope scope,
    RestorePreview preview,
    RestoreMode mode,
  ) async {
    restores++;
  }
}

void main() {
  late RestoreRepository repo;
  late BackupDocuments documents;
  setUp(() async {
    repo = RestoreRepository();
    documents = BackupDocuments(await repo.backup(backupScope));
  });

  Future<void> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authUserIdProvider.overrideWithValue(backupScope.user),
          memberProvider.overrideWith((_) async => testMember),
          settingsProvider.overrideWithBuild(
            (ref, _) async => const StoreSettings(
              name: 'متجر الاختبار',
              currency: 'YER',
              currencyRevision: 1,
              days: [30, 7, 0],
              pushEnabled: false,
            ),
          ),
          expiryRepositoryProvider.overrideWithValue(repo),
          expiryNotificationsProvider.overrideWithValue(LocalNotifications()),
          documentsProvider.overrideWithValue(documents),
          catalogSyncProvider.overrideWith2((_) => IdleCatalogSync()),
        ],
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: StockTheme.build(Brightness.light),
          home: const ExpiryBackupScreen(scope: backupScope),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a local saved backup opens a validated preview without restoring anything',
    (tester) async {
      await show(tester);
      await tester.ensureVisible(find.text('SmartStock.json'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SmartStock.json'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('مراجعة النسخة قبل الاستعادة'), findsOneWidget);
      expect(find.textContaining('2 دفعات'), findsOneWidget);
      expect(repo.restores, 0);
      await tester.ensureVisible(find.text('إغلاق المعاينة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إغلاق المعاينة'));
      await tester.pumpAndSettle();
      expect(repo.restores, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('restoring needs an explicit confirmation after the preview', (
    tester,
  ) async {
    await show(tester);
    await tester.ensureVisible(find.text('SmartStock.json'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SmartStock.json'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('دمج البيانات'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('دمج البيانات'));
    await tester.pumpAndSettle();
    expect(repo.restores, 0);
    expect(find.text('تأكيد الدمج'), findsOneWidget);
    await tester.tap(find.text('رجوع').last);
    await tester.pumpAndSettle();
    expect(repo.restores, 0);
    expect(find.text('مراجعة النسخة قبل الاستعادة'), findsOneWidget);
  });

  testWidgets('confirmed merge executes once and reports local completion', (
    tester,
  ) async {
    await show(tester);
    await tester.ensureVisible(find.text('SmartStock.json'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SmartStock.json'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('دمج البيانات'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('دمج البيانات'));
    await tester.pumpAndSettle();
    expect(repo.restores, 0);
    await tester.tap(find.text('تأكيد الدمج'));
    await tester.pumpAndSettle();
    expect(repo.restores, 1);
    expect(documents.safetyBackups, 0);
    expect(find.text('مراجعة النسخة قبل الاستعادة'), findsNothing);
    expect(find.textContaining('اكتملت الاستعادة المحلية'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('replacement cannot run when creating its safety backup fails', (
    tester,
  ) async {
    documents.failSafetyBackup = true;
    await show(tester);
    await tester.ensureVisible(find.text('SmartStock.json'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SmartStock.json'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('استبدال بيانات الصلاحية'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('استبدال بيانات الصلاحية'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تأكيد الاستبدال'));
    await tester.pumpAndSettle();
    expect(documents.safetyBackups, 1);
    expect(repo.restores, 0);
    expect(find.text('تعذر إنشاء نسخة الأمان'), findsWidgets);
    expect(find.text('مراجعة النسخة قبل الاستعادة'), findsOneWidget);
  });

  testWidgets(
    'a stalled local read times out visibly and allows another attempt',
    (tester) async {
      final stalled = Completer<Uint8List>();
      documents.localSelection = stalled.future;
      await show(tester);
      await tester.ensureVisible(find.text('SmartStock.json'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SmartStock.json'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('backup-progress')), findsOneWidget);
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('backup-progress')), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
      await tester.tap(find.text('إغلاق'));
      await tester.pumpAndSettle();
      documents.localSelection = null;
      stalled.complete(documents.contents);
      await tester.ensureVisible(find.text('SmartStock.json'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SmartStock.json'));
      await tester.pumpAndSettle();
      expect(find.text('مراجعة النسخة قبل الاستعادة'), findsOneWidget);
      expect(repo.restores, 0);
    },
  );

  testWidgets(
    'read failure is visible immediately without scrolling for a result',
    (tester) async {
      documents.readError = StateError('تعذرت قراءة النسخة المختارة');
      await show(tester);
      final button = find.text('استعادة من Google Drive');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text('تعذرت قراءة النسخة المختارة'),
        ),
        findsOneWidget,
      );
      expect(repo.restores, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a backup from another store is rejected visibly before any restore action',
    (tester) async {
      documents = BackupDocuments(
        await repo.backup(
          const ExpiryScope(
            project: 'https://example.test',
            user: 'user',
            store: 'another-store',
            name: 'Other',
          ),
        ),
      );
      await show(tester);
      await tester.ensureVisible(find.text('SmartStock.json'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SmartStock.json'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text('النسخة تخص متجرًا أو مشروعًا آخر'),
        ),
        findsOneWidget,
      );
      expect(find.text('مراجعة النسخة قبل الاستعادة'), findsNothing);
      expect(repo.restores, 0);
    },
  );

  testWidgets(
    'an empty selected file is an explicit failure rather than silent cancellation',
    (tester) async {
      documents = BackupDocuments(Uint8List(0));
      await show(tester);
      final button = find.text('استعادة من Google Drive');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('ملف النسخة فارغ'), findsWidgets);
      expect(find.text('مراجعة النسخة قبل الاستعادة'), findsNothing);
      expect(repo.restores, 0);
    },
  );

  testWidgets(
    'Drive picker cancellation has a visible outcome and unlocks restore buttons',
    (tester) async {
      documents.selection = Future.value(null);
      await show(tester);
      final button = find.text('استعادة من Google Drive');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('لم يتم اختيار ملف'), findsWidgets);
      expect(find.text('مراجعة النسخة قبل الاستعادة'), findsNothing);
      expect(repo.restores, 0);
    },
  );

  testWidgets(
    'a real root navigation flow keeps the backup page when returning from the picker',
    (tester) async {
      final auth = FakeAuth();
      final selection = Completer<Uint8List?>();
      documents.selection = selection.future;
      final c = ProviderContainer(
        overrides: [
          configProvider.overrideWithValue(
            const AppConfig(
              supabaseUrl: 'https://example.test',
              publishableKey: 'test',
            ),
          ),
          authRepositoryProvider.overrideWithValue(auth),
          catalogRepositoryProvider.overrideWithValue(FakeCatalog()),
          reportRepositoryProvider.overrideWithValue(FakeReports()),
          settingsProvider.overrideWithBuild(
            (ref, _) async => const StoreSettings(
              name: 'متجر الاختبار',
              currency: 'YER',
              currencyRevision: 1,
              days: [30, 7, 0],
              pushEnabled: false,
            ),
          ),
          expiryRepositoryProvider.overrideWithValue(repo),
          expiryNotificationsProvider.overrideWithValue(LocalNotifications()),
          documentsProvider.overrideWithValue(documents),
          catalogSyncProvider.overrideWith2((_) => IdleCatalogSync()),
        ],
      );
      addTearDown(() async {
        c.dispose();
        await auth.signals.close();
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(container: c, child: const SmartStockApp()),
      );
      await tester.pumpAndSettle();
      c.read(routerProvider).go('/more');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('النسخ الاحتياطي والاستعادة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('النسخ الاحتياطي والاستعادة'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('استعادة من Google Drive'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('استعادة من Google Drive'));
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      selection.complete(documents.contents);
      await tester.pump(const Duration(milliseconds: 400));
      expect(documents.lastDrive, isTrue);
      expect(find.text('مراجعة النسخة قبل الاستعادة'), findsOneWidget);
      expect(repo.restores, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
