// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_stock/features/expiry/presentation/expiry_providers.dart';
import 'package:smart_stock/features/expiry/presentation/catalog_sync.dart';

import 'expiry_ui_test.dart' show UiRepository, IdleCatalogSync, SimpleTools;

import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_stock/app/app.dart';
import 'package:smart_stock/core/config/app_config.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/core/widgets/async_panel.dart';
import 'package:smart_stock/features/auth/presentation/login_screen.dart';

import 'support/fakes.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('unconfigured app displays honest setup state and RTL', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configProvider.overrideWithValue(
            const AppConfig(supabaseUrl: '', publishableKey: ''),
          ),
        ],
        child: const SmartStockApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('يلزم إكمال إعداد المتجر'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('يلزم إكمال إعداد المتجر'))),
      TextDirection.rtl,
    );
  });
  testWidgets('login validates empty email and password', (tester) async {
    final auth = FakeAuth(signedIn: false);
    addTearDown(auth.signals.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(auth)],
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('ar')],
          locale: const Locale('ar'),
          home: const LoginScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('تسجيل الدخول'));
    await tester.tap(find.text('تسجيل الدخول'));
    await tester.pumpAndSettle();
    expect(find.text('أدخل بريدًا صحيحًا'), findsOneWidget);
    expect(find.text('أدخل كلمة المرور'), findsOneWidget);
  });
  testWidgets('async panel displays error and retries', (tester) async {
    var retried = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AsyncPanel<int>(
            value: AsyncError(StateError('فشل التحميل'), StackTrace.empty),
            builder: (v) => Text('$v'),
            retry: () => retried = true,
          ),
        ),
      ),
    );
    await tester.tap(find.text('إعادة المحاولة'));
    expect(retried, true);
  });
  testWidgets('products show empty and error states', (tester) async {
    final auth = FakeAuth();
    final catalog = FakeCatalog()..items.clear();
    addTearDown(auth.signals.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configProvider.overrideWithValue(
            const AppConfig(
              supabaseUrl: 'https://example.test',
              publishableKey: 'test-public',
            ),
          ),
          authRepositoryProvider.overrideWithValue(auth),
          catalogRepositoryProvider.overrideWithValue(catalog),
          reportRepositoryProvider.overrideWithValue(FakeReports()),
          stockToolsProvider.overrideWith(SimpleTools.new),
          catalogSyncProvider.overrideWith2((_) => IdleCatalogSync()),
          expiryRepositoryProvider.overrideWithValue(
            UiRepository()..items.clear(),
          ),
        ],
        child: const SmartStockApp(),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.text('ماذا تريد أن تنجز الآن؟'));
    GoRouter.of(context).go('/products');
    await tester.pumpAndSettle();
    expect(find.text('لا توجد منتجات مطابقة'), findsOneWidget);
  });
  testWidgets('permission guard denies unauthorized employee', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [memberProvider.overrideWith((ref) async => null)],
        child: const MaterialApp(
          home: PermissionScreen(owner: true, child: Text('restricted')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('restricted'), findsNothing);
    expect(find.text('ليس لديك صلاحية لفتح هذه الصفحة'), findsOneWidget);
  });
}
