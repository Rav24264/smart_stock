import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/report_repository.dart';

class SupabaseReportRepository implements ReportRepository {
  SupabaseReportRepository(this.client);
  final SupabaseClient client;
  Future<List<Map<String, dynamic>>> _read(
    String table,
    String columns,
    String store, {
    DateTime? from,
    DateTime? to,
    bool waste = false,
  }) async {
    final rows = <Map<String, dynamic>>[];
    for (var start = 0; ; start += 500) {
      var query = client.from(table).select(columns).eq('store_id', store);
      if (from != null) {
        final date = from.toUtc().toIso8601String();
        query = table == 'expiration_alerts'
            ? query.or(
                'created_at.gte.$date,and(kind.neq.expiry,resolved_at.is.null)',
              )
            : query.gte('created_at', date);
      }
      if (to != null) {
        query = query.lt('created_at', to.toUtc().toIso8601String());
      }
      if (waste) query = query.inFilter('kind', ['damaged', 'expired', 'loss']);
      final page = await query
          .order('created_at', ascending: false)
          .order('id')
          .range(start, start + 499);
      rows.addAll(page);
      if (page.length < 500) break;
    }
    return rows;
  }

  @override
  Future<DashboardData> dashboard(String store) async => DashboardData(
    Map<String, dynamic>.from(
      await client.rpc('dashboard', params: {'p_store': store}),
    ),
  );
  @override
  Future<List<Map<String, dynamic>>> sales(
    String store,
    DateTime from,
    DateTime to,
  ) => _read('sales', '*,sale_items(*)', store, from: from, to: to);
  @override
  Future<List<Map<String, dynamic>>> movements(
    String store,
    DateTime from,
    DateTime to, {
    bool wasteOnly = false,
  }) async =>
      (await _read(
            'inventory_movements',
            '*,inventory_batches(products(name))',
            store,
            from: from,
            to: to,
            waste: wasteOnly,
          ))
          .map(
            (row) => {
              ...row,
              'products': row['inventory_batches']?['products'],
            },
          )
          .toList();
  @override
  Future<List<Map<String, dynamic>>> audit(
    String store,
    DateTime from,
    DateTime to,
  ) => _read('audit_logs', '*,profiles(full_name)', store, from: from, to: to);
  @override
  Future<List<Map<String, dynamic>>> alerts(String store) => _read(
    'expiration_alerts',
    '*,inventory_batches(remaining_quantity,expiration_date),expiry_entries(deleted,expiration_date)',
    store,
    from: DateTime.now().subtract(const Duration(days: 90)),
  );
}
