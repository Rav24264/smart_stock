import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_stock/features/expiry/presentation/expiry_providers.dart';
import 'package:smart_stock/features/expiry/presentation/catalog_sync.dart';

import 'expiry_ui_test.dart' show UiRepository, IdleCatalogSync;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:smart_stock/app/app.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/core/config/app_config.dart';
import 'package:smart_stock/features/auth/domain/registration.dart';
import 'package:smart_stock/features/auth/data/supabase_auth_repository.dart';
import 'package:smart_stock/features/platform/domain/platform_repository.dart';
import 'package:smart_stock/features/platform/domain/admin_store.dart';
import 'package:smart_stock/features/team/domain/team_repository.dart';
import 'package:smart_stock/features/team/data/supabase_team_repository.dart';
import 'package:smart_stock/features/team/presentation/team_screen.dart';
import 'package:smart_stock/features/auth/domain/member.dart';

import 'support/fakes.dart';

StoreApplication application(ApplicationStatus status) => StoreApplication(
  id: 'application',
  name: 'صاحب المتجر',
  email: 'owner@example.test',
  storeName: 'متجر جديد',
  status: status,
  createdAt: DateTime(2026, 11, 22),
);

class FakePlatform implements PlatformRepository {
  bool? decision;
  List<StoreApplication> rows = [application(ApplicationStatus.pending)];
  @override
  Future<List<StoreApplication>> applications() async => rows;
  @override
  Future<List<AdminStore>> stores() async => [];
  @override
  Future<void> setStoreActive(String store, {required bool active}) async {}
  @override
  Future<String> beginStorePurge(String store, String confirmation) async =>
      'job';
  @override
  Future<StorePurgeProgress> continueStorePurge(String job) async =>
      const StorePurgeProgress(PurgeStage.complete);
  @override
  Future<void> review(
    String id, {
    required bool approve,
    String? reason,
  }) async {
    decision = approve;
    rows = [
      application(
        approve ? ApplicationStatus.approved : ApplicationStatus.rejected,
      ),
    ];
  }
}

class FakeTeam implements TeamRepository {
  String? createdEmail, createdPassword;
  @override
  Future<List<Member>> employees(String store) async => [];
  @override
  Future<void> create(
    String store,
    String name,
    String email,
    String password,
    Set<String> permissions,
  ) async {
    createdEmail = email;
    createdPassword = password;
  }

