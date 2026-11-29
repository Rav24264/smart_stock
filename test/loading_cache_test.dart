import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:smart_stock/app/bootstrap_app.dart';
import 'package:smart_stock/app/app.dart';
import 'package:smart_stock/core/config/app_config.dart';
import 'package:smart_stock/features/settings/domain/settings_repository.dart';
import 'package:smart_stock/core/cache/cached_query.dart';
import 'package:smart_stock/core/cache/read_codecs.dart';
import 'package:smart_stock/core/domain/money.dart';
import 'package:smart_stock/core/cache/snapshot_cache.dart';
import 'package:smart_stock/core/network/bounded_client.dart';
import 'package:smart_stock/core/providers.dart';
import 'package:smart_stock/core/widgets/startup_splash.dart';
import 'package:smart_stock/features/auth/domain/member.dart';
import 'package:smart_stock/features/catalog/data/supabase_catalog_repository.dart';
import 'package:smart_stock/features/catalog/domain/product.dart';

import 'support/fakes.dart';

import 'package:smart_stock/features/expiry/presentation/expiry_providers.dart';
import 'package:smart_stock/features/expiry/presentation/catalog_sync.dart';

import 'expiry_ui_test.dart' show UiRepository, IdleCatalogSync;

final intCodec = SnapshotCodec<int>((v) => v, (raw) => raw as int);

class CountingCatalog extends FakeCatalog {
  int reads = 0;
  @override
  Future<List<Product>> products(String store) {
    reads++;
    return super.products(store);
  }
}

class CountingAuth extends FakeAuth {
  int memberReads = 0;
  @override
  Future<Member?> currentMember() {
    memberReads++;
    return super.currentMember();
  }
}

class StalledBodyClient extends http.BaseClient {
  final body = StreamController<List<int>>();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(body.stream, 200);
}

class StalledAuth extends FakeAuth {
  @override
  Future<Member?> currentMember() => Completer<Member?>().future;
}

class BurstCatalog extends CountingCatalog {
  final changes = StreamController<void>.broadcast();
  @override
  Stream<void> watchChanges(String store) => changes.stream;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('snapshots persist with TTL and never cross user/store keys', () async {
    var now = DateTime.utc(2026, 11, 23);
    final first = SnapshotCache(clock: () => now);
    first.store(
      'user-A/store-A/products',
      7,
      intCodec,
      persist: true,
      current: () => true,
    );
    await first.flush();
    first.dispose();
    final restarted = SnapshotCache(clock: () => now);
    addTearDown(restarted.dispose);
    expect(
      (await restarted.read(
        'user-A/store-A/products',
        intCodec,
        persist: true,
      ))!.value,
      7,
    );
    expect(
      await restarted.read('user-B/store-A/products', intCodec, persist: true),
      isNull,
    );
    expect(
      await restarted.read('user-A/store-B/products', intCodec, persist: true),
      isNull,
    );
    now = now.add(const Duration(hours: 25));
    expect(
      await restarted.read('user-A/store-A/products', intCodec, persist: true),
      isNull,
    );
  });

  test(
    'logout clear prevents late writes and preserves pending sale recovery',
    () async {
      final cache = SnapshotCache();
      addTearDown(cache.dispose);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('pending_sale_user', 'pending-request');
      final generation = cache.generation;
      cache.store(
        'user/store/catalog',
        7,
        intCodec,
        persist: true,
        current: () => cache.generation == generation,
      );
      await cache.clear();
      cache.store(
        'user/store/catalog',
        9,
        intCodec,
        persist: true,
        current: () => cache.generation == generation,
      );
      await cache.flush();
      expect(
        await cache.read('user/store/catalog', intCodec, persist: true),
        isNull,
      );
      expect(prefs.getString('pending_sale_user'), 'pending-request');
    },
  );

  test(
    'cached result is immediate while a single refresh runs in background',
    () async {
      final cache = SnapshotCache();
      addTearDown(cache.dispose);
      cache.store('query', 7, intCodec, persist: false, current: () => true);
      final network = Completer<int>();
      var calls = 0;
      final query = AsyncNotifierProvider<CachedQuery<int>, int>(
        () => CachedQuery(
          resource: 'products',
          cache: (_) => cache,
          key: (_, _) => 'query',
          fetch: (_) {
            calls++;
            return network.future;
          },
          codec: intCodec,
        ),
        retry: noReadRetry,
      );
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(await c.read(query.future), 7);
      expect(calls, 1);
      expect(c.read(query).isLoading, false);
      network.complete(9);
      await c.read(query.notifier).revalidated;
      expect(c.read(query).requireValue, 9);
    },
  );

