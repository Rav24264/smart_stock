import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/record_actions.dart';

class SupabaseRecordActions implements RecordActions {
  SupabaseRecordActions(this.client);
  final SupabaseClient client;
  @override
  Future<void> setDeleted(
    String store,
    String kind,
    String id, {
    bool deleted = true,
    String reason = '',
  }) async {
    await client
        .rpc(
          'set_record_deleted',
          params: {
            'p_store': store,
            'p_kind': kind,
            'p_id': id,
            'p_deleted': deleted,
            'p_reason': reason,
          },
        )
        .timeout(const Duration(seconds: 20));
  }

  @override
  Future<void> voidSale(String store, String id, String reason) async {
    await client
        .rpc(
          'void_sale',
          params: {'p_store': store, 'p_sale': id, 'p_reason': reason},
        )
        .timeout(const Duration(seconds: 20));
  }

  @override
  Future<Set<String>> hidden(String store) async {
    final result = <String>{};
    for (var start = 0; ; start += 500) {
      final rows = await client
          .from('record_hides')
          .select('kind,record_id')
          .eq('store_id', store)
          .order('kind')
          .order('record_id')
          .range(start, start + 499)
          .timeout(const Duration(seconds: 12));
      result.addAll(rows.map((r) => '${r['kind']}:${r['record_id']}'));
      if (rows.length < 500) break;
    }
    return result;
  }
}