  @override
  Future<void> update(
    String store,
    Member member,
    String name,
    bool active,
    Set<String> permissions,
  ) async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('registration validates credentials without trusting client role', () {
    expect(
      () => const OwnerRegistration(
        name: 'Owner',
        storeName: 'Market',
        email: 'a@example.test',
        password: 'short',
      ).validate(),
      throwsFormatException,
    );
    const valid = OwnerRegistration(
      name: 'Owner',
      storeName: 'Market',
      email: 'A@example.test',
      password: 'test-only-input-42',
    );
    valid.validate();
    expect(valid.toJson().containsKey('role'), false);
    expect(valid.toJson()['email'], 'a@example.test');
  });
  test(
    'registration adapter submits request without a signed-in session',
    () async {
      final client = SupabaseClient(
        'https://example.test',
        'public-test',
        httpClient: MockClient((request) async {
          expect(request.url.path, '/functions/v1/register-store');
          final body = jsonDecode(request.body);
          expect(body['store_name'], 'Market');
          expect(body.containsKey('status'), false);
          return http.Response(
            '{"status":"pending"}',
            201,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      await SupabaseAuthRepository(client).registerStore(
        const OwnerRegistration(
          name: 'Owner',
          storeName: 'Market',
          email: 'a@example.test',
          password: 'test-only-input-42',
        ),
      );
      expect(client.auth.currentSession, null);
    },
  );
  test(
    'employee adapter passes password only to protected Edge endpoint',
    () async {
      final client = SupabaseClient(
        'https://example.test',
        'public-test',
        httpClient: MockClient((request) async {
          expect(request.url.path, '/functions/v1/create-employee');
          final body = jsonDecode(request.body);
          expect(body['password'], 'test-only-input-42');
          expect(body.containsKey('role'), false);
          return http.Response(
            '{}',
            201,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      await SupabaseTeamRepository(client).create(
        'store',
        'Employee',
        'e@example.test',
        'test-only-input-42',
        {'products.view'},
      );
    },
  );
  testWidgets('registration form shows waiting only after accepted request', (
    tester,
  ) async {
    final auth = FakeAuth(signedIn: false);
    addTearDown(auth.signals.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configProvider.overrideWithValue(
            const AppConfig(
              supabaseUrl: 'https://example.test',
              publishableKey: 'test',
            ),
          ),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: const SmartStockApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('تسجيل متجر جديد'));
    await tester.tap(find.text('تسجيل متجر جديد'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(5));
    for (final entry in {
      0: 'صاحب المتجر',
      1: 'متجر جديد',
      2: 'owner@example.test',
      3: 'test-only-input-42',
      4: 'test-only-input-42',
    }.entries) {
      await tester.enterText(fields.at(entry.key), entry.value);
    }
    await tester.ensureVisible(find.text('إرسال طلب التسجيل'));
    await tester.tap(find.text('إرسال طلب التسجيل'));
    await tester.pumpAndSettle();
    expect(find.text('بانتظار الموافقة'), findsOneWidget);
    expect(auth.registration!.storeName, 'متجر جديد');
    expect(auth.signedIn, false);
  });
  testWidgets('pending authenticated applicant cannot open store dashboard', (
    tester,
  ) async {
    final auth = FakeAuth(member: null)
      ..status = AccountStatus(
        application: application(ApplicationStatus.pending),
      );
    addTearDown(auth.signals.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configProvider.overrideWithValue(
            const AppConfig(
              supabaseUrl: 'https://example.test',
              publishableKey: 'test',
            ),
          ),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: const SmartStockApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('بانتظار الموافقة'), findsOneWidget);
    expect(find.text('ماذا تريد أن تنجز الآن؟'), findsNothing);
  });
  testWidgets('approved applicant opens store after refreshing approval', (
    tester,
  ) async {
    final auth = FakeAuth(member: null)
      ..status = AccountStatus(
        application: application(ApplicationStatus.pending),
      );
    addTearDown(auth.signals.close);
    await tester.pumpWidget(
      ProviderScope(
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
          catalogSyncProvider.overrideWith2((_) => IdleCatalogSync()),
          expiryRepositoryProvider.overrideWithValue(UiRepository()),
        ],
        child: const SmartStockApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('بانتظار الموافقة'), findsOneWidget);
    auth.member = testMember;
    auth.status = AccountStatus(
      application: application(ApplicationStatus.approved),
    );
    await tester.tap(find.text('تحديث حالة الحساب'));
    await tester.pumpAndSettle();
    expect(find.text('ماذا تريد أن تنجز الآن؟'), findsOneWidget);
    expect(find.text('بانتظار الموافقة'), findsNothing);
  });
  testWidgets('stale system role belonging to another session is never shown', (
    tester,
  ) async {
    final auth = FakeAuth(member: null);
    addTearDown(auth.signals.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configProvider.overrideWithValue(
            const AppConfig(
              supabaseUrl: 'https://example.test',
              publishableKey: 'test',
            ),
          ),
          authRepositoryProvider.overrideWithValue(auth),
          accountStatusProvider.overrideWith(
            (ref) async =>
                const AccountStatus(userId: 'other-user', platformAdmin: true),
          ),
        ],
        child: const SmartStockApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('إدارة النظام'), findsNothing);
    expect(
      find.text('تعذر مطابقة جلسة الحساب. أعد تسجيل الدخول.'),
      findsOneWidget,
    );
  });
  testWidgets('system owner approves application inside app', (tester) async {
    final auth = FakeAuth(member: null)
      ..status = const AccountStatus(platformAdmin: true);
    final platform = FakePlatform();
    addTearDown(auth.signals.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configProvider.overrideWithValue(
            const AppConfig(
              supabaseUrl: 'https://example.test',
              publishableKey: 'test',
            ),
          ),
          authRepositoryProvider.overrideWithValue(auth),
          platformRepositoryProvider.overrideWithValue(platform),
        ],
        child: const SmartStockApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('إدارة النظام'), findsOneWidget);
    await tester.ensureVisible(find.text('موافقة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('موافقة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تأكيد'));
    await tester.pumpAndSettle();
    expect(platform.decision, true);
    expect(find.text('تمت الموافقة'), findsOneWidget);
  });
  testWidgets('approved store owner creates employee with email and password', (
    tester,
  ) async {
    final team = FakeTeam();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          memberProvider.overrideWith((ref) async => testMember),
          teamRepositoryProvider.overrideWithValue(team),
        ],
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('ar')],
          locale: const Locale('ar'),
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => const EmployeeDialog(),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Ensure the membership provider has completed before opening the form.
    final element = tester.element(find.text('open'));
    await ProviderScope.containerOf(element).read(memberProvider.future);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'موظف جديد');
    await tester.enterText(fields.at(1), 'employee@example.test');
    await tester.enterText(fields.at(2), 'test-only-input-42');
    await tester.tap(find.text('إنشاء الحساب'));
    await tester.pumpAndSettle();
    expect(team.createdEmail, 'employee@example.test');
    expect(team.createdPassword, 'test-only-input-42');
  });
}
