import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/settings_repository.dart';

class SupabaseSettingsRepository implements SettingsRepository {
  SupabaseSettingsRepository(this.client);
  final SupabaseClient client;
  @override
  Future<StoreSettings> read(String store, {required bool owner}) async {
    final user = client.auth.currentUser?.id;
    if (user == null) throw StateError('سجّل الدخول لقراءة إعدادات المتجر');
    final results = await Future.wait([
      client.from('stores').select().eq('id', store).single(),
      // Members can read these settings under RLS since the unified catalog
      // migration. Employees must use the owner's actual alert schedule too.
      client.from('store_settings').select().eq('store_id', store).single(),
      client
          .from('notification_preferences')
          .select()
          .eq('user_id', user)
          .maybeSingle(),
    ]);
    final row = results[0]!;
    final settings = results[1];
    final pref = results[2];
    return StoreSettings(
      name: row['name'],
      currency: row['currency'] ?? 'SAR',
      currencyRevision: row['currency_revision'] ?? 0,
      actionsRevision: row['actions_revision'] ?? 0,
      days: List<int>.from(settings?['expiration_days'] ?? [30, 15, 7, 0]),
      pushEnabled: pref?['push_enabled'] ?? true,
    );
  }

  @override
  Future<void> save(String store, String name, List<int> days) async {
    await client.rpc(
      'save_settings',
      params: {'p_store': store, 'p_name': name, 'p_days': days},
    );
  }

  @override
  Future<void> setPush(bool enabled) async {
    await client.rpc('set_push_preference', params: {'p_enabled': enabled});
  }
}