  test(
    'transient failure keeps cached data with an explicit failure status',
    () async {
      final cache = SnapshotCache();
      addTearDown(cache.dispose);
      cache.store('query', 7, intCodec, persist: false, current: () => true);
      final statuses = <Map<String, ReadStatus>>[];
      final subscription = cache.watch().listen(statuses.add);
      addTearDown(subscription.cancel);
      final query = AsyncNotifierProvider<CachedQuery<int>, int>(
        () => CachedQuery(
          resource: 'products',
          cache: (_) => cache,
          key: (_, _) => 'query',
          fetch: (_) => Future.error(TimeoutException('test timeout')),
          codec: intCodec,
        ),
        retry: noReadRetry,
      );
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(await c.read(query.future), 7);
      await c.read(query.notifier).revalidated;
      await Future<void>.delayed(Duration.zero);
      expect(c.read(query).requireValue, 7);
      expect(statuses.last['query']!.error, contains('تأخر الاتصال'));
      expect(statuses.last['query']!.refreshing, false);
    },
  );

  test(
    'permission denial removes cached data instead of silently displaying it',
    () async {
      final cache = SnapshotCache();
      addTearDown(cache.dispose);
      cache.store('query', 7, intCodec, persist: true, current: () => true);
      await cache.flush();
      final query = AsyncNotifierProvider<CachedQuery<int>, int>(
        () => CachedQuery(
          resource: 'products',
          cache: (_) => cache,
          key: (_, _) => 'query',
          fetch: (_) => Future.error(
            const PostgrestException(message: 'denied', code: '42501'),
          ),
          codec: intCodec,
          persist: true,
        ),
        retry: noReadRetry,
      );
      final c = ProviderContainer();
      addTearDown(c.dispose);
      await c.read(query.future);
      await c.read(query.notifier).revalidated;
      expect(c.read(query).hasError, true);
      expect(await cache.read('query', intCodec, persist: true), isNull);
    },
  );

  test(
    'a first request times out once without an automatic retry loop',
    () async {
      final cache = SnapshotCache();
      addTearDown(cache.dispose);
      var calls = 0;
      final query = AsyncNotifierProvider<CachedQuery<int>, int>(
        () => CachedQuery(
          resource: 'products',
          cache: (_) => cache,
          key: (_, _) => 'query',
          fetch: (_) {
            calls++;
            return Completer<int>().future;
          },
          codec: intCodec,
          deadline: const Duration(milliseconds: 25),
        ),
        retry: noReadRetry,
      );
      final c = ProviderContainer();
      final keep = c.listen(query, (_, _) {});
      addTearDown(() {
        keep.close();
        c.dispose();
      });
      await expectLater(c.read(query.future), throwsA(isA<TimeoutException>()));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(calls, 1);
      expect(c.read(query).isLoading, false);
    },
  );

  test(
    'membership refresh and same-user auth event do not refetch the catalog',
    () async {
      final auth = CountingAuth();
      final catalog = CountingCatalog();
      final c = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          catalogRepositoryProvider.overrideWithValue(catalog),
          catalogSyncProvider.overrideWith2((_) => IdleCatalogSync()),
          expiryRepositoryProvider.overrideWithValue(UiRepository()),
        ],
      );
      addTearDown(() async {
        c.dispose();
        await auth.signals.close();
      });
      await c.read(memberProvider.future);
      await c.read(productsProvider.future);
      expect(catalog.reads, 1);
      c.invalidate(memberProvider);
      await c.read(memberProvider.future);
      await c.read(productsProvider.future);
      expect(catalog.reads, 1);
      final authReads = auth.memberReads;
      auth.signals.add(const AuthSignal('user'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(auth.memberReads, authReads);
      expect(catalog.reads, 1);
    },
  );

  test('HTTP headers and stalled response bodies have a deadline', () async {
    final headers = BoundedClient(
      MockClient((_) => Completer<http.Response>().future),
      deadline: const Duration(milliseconds: 20),
    );
    addTearDown(headers.close);
    await expectLater(
      headers.get(Uri.parse('https://example.test')),
      throwsA(isA<TimeoutException>()),
    );
    final raw = StalledBodyClient();
    final body = BoundedClient(raw, deadline: const Duration(milliseconds: 20));
    await expectLater(
      body.get(Uri.parse('https://example.test')),
      throwsA(isA<TimeoutException>()),
    );
    expect(raw.body.hasListener, false);
    await raw.body.close();
  });

  test('catalog signs all thumbnails with one storage request', () async {
    var requests = 0;
    final client = SupabaseClient(
      'https://example.test',
      'test-public',
      httpClient: MockClient((request) async {
        Object response;
        if (request.url.path.contains('/rest/v1/products')) {
          response = [
            for (var i = 0; i < 3; i++)
              {
                'id': 'p$i',
                'barcode': '628$i',
                'name': 'منتج $i',
                'selling_price': 4.25,
                'purchase_cost': null,
                'minimum_stock': 5,
                'status': 'active',
                'categories': null,
                'description': '',
                'image_path': 'store/$i.png',
              },
          ];
        } else {
          requests++;
          final paths = (jsonDecode(request.body) as Map)['paths'] as List;
          expect(paths.length, 3);
          response = paths
              .map(
                (p) => {
                  'path': p,
                  'signedURL': '/object/sign/product-images/$p?token=test',
                },
              )
              .toList();
        }
        return http.Response(
          jsonEncode(response),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
          request: request,
        );
      }),
    );
    addTearDown(client.dispose);
    final repository = SupabaseCatalogRepository(client);
    final rows = await repository.products('store');
    await repository.products('store');
    expect(rows.length, 3);
    expect(rows.every((p) => p.imageUrl != null), true);
    expect(requests, 1);
  });

