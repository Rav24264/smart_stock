import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/cache/cached_query.dart';
import '../domain/expiry_entry.dart';
import '../domain/expiry_repository.dart';
import '../data/sqlite_expiry_repository.dart';
import '../data/supabase_expiry_remote.dart';
import '../data/android_adapters.dart';
import '../../reports/domain/report_export.dart';
import '../../reports/data/file_report_exporter.dart';

final expiryRepositoryProvider = Provider<ExpiryRepository>((ref) {
  final repo = SqliteExpiryRepository(
    SqliteExpiryRepository.open,
    SupabaseExpiryRemote(ref.watch(clientProvider)),
  );
  ref.onDispose(() => unawaited(repo.close()));
  return repo;
});
final documentsProvider = Provider<DocumentAdapter>((_) => AndroidDocuments());
final expiryNotificationsProvider = Provider<ExpiryNotificationAdapter>(
  (ref) => AndroidExpiryNotifications(
    offlineOnly: ref.watch(configProvider).firebaseEnabled,
  ),
);
final reportExporterProvider = Provider<ReportExporter>(
  (_) => FileReportExporter(),
);
final expiryEntriesProvider = FutureProvider.autoDispose
    .family<List<ExpiryEntry>, ExpiryScope>(
      (ref, scope) => ref.watch(expiryRepositoryProvider).entries(scope),
      retry: noReadRetry,
    );
final offlineExpiryScopeProvider = FutureProvider.autoDispose<ExpiryScope?>((
  ref,
) async {
  final user = ref.watch(authUserIdProvider);
  if (user == null) return null;
  return ref
      .watch(expiryRepositoryProvider)
      .lastScope(ref.watch(configProvider).supabaseUrl, user);
}, retry: noReadRetry);
final catalogGroupsProvider = FutureProvider.autoDispose
    .family<List<CatalogGroup>, ExpiryScope>((ref, scope) async {
      final entries = await ref.watch(expiryEntriesProvider(scope).future);
      final index = await ref.watch(expiryRepositoryProvider).products(scope);
      return groupCatalog(index, entries);
    }, retry: noReadRetry);
final catalogDaysProvider = FutureProvider.autoDispose
    .family<List<int>, ExpiryScope>(
      (ref, scope) =>
          ref.watch(expiryRepositoryProvider).notificationDays(scope),
      retry: noReadRetry,
    );
