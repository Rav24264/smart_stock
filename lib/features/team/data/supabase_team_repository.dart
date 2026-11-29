import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/data/supabase_auth_repository.dart';
import '../../auth/domain/member.dart';
import '../domain/team_repository.dart';

class SupabaseTeamRepository implements TeamRepository {
  SupabaseTeamRepository(this.client);
  final SupabaseClient client;
  @override
  Future<List<Member>> employees(String store) async {
    final rows = await client
        .from('store_memberships')
        .select('*,profiles!inner(*),member_permissions(permission_code)')
        .eq('store_id', store)
        .order('created_at');
    return rows.map(memberFromJson).toList();
  }

  @override
  Future<void> create(
    String store,
    String name,
    String email,
    String password,
    Set<String> permissions,
  ) async {
    final response = await client.functions.invoke(
      'create-employee',
      body: {
        'store_id': store,
        'full_name': name,
        'email': email,
        'password': password,
        'permissions': permissions.toList(),
      },
    );
    if (response.status != 201) {
      throw StateError(response.data?['error'] ?? 'تعذر إنشاء الموظف');
    }
  }

  @override
  Future<void> update(
    String store,
    Member member,
    String name,
    bool active,
    Set<String> permissions,
  ) async {
    await client.rpc(
      'update_employee',
      params: {
        'p_store': store,
        'p_member': member.id,
        'p_name': name,
        'p_active': active,
        'p_permissions': permissions.toList(),
      },
    );
  }
}
