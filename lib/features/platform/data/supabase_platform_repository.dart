import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/data/application_mapper.dart';
import '../../auth/domain/registration.dart';
import '../domain/platform_repository.dart';
import '../domain/admin_store.dart';

class SupabasePlatformRepository implements PlatformRepository {
  SupabasePlatformRepository(this.client);
  final SupabaseClient client;
  @override
  Future<List<AdminStore>> stores() async {
    final rows = <dynamic>[];
    for (var start = 0; ; start += 500) {
      final page =
          await client
                  .rpc('platform_stores', params: const {})
                  .range(start, start + 499)
              as List;
      rows.addAll(page);
      if (page.length < 500) break;
    }
    return rows.map((value) {
      final row = value as Map<String, dynamic>;
      return AdminStore(
        id: row['id'] as String,
        name: row['name'] as String,
        lifecycle: StoreLifecycle.values.byName(row['lifecycle'] as String),
        ownerName: row['owner_name'] as String?,
        ownerEmail: row['owner_email'] as String?,
        employees: (row['employees'] as num).toInt(),
        products: (row['products'] as num).toInt(),
        sales: (row['sales'] as num).toInt(),
        jobId: row['job_id'] as String?,
        stage: row['stage'] == null
            ? null
            : PurgeStage.values.byName(row['stage'] as String),
        lastError: row['last_error'] as String?,
      );
    }).toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  @override
  Future<void> setStoreActive(String store, {required bool active}) async {
    await client.rpc(
      'set_store_active',
      params: {'p_store': store, 'p_active': active},
    );
  }

  @override
  Future<String> beginStorePurge(String store, String confirmation) async =>
      await client.rpc(
        'begin_store_purge',
        params: {'p_store': store, 'p_confirmation': confirmation},
      ) as String;

  @override
  Future<StorePurgeProgress> continueStorePurge(String job) async {
    try {
      final response = await client.functions.invoke(
        'purge-store',
        body: {'job_id': job},
      );
      final data = response.data;
      if (data is! Map || (response.status != 200 && response.status != 202)) {
        throw StateError('لم يكتمل الحذف. حدّث القائمة ثم أعد المتابعة.');
      }
      final stage = PurgeStage.values.byName(data['stage'] as String);
      if ((data['complete'] == true) != (stage == PurgeStage.complete) ||
          (stage == PurgeStage.complete && response.status != 200)) {
        throw StateError('لم يؤكد الخادم اكتمال الحذف. أعد تحديث القائمة.');
      }
      return StorePurgeProgress(stage, busy: data['busy'] == true);
    } on FunctionException catch (e) {
      final data = e.details;
      throw StateError(
        data is Map && data['error'] is String
            ? data['error'] as String
            : 'لم يكتمل الحذف. تحقق من نشر الدالة ثم أعد المتابعة.',
      );
    }
  }

  @override
  Future<List<StoreApplication>> applications() async {
    final rows = <Map<String, dynamic>>[];
    for (var start = 0; ; start += 500) {
      final page = await client
          .from('store_applications')
          .select()
          .order('created_at', ascending: false)
          .order('id')
          .range(start, start + 499);
      rows.addAll(page);
      if (page.length < 500) break;
    }
    return rows.map(applicationFromJson).toList();
  }

  @override
  Future<void> review(
    String application, {
    required bool approve,
    String? reason,
  }) async {
    await client.rpc(
      'review_store_application',
      params: {
        'p_application': application,
        'p_approve': approve,
        'p_reason': reason,
      },
    );
  }
}
