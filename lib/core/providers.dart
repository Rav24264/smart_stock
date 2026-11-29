import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/data/supabase_auth_repository.dart';
import '../features/auth/domain/auth_repository.dart';
import '../features/auth/domain/member.dart';
import '../features/auth/domain/registration.dart';
import '../features/platform/domain/platform_repository.dart';
import '../features/platform/domain/admin_store.dart';
import '../features/platform/data/supabase_platform_repository.dart';
import '../features/catalog/data/supabase_catalog_repository.dart';
import '../features/catalog/domain/catalog_repository.dart';
import '../features/catalog/domain/product.dart';
import '../features/catalog/domain/price_repository.dart';
import '../features/catalog/data/supabase_price_repository.dart';
import '../features/catalog/domain/tracked_stock_repository.dart';
import '../features/catalog/data/supabase_tracked_stock_repository.dart';
import '../features/sales/data/supabase_sales_repository.dart';
import '../features/sales/domain/sales_repository.dart';
import '../features/reports/data/supabase_report_repository.dart';
import '../features/reports/domain/report_repository.dart';
import '../features/team/data/supabase_team_repository.dart';
import '../features/team/domain/team_repository.dart';
import '../features/settings/data/supabase_settings_repository.dart';
import '../features/settings/domain/settings_repository.dart';
import 'config/app_config.dart';
import 'cache/snapshot_cache.dart';
import 'cache/cached_query.dart';
import 'cache/read_codecs.dart';

final configProvider = Provider<AppConfig>((ref) => AppConfig.environment());
final priceRepositoryProvider = Provider<PriceRepository>(
  (ref) => SupabasePriceRepository(ref.watch(clientProvider)),
);
final clientProvider = Provider<SupabaseClient>(
  (ref) => Supabase.instance.client,
);
final trackedStockRepositoryProvider = Provider<TrackedStockRepository>(
  (ref) => SupabaseTrackedStockRepository(ref.watch(clientProvider)),
);
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => SupabaseAuthRepository(ref.watch(clientProvider)),
);
final platformRepositoryProvider = Provider<PlatformRepository>(
  (ref) => SupabasePlatformRepository(ref.watch(clientProvider)),
);
final applicationsProvider = FutureProvider<List<StoreApplication>>((ref) {
  ref.watch(authUserIdProvider);
  return ref
      .watch(platformRepositoryProvider)
      .applications()
      .timeout(readDeadline);
}, retry: noReadRetry);
final platformStoresProvider = FutureProvider<List<AdminStore>>((ref) async {
  final actor = ref.watch(authUserIdProvider);
  final account = await ref.watch(accountStatusProvider.future);
  if (actor == null || account.userId != actor || !account.platformAdmin) {
    throw StateError('هذه الصفحة لمالك النظام فقط');
  }
  return ref.watch(platformRepositoryProvider).stores().timeout(readDeadline);
}, retry: noReadRetry);
final authUserIdProvider = Provider<String?>((ref) {
  final repo = ref.watch(authRepositoryProvider);
  return ref.watch(
    authSignalProvider.select((v) => v.value?.userId ?? repo.currentUserId),
  );
});
final accountStatusProvider = FutureProvider<AccountStatus>((ref) async {
  ref.watch(authUserIdProvider);
  final account = await ref
      .watch(authRepositoryProvider)
      .accountStatus()
      .timeout(readDeadline);
  if (ref.mounted) {
    final timer = Timer(
      Duration(
        seconds: account.application?.status == ApplicationStatus.pending
            ? 20
            : 60,
      ),
      ref.invalidateSelf,
    );
    ref.onDispose(timer.cancel);
  }
  return account;
}, retry: noReadRetry);
final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => SupabaseCatalogRepository(ref.watch(clientProvider)),
);
final salesRepositoryProvider = Provider<SalesRepository>(
  (ref) => SupabaseSalesRepository(ref.watch(clientProvider)),
);
final pendingSaleStoreProvider = Provider<PendingSaleStore>(
  (ref) => PreferencesPendingSaleStore(),
);
final reportRepositoryProvider = Provider<ReportRepository>(
  (ref) => SupabaseReportRepository(ref.watch(clientProvider)),
);
final teamRepositoryProvider = Provider<TeamRepository>(
  (ref) => SupabaseTeamRepository(ref.watch(clientProvider)),
);
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SupabaseSettingsRepository(ref.watch(clientProvider)),
);
final authSignalProvider = StreamProvider<AuthSignal>(
  (ref) => ref.watch(authRepositoryProvider).watchAuth(),
);
final memberProvider = FutureProvider<Member?>((ref) async {
  ref.watch(authUserIdProvider);
  final member = await ref
      .watch(authRepositoryProvider)
      .currentMember()
      .timeout(readDeadline);
  if (ref.mounted) {
    final timer = Timer(const Duration(seconds: 60), ref.invalidateSelf);
    ref.onDispose(timer.cancel);
  }
  return member;
}, retry: noReadRetry);

String _access(Member? m) => m == null
    ? ''
    : '${m.active}:${m.owner}:${(m.permissions.toList()..sort()).join(',')}';
final storeScopeProvider = Provider(
  (ref) => ref.watch(
    memberProvider.select(
      (v) => (v.value?.userId, v.value?.storeId, _access(v.value)),
    ),
  ),
);
Member requireMember(Ref ref) {
  ref.watch(storeScopeProvider);
  final member = ref.read(memberProvider).value;
  if (member == null || !member.active) {
    throw StateError('الحساب غير مرتبط بمتجر نشط');
  }
  return member;
}

