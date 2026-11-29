import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/tracked_stock_repository.dart';

class SupabaseTrackedStockRepository implements TrackedStockRepository {
  SupabaseTrackedStockRepository(this.client);
  final SupabaseClient client;
  @override
  Future<String> receive(
    String store,
    String entry,
    int version,
    int quantity,
  ) async =>
      await client
              .rpc(
                'receive_tracked_batch',
                params: {
                  'p_store': store,
                  'p_entry': entry,
                  'p_expected': version,
                  'p_quantity': quantity,
                },
              )
              .timeout(const Duration(seconds: 20))
          as String;
}