  testWidgets('startup logo rotates and respects reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: StartupSplash()));
    await tester.pump(const Duration(milliseconds: 400));
    final first = tester
        .widget<RotationTransition>(
          find.byKey(const ValueKey('startup-logo-rotation')),
        )
        .turns
        .value;
    expect(first, greaterThan(0));
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: StartupSplash(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester
          .widget<RotationTransition>(
            find.byKey(const ValueKey('startup-logo-rotation')),
          )
          .turns
          .value,
      0,
    );
  });

  testWidgets(
    'SDK initialization stops waiting and offers retry without a second initializer',
    (tester) async {
      var calls = 0;
      final initialization = Completer<void>();
      await tester.pumpWidget(
        ProviderScope(
          child: BootstrapApp(
            initialize: () {
              calls++;
              return initialization.future;
            },
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 16));
      await tester.pump();
      expect(find.text('تعذر بدء الاتصال'), findsOneWidget);
      expect(find.byType(StartupSplash), findsNothing);
      await tester.tap(find.text('إعادة المحاولة'));
      await tester.pump();
      expect(calls, 1);
      await tester.pumpWidget(const SizedBox());
      initialization.complete();
    },
  );
  testWidgets(
    'cold account timeout exits the rotating splash with retry and logout',
    (tester) async {
      final auth = StalledAuth();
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
          ],
          child: const SmartStockApp(),
        ),
      );
      await tester.pump();
      expect(find.byType(StartupSplash), findsOneWidget);
      await tester.pump(const Duration(seconds: 13));
      await tester.pump();
      expect(find.byType(StartupSplash), findsNothing);
      expect(find.text('إعادة المحاولة'), findsOneWidget);
      expect(find.text('تسجيل الخروج'), findsOneWidget);
    },
  );

  testWidgets(
    'realtime bursts refresh once without restarting account verification',
    (tester) async {
      final auth = CountingAuth();
      final catalog = BurstCatalog();
      addTearDown(() async {
        await auth.signals.close();
        await catalog.changes.close();
      });
      final c = ProviderContainer(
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
          settingsProvider.overrideWithBuild(
            (ref, _) async => const StoreSettings(
              name: 'متجر الاختبار',
              days: [30, 7],
              pushEnabled: false,
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: c, child: const SmartStockApp()),
      );
      await tester.pumpAndSettle();
      final keepProducts = c.listen(productsProvider, (_, _) {});
      addTearDown(keepProducts.close);
      await c.read(productsProvider.future);
      final initial = catalog.reads;
      final authReads = auth.memberReads;
      for (var i = 0; i < 20; i++) {
        catalog.changes.add(null);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 501));
      await tester.pumpAndSettle();
      expect(auth.memberReads, authReads);
      expect(catalog.reads, initial + 1);
      expect(find.text('ماذا تريد أن تنجز الآن؟'), findsOneWidget);
      expect(find.byType(StartupSplash), findsNothing);
    },
  );

  test('corrupt cached JSON is discarded as a cache miss', () async {
    final cache = SnapshotCache();
    addTearDown(cache.dispose);
    await (await SharedPreferences.getInstance()).setString(
      '${SnapshotCache.prefix}broken',
      '{invalid-json',
    );
    expect(await cache.read('broken', intCodec, persist: true), isNull);
  });
  test(
    'product disk cache preserves money and excludes signed image URLs',
    () async {
      final cache = SnapshotCache();
      cache.store(
        'catalog',
        [
          const Product(
            id: 'p',
            barcode: '628',
            name: 'منتج',
            price: Money(425),
            minimumStock: 5,
            status: 'active',
            imagePath: 'store/p.png',
            imageUrl: 'https://example.test/private?token=test-only',
          ),
        ],
        productCodec,
        persist: true,
        current: () => true,
      );
      await cache.flush();
      cache.dispose();
      final raw = (await SharedPreferences.getInstance()).getString(
        '${SnapshotCache.prefix}catalog',
      )!;
      expect(raw.contains('token='), false);
      final restarted = SnapshotCache();
      addTearDown(restarted.dispose);
      final product = (await restarted.read(
        'catalog',
        productCodec,
        persist: true,
      ))!.value.single;
      expect(product.price.cents, 425);
      expect(product.imageUrl, isNull);
      expect(product.imagePath, 'store/p.png');
    },
  );
  test('overlapping refreshes share one in-flight request', () async {
    final cache = SnapshotCache();
    addTearDown(cache.dispose);
    final network = Completer<int>();
    var calls = 0;
    Future<int> load() {
      calls++;
      return network.future;
    }

    final first = cache.fetch('user/store/products', load);
    final second = cache.fetch('user/store/products', load);
    expect(calls, 1);
    network.complete(9);
    expect(await first, 9);
    expect(await second, 9);
    await Future<void>.delayed(Duration.zero);
    expect(
      await cache.fetch('user/store/products', () async {
        calls++;
        return 10;
      }),
      10,
    );
    expect(calls, 2);
  });
}