final readCacheProvider = Provider<SnapshotCache>((ref) {
  final cache = SnapshotCache();
  ref.onDispose(cache.dispose);
  return cache;
});
final readStatusProvider = StreamProvider<Map<String, ReadStatus>>(
  (ref) => ref.watch(readCacheProvider).watch(),
);
String readKey(Ref ref, String resource) {
  final m = requireMember(ref);
  return jsonEncode([
    ref.watch(configProvider).supabaseUrl,
    m.userId,
    m.storeId,
    _access(m),
    resource,
  ]);
}

final readKeyProvider = Provider.family<String, String>(
  (ref, resource) => readKey(ref, resource),
);

CachedQuery<T> _query<T>(
  String resource,
  Future<T> Function(Ref) fetch,
  SnapshotCodec<T> codec, {
  bool persist = false,
}) => CachedQuery(
  resource: resource,
  cache: (ref) => ref.watch(readCacheProvider),
  key: readKey,
  fetch: fetch,
  codec: codec,
  persist: persist,
);
final productsProvider =
    AsyncNotifierProvider<CachedQuery<List<Product>>, List<Product>>(
      () => _query(
        'products',
        (ref) => ref
            .watch(catalogRepositoryProvider)
            .products(requireMember(ref).storeId),
        productCodec,
        persist: true,
      ),
      retry: noReadRetry,
    );
final batchesProvider =
    AsyncNotifierProvider<CachedQuery<List<Batch>>, List<Batch>>(
      () => _query(
        'batches',
        (ref) => ref
            .watch(catalogRepositoryProvider)
            .batches(requireMember(ref).storeId),
        batchCodec,
        persist: true,
      ),
      retry: noReadRetry,
    );
final productBatchesProvider = FutureProvider.autoDispose
    .family<List<Batch>, String>(
      (ref, id) async =>
          (await ref.watch(batchesProvider.future))
              .where((b) => b.productId == id)
              .toList(),
      retry: noReadRetry,
    );
final dashboardProvider =
    AsyncNotifierProvider<CachedQuery<DashboardData>, DashboardData>(
      () => _query(
        'dashboard',
        (ref) => ref
            .watch(reportRepositoryProvider)
            .dashboard(requireMember(ref).storeId),
        dashboardCodec,
        persist: true,
      ),
      retry: noReadRetry,
    );
final employeesProvider =
    AsyncNotifierProvider<CachedQuery<List<Member>>, List<Member>>(
      () => _query(
        'employees',
        (ref) => ref
            .watch(teamRepositoryProvider)
            .employees(requireMember(ref).storeId),
        memoryCodec<List<Member>>(),
      ),
      retry: noReadRetry,
    );
final alertsProvider =
    AsyncNotifierProvider<
      CachedQuery<List<Map<String, dynamic>>>,
      List<Map<String, dynamic>>
    >(
      () => _query(
        'alerts',
        (ref) => ref
            .watch(reportRepositoryProvider)
            .alerts(requireMember(ref).storeId),
        rowsCodec,
      ),
      retry: noReadRetry,
    );
final settingsProvider =
    AsyncNotifierProvider<CachedQuery<StoreSettings>, StoreSettings>(
      () => _query(
        'settings',
        (ref) {
          final m = requireMember(ref);
          return ref
              .watch(settingsRepositoryProvider)
              .read(m.storeId, owner: m.owner);
        },
        settingsCodec,
        persist: true,
      ),
      retry: noReadRetry,
    );

final changesProvider = StreamProvider<DateTime>((ref) {
  final store = ref.watch(memberProvider.select((v) => v.value?.storeId));
  if (store == null) return const Stream.empty();
  final input = ref.watch(catalogRepositoryProvider).watchChanges(store);
  Timer? timer;
  final output = StreamController<DateTime>();
  final subscription = input.listen(
    (_) {
      timer?.cancel();
      timer = Timer(const Duration(milliseconds: 500), () {
        if (!output.isClosed) output.add(DateTime.now());
      });
    },
    onError: (Object e, StackTrace st) {
      if (!output.isClosed) output.addError(e, st);
    },
  );
  ref.onDispose(() {
    timer?.cancel();
    subscription.cancel();
    output.close();
  });
  return output.stream;
}, retry: noReadRetry);

final actionProvider = AsyncNotifierProvider<ActionController, void>(
  ActionController.new,
);

class ActionController extends AsyncNotifier<void> {
  @override
  FutureOr<void> build() {}
  Future<bool> run(Future<void> Function() action) async {
    if (state.isLoading) return false;
    state = const AsyncLoading();
    state = await AsyncValue.guard(action);
    return !state.hasError;
  }
}

final themeProvider = NotifierProvider<ThemeController, ThemeMode>(
  ThemeController.new,
);
final stockToolsProvider = NotifierProvider<StockToolsController, bool>(
  StockToolsController.new,
);

// Sales and stock are available by permission; the former hiding preference is retired.
class StockToolsController extends Notifier<bool> {
  @override
  bool build() => true;
}

class ThemeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    _load();
    return ThemeMode.system;
  }

  Future<void> _load() async {
    final v = (await SharedPreferences.getInstance()).getString('theme');
    if (ref.mounted) {
      state = ThemeMode.values.firstWhere(
        (m) => m.name == v,
        orElse: () => ThemeMode.system,
      );
    }
  }

  Future<void> set(ThemeMode mode) async {
    state = mode;
    await (await SharedPreferences.getInstance()).setString('theme', mode.name);
  }
}

void invalidateStore(WidgetRef ref) {
  ref.invalidate(productsProvider);
  ref.invalidate(batchesProvider);
  ref.invalidate(productBatchesProvider);
  ref.invalidate(dashboardProvider);
  ref.invalidate(employeesProvider);
  ref.invalidate(alertsProvider);
  ref.invalidate(settingsProvider);
}
