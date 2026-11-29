import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_stock/core/config/app_config.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/features/auth/domain/auth_repository.dart';
import 'package:smart_stock/features/catalog/domain/catalog_repository.dart';
import 'package:smart_stock/features/notifications/domain/push_repository.dart';
import 'package:smart_stock/features/notifications/presentation/push_providers.dart';

import 'support/fakes.dart';

class FakePush implements PushRepository {
  int starts = 0;
  int disposals = 0;
  Object? error;
  Future<void>? hold;
  void Function(String)? onOpen;
  @override
  Stream<String> get errors => const Stream.empty();
  @override
  Future<PushStatus> start(void Function(String) open) async {
    starts++;
    onOpen = open;
    await hold;
    if (error != null) throw error!;
    return const PushStatus(enabled: true, message: 'test registration');
  }

  @override
  Future<void> unregister() async {}
  @override
  Future<void> dispose() async {
    disposals++;
  }
}

void main() {
  test('rechecking push releases the previous session and ignores its late open callback', () async {
    final gate = Completer<void>();
    final push = FakePush()..hold = gate.future;
    final c = ProviderContainer(
      overrides: [
        memberProvider.overrideWith((_) async => testMember),
        configProvider.overrideWithValue(
          const AppConfig(
            supabaseUrl: 'https://example.test',
            publishableKey: 'test',
            firebaseEnabled: true,
          ),
        ),
        pushRepositoryProvider.overrideWithValue(push),
      ],
    );
    addTearDown(c.dispose);
    await c.read(memberProvider.future);
    final keep = c.listen(pushStatusProvider, (_, _) {});
    addTearDown(keep.close);
    await Future<void>.delayed(Duration.zero);
    final oldOpen = push.onOpen!;
    push.hold = null;
    c.invalidate(pushStatusProvider);
    expect((await c.read(pushStatusProvider.future)).enabled, isTrue);
    expect(push.disposals, greaterThanOrEqualTo(1));
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    oldOpen('/old-session');
    expect(c.read(notificationRouteProvider), isNull);
    push.onOpen!('/alerts');
    expect(c.read(notificationRouteProvider), '/alerts');
  });
  test('authentication events refresh member on login and logout', () async {
    final auth = FakeAuth(signedIn: false);
    final c = ProviderContainer(
      overrides: [authRepositoryProvider.overrideWithValue(auth)],
    );
    final subscription = c.listen(memberProvider, (_, _) {});
    addTearDown(() async {
      subscription.close();
      c.dispose();
      await auth.signals.close();
    });
    expect(await c.read(memberProvider.future), null);
    await Login(auth)('owner@example.test', 'secret-from-test-input');
    await Future<void>.delayed(Duration.zero);
    expect((await c.read(memberProvider.future))!.userId, 'user');
    await auth.logout();
    await Future<void>.delayed(Duration.zero);
    expect(await c.read(memberProvider.future), null);
  });
  test(
    'batch use case updates inventory through repository and refresh',
    () async {
      final catalog = FakeCatalog();
      final c = ProviderContainer(
        overrides: [
          memberProvider.overrideWith((ref) async => testMember),
          catalogRepositoryProvider.overrideWithValue(catalog),
        ],
      );
      addTearDown(c.dispose);
      await c.read(memberProvider.future);
      expect(await c.read(batchesProvider.future), isEmpty);
      await AddBatch(catalog)('store', 'product', 20, DateTime(2027), null);
      c.invalidate(batchesProvider);
      await c.read(batchesProvider.future);
      await c.read(batchesProvider.notifier).revalidated;
      expect(c.read(batchesProvider).requireValue.single.remaining, 20);
    },
  );
  test(
    'dashboard and alerts preserve real repository values and empty state',
    () async {
      final c = ProviderContainer(
        overrides: [
          memberProvider.overrideWith((ref) async => testMember),
          reportRepositoryProvider.overrideWithValue(FakeReports()),
        ],
      );
      addTearDown(c.dispose);
      await c.read(memberProvider.future);
      expect(
        (await c.read(dashboardProvider.future)).value('today_sales'),
        42.5,
      );
      expect(await c.read(alertsProvider.future), isEmpty);
    },
  );
  test(
    'disabled Firebase configuration never starts platform adapter',
    () async {
      final push = FakePush();
      final c = ProviderContainer(
        overrides: [
          memberProvider.overrideWith((ref) async => testMember),
          configProvider.overrideWithValue(
            const AppConfig(
              supabaseUrl: 'https://example.test',
              publishableKey: 'test',
            ),
          ),
          pushRepositoryProvider.overrideWithValue(push),
        ],
      );
      addTearDown(c.dispose);
      await c.read(memberProvider.future);
      expect((await c.read(pushStatusProvider.future)).enabled, false);
      expect(push.starts, 0);
    },
  );
  test('notification open updates requested route', () async {
    final push = FakePush();
    final c = ProviderContainer(
      overrides: [
        memberProvider.overrideWith((ref) async => testMember),
        configProvider.overrideWithValue(
          const AppConfig(
            supabaseUrl: 'https://example.test',
            publishableKey: 'test',
            firebaseEnabled: true,
          ),
        ),
        pushRepositoryProvider.overrideWithValue(push),
      ],
    );
    addTearDown(c.dispose);
    await c.read(memberProvider.future);
    expect((await c.read(pushStatusProvider.future)).enabled, true);
    push.onOpen!('/alerts');
    expect(c.read(notificationRouteProvider), '/alerts');
  });
  test(
    'failed push registration requires explicit retry and does not loop',
    () async {
      final push = FakePush()
        ..error = StateError('controlled-registration-failure');
      final c = ProviderContainer(
        overrides: [
          memberProvider.overrideWith((ref) async => testMember),
          configProvider.overrideWithValue(
            const AppConfig(
              supabaseUrl: 'https://example.test',
              publishableKey: 'test',
              firebaseEnabled: true,
            ),
          ),
          pushRepositoryProvider.overrideWithValue(push),
        ],
      );
      final keep = c.listen(pushStatusProvider, (_, _) {});
      addTearDown(() {
        keep.close();
        c.dispose();
      });
      await c.read(memberProvider.future);
      await expectLater(c.read(pushStatusProvider.future), throwsStateError);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(push.starts, 1);
      expect(c.read(pushStatusProvider).isLoading, false);
    },
  );
}
