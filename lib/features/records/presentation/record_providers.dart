import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/cache/cached_query.dart';
import '../domain/record_actions.dart';
import '../data/supabase_record_actions.dart';

final recordActionsProvider = Provider<RecordActions>(
  (ref) => SupabaseRecordActions(ref.watch(clientProvider)),
);
final hiddenRecordsProvider = FutureProvider<Set<String>>((ref) async {
  final settings = await ref.watch(settingsProvider.future);
  if (settings.actionsRevision == 0) return {};
  return ref.watch(recordActionsProvider).hidden(requireMember(ref).storeId);
}, retry: noReadRetry);

final visibleAlertsProvider = FutureProvider<List<Map<String, dynamic>>>((
  ref,
) async {
  final rows = await ref.watch(alertsProvider.future);
  final hidden = await ref.watch(hiddenRecordsProvider.future);
  return rows.where((r) => !hidden.contains('alert:${r['id']}')).toList();
}, retry: noReadRetry);
