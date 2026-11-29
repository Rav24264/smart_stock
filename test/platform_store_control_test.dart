import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/core/theme/stock_theme.dart';
import 'package:smart_stock/features/auth/data/supabase_auth_repository.dart';
import 'package:smart_stock/features/auth/domain/registration.dart';
import 'package:smart_stock/features/auth/domain/member.dart';
import 'package:smart_stock/features/platform/data/supabase_platform_repository.dart';
import 'package:smart_stock/features/platform/domain/admin_store.dart';
import 'package:smart_stock/features/platform/domain/platform_repository.dart';
import 'package:smart_stock/features/platform/presentation/store_management_screen.dart';

import 'support/fakes.dart';

const storeA = AdminStore(
  id: 'a',
  name: 'متجر ألف',
  lifecycle: StoreLifecycle.active,
  employees: 3,
  products: 10,
  sales: 12,
  ownerName: 'مالك ألف',
  ownerEmail: 'a@example.test',
);
const storeB = AdminStore(
  id: 'b',
  name: 'متجر باء',
  lifecycle: StoreLifecycle.active,
  employees: 2,
  products: 4,
  sales: 5,
);
const deletingA = AdminStore(
  id: 'a',
  name: 'متجر ألف',
  lifecycle: StoreLifecycle.deleting,
  jobId: 'job-a',
  stage: PurgeStage.accounts,
);

class ControlRepository implements PlatformRepository {
  List<AdminStore> rows = [storeA, storeB];
  int beginCalls = 0, continueCalls = 0, listCalls = 0, toggleCalls = 0;
  bool fail = false, busy = false, remainPartial = false;
  final jobs = <String>[];
  @override
  Future<List<StoreApplication>> applications() async => [];
  @override
  Future<void> review(
    String application, {
    required bool approve,
    String? reason,
  }) async {}
  @override
  Future<List<AdminStore>> stores() async {
    listCalls++;
    return List.of(rows);
  }

  @override
  Future<void> setStoreActive(String store, {required bool active}) async {
    toggleCalls++;
    rows = rows
        .map(
          (s) => s.id == store
              ? AdminStore(
                  id: s.id,
                  name: s.name,
                  lifecycle: active
                      ? StoreLifecycle.active
                      : StoreLifecycle.suspended,
                  employees: s.employees,
                  products: s.products,
                  sales: s.sales,
                )
              : s,
        )
        .toList();
  }

  @override
  Future<String> beginStorePurge(String store, String confirmation) async {
    expect(store, 'a');
    expect(confirmation, storeA.name);
    beginCalls++;
    rows = [deletingA, storeB];
    return 'job-a';
  }

  @override
  Future<StorePurgeProgress> continueStorePurge(String job) async {
    jobs.add(job);
    continueCalls++;
    if (fail) throw StateError('توقف الاتصال؛ أعد متابعة الحذف');
    if (busy) return const StorePurgeProgress(PurgeStage.accounts, busy: true);
    if (remainPartial) return const StorePurgeProgress(PurgeStage.storage);
    if (continueCalls < 3) {
      return StorePurgeProgress(
        continueCalls == 1 ? PurgeStage.database : PurgeStage.accounts,
      );
    }
    rows = [storeB];
    return const StorePurgeProgress(PurgeStage.complete);
  }
}

