import 'dart:convert';
import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/sales_repository.dart';

class SupabaseSalesRepository implements SalesRepository {
  SupabaseSalesRepository(this.client);
  final SupabaseClient client;
  final _contexts = <String, Map<String, dynamic>>{};
  Future<Map<String, dynamic>> _context(String store) async =>
      _contexts[store] = await client
          .from('stores')
          .select()
          .eq('id', store)
          .single()
          .timeout(const Duration(seconds: 12));
  @override
  Future<String> currency(String store) async =>
      (await _context(store))['currency'] ?? 'SAR';
  @override
  Future<String?> lookup(String store, String key, List<CartLine> lines) async {
    final context = await _context(store);
    if (context['currency_revision'] == null) {
      throw const PostgrestException(
        message: 'تحديث العملة غير مطبق',
        code: 'PGRST202',
      );
    }
    return await client
            .rpc(
              'lookup_sale',
              params: {
                'p_store': store,
                'p_key': key,
                'p_items': lines.map((l) => l.request).toList(),
              },
            )
            .timeout(const Duration(seconds: 20))
        as String?;
  }

  @override
  Future<String> submit(String store, String key, List<CartLine> lines) async {
    final context = _contexts[store] ?? await _context(store);
    final modern = context['currency_revision'] != null;
    final currency = lines.first.price.currency;
    if (!modern && currency != 'SAR') {
      throw const PostgrestException(
        message: 'طبّق تحديث العملة أولًا',
        code: 'PGRST202',
      );
    }
    return await client
            .rpc(
              modern ? 'submit_sale_v2' : 'submit_sale',
              params: {
                'p_store': store,
                'p_key': key,
                'p_items': lines.map((l) => l.request).toList(),
                if (modern) 'p_currency': currency,
              },
            )
            .timeout(const Duration(seconds: 20))
        as String;
  }
}

class PreferencesPendingSaleStore implements PendingSaleStore {
  @override
  Future<PendingSale?> read(String user) async {
    final value = (await SharedPreferences.getInstance()).getString(
      'pending_sale_$user',
    );
    return value == null ? null : PendingSale.fromJson(jsonDecode(value));
  }

  @override
  Future<void> write(PendingSale sale) async {
    final saved = await (await SharedPreferences.getInstance()).setString(
      'pending_sale_${sale.user}',
      jsonEncode(sale.toJson()),
    );
    if (!saved) throw StateError('تعذر حفظ طلب البيع بأمان على الجهاز');
  }

  @override
  Future<void> clear(String user) async {
    final cleared = await (await SharedPreferences.getInstance()).remove(
      'pending_sale_$user',
    );
    if (!cleared) {
      throw StateError(
        'تم البيع؛ تعذر تنظيف الطلب المحلي. أعد المحاولة بالمفتاح نفسه.',
      );
    }
  }
}
