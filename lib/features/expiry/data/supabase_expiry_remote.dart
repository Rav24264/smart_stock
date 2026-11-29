import 'package:supabase_flutter/supabase_flutter.dart';

import 'dart:async';

import '../domain/expiry_entry.dart';
import 'sqlite_expiry_repository.dart';

class SupabaseExpiryRemote implements ExpiryRemote, CatalogIndexSource {
  SupabaseExpiryRemote(this.client);
  final SupabaseClient client;
  void _identity(ExpiryScope scope) {
    if (client.auth.currentUser?.id != scope.user) {
      throw StateError(
        'سجّل الدخول بالحساب المرتبط بهذه المنتجات لإجراء المزامنة',
      );
    }
  }

  @override
  Future<ExpiryEntry> push(
    ExpiryScope scope,
    ExpiryEntry entry,
    String operation,
  ) async {
    _identity(scope);
    try {
      final row = await client
          .rpc(
            'sync_catalog_entry',
            params: {
              'p_store': scope.store,
              'p_id': entry.id,
              'p_operation': operation,
              'p_expected': entry.version,
              'p_data': entry.toJson(),
            },
          )
          .timeout(const Duration(seconds: 15));
      return ExpiryEntry.fromJson(Map<String, dynamic>.from(row));
    } on PostgrestException catch (e) {
      if (e.code == '40001') throw const ExpiryConflict();
      rethrow;
    }
  }

  @override
  Future<List<ExpiryEntry>> pull(ExpiryScope scope) async {
    _identity(scope);
    // A function validates membership even for an empty table (RLS alone returns []).
    await client
        .rpc('check_expiry_access', params: {'p_store': scope.store})
        .timeout(const Duration(seconds: 12));
    final all = <ExpiryEntry>[];
    final budget = Stopwatch()..start();
    for (var start = 0; ; start += 500) {
      if (budget.elapsed > const Duration(seconds: 20)) {
        throw TimeoutException(
          'لم يكتمل تحديث المنتجات؛ أعد المزامنة بعد تحسن الاتصال',
        );
      }
      final rows = await client
          .from('catalog_expiry_entries')
          .select()
          .eq('store_id', scope.store)
          .order('id')
          .range(start, start + 499)
          .timeout(const Duration(seconds: 12));
      all.addAll(rows.map((r) => ExpiryEntry.fromJson(r)));
      if (rows.length < 500) return all;
    }
  }

  @override
  Future<List<CatalogProduct>> products(ExpiryScope scope) async {
    _identity(scope);
    final all = <CatalogProduct>[];
    final budget = Stopwatch()..start();
    for (var start = 0; ; start += 500) {
      if (budget.elapsed > const Duration(seconds: 20)) {
        throw TimeoutException('لم يكتمل تحديث المنتجات؛ حاول مجددًا');
      }
      final rows = await client
          .from('catalog_product_index')
          .select()
          .eq('store_id', scope.store)
          .order('id')
          .range(start, start + 499)
          .timeout(const Duration(seconds: 12));
      all.addAll(rows.map(CatalogProduct.fromJson));
      if (rows.length < 500) return all;
    }
  }

  @override
  Future<List<int>> notificationDays(ExpiryScope scope) async {
    _identity(scope);
    final row = await client
        .from('store_settings')
        .select('expiration_days')
        .eq('store_id', scope.store)
        .single()
        .timeout(const Duration(seconds: 12));
    return List<int>.from(row['expiration_days']);
  }

  @override
  Future<bool> notificationEnabled(ExpiryScope scope) async {
    _identity(scope);
    final row = await client
        .from('notification_preferences')
        .select('push_enabled')
        .eq('user_id', scope.user)
        .maybeSingle()
        .timeout(const Duration(seconds: 12));
    return row?['push_enabled'] as bool? ?? true;
  }
}