Future<FakeAuth> showControls(
  WidgetTester tester,
  ControlRepository repo, {
  bool admin = true,
  GlobalKey? boundary,
  double scale = 1,
}) async {
  final auth = FakeAuth(member: null)
    ..status = AccountStatus(platformAdmin: admin);
  addTearDown(auth.signals.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        platformRepositoryProvider.overrideWithValue(repo),
      ],
      child: RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: StockTheme.build(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const StoreManagementScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return auth;
}

Future<void> tapVisible(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    final arabic = FontLoader('Cairo')
      ..addFont(rootBundle.load('assets/fonts/Cairo.ttf'));
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait([arabic.load(), icons.load()]);
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'phone RTL and large confirmation remain readable without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundary = GlobalKey();
      final repo = ControlRepository();
      await showControls(tester, repo, boundary: boundary, scale: 1.25);
      Future<void> capture(String file) async {
        expect(tester.takeException(), isNull);
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          Directory('.local/design').createSync(recursive: true);
          await File('.local/design/$file.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await capture('store-management-phone');
      await tapVisible(tester, find.byKey(const ValueKey('purge-a')));
      expect(find.text('حذف المتجر نهائيًا؟'), findsOneWidget);
      await capture('store-purge-confirmation-phone');
      await tapVisible(tester, find.text('رجوع'));
      expect(repo.beginCalls, 0);
    },
  );
  testWidgets(
    'permanent deletion requires exact store name and completes all phases',
    (tester) async {
      final repo = ControlRepository();
      await showControls(tester, repo);
      await tapVisible(tester, find.byKey(const ValueKey('purge-a')));
      final confirmation = find.byKey(const Key('confirm-permanent-purge'));
      expect(tester.widget<FilledButton>(confirmation).onPressed, isNull);
      await tester.enterText(
        find.byKey(const Key('purge-confirmation-name')),
        'متجر',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(confirmation).onPressed, isNull);
      expect(repo.beginCalls, 0);
      await tester.enterText(
        find.byKey(const Key('purge-confirmation-name')),
        storeA.name,
      );
      await tester.pump();
      await tapVisible(tester, confirmation);
      expect(repo.beginCalls, 1);
      expect(repo.continueCalls, 3);
      expect(repo.jobs.toSet(), {'job-a'});
      expect(
        find.text('تم حذف متجر ألف وبياناته نهائيًا من الخدمة'),
        findsOneWidget,
      );
      expect(find.text(storeB.name), findsOneWidget);
      expect(repo.rows.single, same(storeB));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('cancel leaves store and all server actions untouched', (
    tester,
  ) async {
    final repo = ControlRepository();
    await showControls(tester, repo);
    await tapVisible(tester, find.byKey(const ValueKey('purge-a')));
    await tapVisible(tester, find.text('رجوع'));
    expect(repo.beginCalls, 0);
    expect(repo.continueCalls, 0);
    expect(repo.rows, [storeA, storeB]);
  });
  testWidgets(
    'interrupted deletion remains visible and resumes the same durable job',
    (tester) async {
      final repo = ControlRepository()
        ..rows = [deletingA, storeB]
        ..fail = true;
      await showControls(tester, repo);
      await tapVisible(tester, find.byKey(const ValueKey('resume-a')));
      expect(find.text('توقف الاتصال؛ أعد متابعة الحذف'), findsOneWidget);
      expect(
        find.text('تم حذف متجر ألف وبياناته نهائيًا من الخدمة'),
        findsNothing,
      );
      expect(repo.beginCalls, 0);
      repo.fail = false;
      await tapVisible(tester, find.byKey(const ValueKey('resume-a')));
      expect(repo.jobs.every((j) => j == 'job-a'), true);
      expect(repo.rows.single, same(storeB));
      expect(
        find.text('تم حذف متجر ألف وبياناته نهائيًا من الخدمة'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'another workers busy lease is progress and never false success',
    (tester) async {
      final repo = ControlRepository()
        ..rows = [deletingA, storeB]
        ..busy = true;
      await showControls(tester, repo);
      await tapVisible(tester, find.byKey(const ValueKey('resume-a')));
      expect(repo.continueCalls, 1);
      expect(find.textContaining('هناك عملية حذف قيد التنفيذ'), findsOneWidget);
      expect(find.byKey(const ValueKey('resume-a')), findsOneWidget);
      expect(repo.rows.length, 2);
    },
  );
  testWidgets(
    'large jobs pause with visible continuation instead of spinning forever',
    (tester) async {
      final repo = ControlRepository()
        ..rows = [deletingA, storeB]
        ..remainPartial = true;
      await showControls(tester, repo);
      await tapVisible(tester, find.byKey(const ValueKey('resume-a')));
      expect(repo.continueCalls, 12);
      expect(find.textContaining('تم إنجاز جزء من الحذف'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(const ValueKey('resume-a')), findsOneWidget);
    },
  );
  testWidgets('suspension is separately confirmed and keeps store counts', (
    tester,
  ) async {
    final repo = ControlRepository();
    await showControls(tester, repo);
    await tapVisible(tester, find.byKey(const ValueKey('toggle-a')));
    expect(repo.toggleCalls, 0);
    await tapVisible(tester, find.text('تأكيد'));
    expect(repo.toggleCalls, 1);
    expect(repo.rows.first.lifecycle, StoreLifecycle.suspended);
    expect(repo.rows.first.sales, 12);
    expect(repo.rows.first.employees, 3);
    expect(repo.rows.last, same(storeB));
    expect(find.text('تم إيقاف المتجر مع حفظ بياناته'), findsOneWidget);
  });
  testWidgets('account change while confirmation is open cannot delete', (
    tester,
  ) async {
    final repo = ControlRepository();
    final auth = await showControls(tester, repo);
    await tapVisible(tester, find.byKey(const ValueKey('purge-a')));
    await tester.enterText(
      find.byKey(const Key('purge-confirmation-name')),
      storeA.name,
    );
    auth.signedIn = false;
    auth.signals.add(const AuthSignal(null));
    await tester.pumpAndSettle();
    expect(find.text('تغيّرت جلسة الحساب'), findsOneWidget);
    expect(find.text(storeA.name), findsNothing);
    expect(find.byKey(const Key('confirm-permanent-purge')), findsNothing);
    await tapVisible(tester, find.text('إغلاق'));
    expect(repo.beginCalls, 0);
    expect(repo.continueCalls, 0);
  });
  testWidgets('ordinary store owner cannot display system store management', (
    tester,
  ) async {
    final repo = ControlRepository();
    await showControls(tester, repo, admin: false);
    expect(find.text('هذه الصفحة لمالك النظام فقط'), findsOneWidget);
    expect(find.text(storeB.name), findsNothing);
    expect(repo.listCalls, 0);
  });
  test(
    'purge adapter sends only job ID and rejects unverified success',
    () async {
      var malformed = false;
      final client = SupabaseClient(
        'https://example.test',
        'public-test',
        httpClient: MockClient((r) async {
          expect(r.url.path, '/functions/v1/purge-store');
          expect(jsonDecode(r.body), {'job_id': 'job-a'});
          return http.Response(
            jsonEncode(
              malformed
                  ? {'stage': 'complete', 'complete': true}
                  : {'stage': 'accounts', 'complete': false},
            ),
            202,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final repo = SupabasePlatformRepository(client);
      expect((await repo.continueStorePurge('job-a')).complete, false);
      malformed = true;
      await expectLater(repo.continueStorePurge('job-a'), throwsStateError);
    },
  );
  test(
    'RPC adapter preserves exact confirmation and tenant parameter',
    () async {
      final client = SupabaseClient(
        'https://example.test',
        'public-test',
        httpClient: MockClient((r) async {
          expect(r.url.path, '/rest/v1/rpc/begin_store_purge');
          expect(jsonDecode(r.body), {
            'p_store': 'a',
            'p_confirmation': storeA.name,
          });
          return http.Response(
            '"job-a"',
            200,
            request: r,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      expect(
        await SupabasePlatformRepository(client)
            .beginStorePurge('a', storeA.name),
        'job-a',
      );
    },
  );
  test('membership mapper uses tenant name and actual suspended status', () {
    final member = memberFromJson({
      'id': 'm',
      'user_id': 'u',
      'store_id': 'a',
      'role': 'employee',
      'active': false,
      'display_name': 'اسم الموظف في هذا المتجر',
      'store_status': 'suspended',
      'profiles': {
        'full_name': 'اسم الحساب المشترك',
        'email': 'u@example.test',
      },
      'member_permissions': [
        {'permission_code': 'sales.create'},
      ],
    });
    expect(member.name, 'اسم الموظف في هذا المتجر');
    expect(member.storeStatus, 'suspended');
    expect(member.can('sales.create'), false);
  });
  test(
    'membership bootstrap reads suspended state through secure self RPC',
    () async {
      final reads = <String>[];
      final client = SupabaseClient(
        'https://example.test',
        'public-test',
        httpClient: MockClient((r) async {
          reads.add(r.url.path);
          final Object data;
          if (r.url.path == '/auth/v1/token') {
            final payload = base64Url
                .encode(
                  utf8.encode(
                    jsonEncode({
                      'exp':
                          DateTime.now()
                              .add(const Duration(hours: 1))
                              .millisecondsSinceEpoch ~/
                          1000,
                    }),
                  ),
                )
                .replaceAll('=', '');
            data = {
              'access_token': 'e30.$payload.test',
              'token_type': 'bearer',
              'expires_in': 3600,
              'refresh_token': 'test-refresh',
              'user': {
                'id': 'u',
                'aud': 'authenticated',
                'app_metadata': {},
                'user_metadata': {},
                'created_at': '2026-11-29T00:00:00Z',
              },
            };
          } else {
            expect(r.url.path, '/rest/v1/rpc/get_my_store_membership');
            expect(jsonDecode(r.body), isEmpty);
            data = [
              {
                'id': 'm',
                'user_id': 'u',
                'store_id': 'a',
                'role': 'owner',
                'active': false,
                'store_status': 'suspended',
                'display_name': 'مالك هذا المتجر',
                'profiles': {'full_name': 'Owner', 'email': 'u@example.test'},
                'member_permissions': [],
              },
            ];
          }
          return http.Response(
            jsonEncode(data),
            200,
            request: r,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      await client.auth.signInWithPassword(
        email: 'u@example.test',
        password: 'local-test-only',
      );
      final member = await SupabaseAuthRepository(client).currentMember();
      expect(member!.storeStatus, 'suspended');
      expect(member.active, false);
      expect(member.name, 'مالك هذا المتجر');
      expect(reads, ['/auth/v1/token', '/rest/v1/rpc/get_my_store_membership']);
    },
  );
  test('store management adapter fetches every ordered page', () async {
    final offsets = <int>[];
    final client = SupabaseClient(
      'https://example.test',
      'public-test',
      httpClient: MockClient((r) async {
        expect(r.url.path, '/rest/v1/rpc/platform_stores');
        final offset = int.parse(r.url.queryParameters['offset']!);
        offsets.add(offset);
        expect(r.url.queryParameters['limit'], '500');
        final data = List.generate(
          offset == 0 ? 500 : 1,
          (i) => {
            'id': 'store-${offset + i}',
            'name': 'متجر ${offset + i}',
            'lifecycle': 'active',
            'employees': 1,
            'products': 2,
            'sales': 3,
          },
        );
        return http.Response(
          jsonEncode(data),
          200,
          request: r,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    addTearDown(client.dispose);
    final stores = await SupabasePlatformRepository(client).stores();
    expect(offsets, [0, 500]);
    expect(stores.length, 501);
    expect(stores.map((s) => s.id).toSet().length, 501);
  });
}
