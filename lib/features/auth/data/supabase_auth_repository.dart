import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/auth_repository.dart';
import '../domain/member.dart';
import '../domain/registration.dart';
import 'application_mapper.dart';

Member memberFromJson(Map<String, dynamic> row) {
  final profile = row['profiles'] as Map<String, dynamic>;
  return Member(
    id: row['id'],
    storeId: row['store_id'],
    userId: row['user_id'],
    name: row['display_name'] ?? profile['full_name'],
    email: profile['email'],
    owner: row['role'] == 'owner',
    active: row['active'],
    storeStatus: row['store_status'] ?? 'active',
    deleted: row['deleted_at'] != null,
    permissions: (row['member_permissions'] as List)
        .map((p) => p['permission_code'] as String)
        .toSet(),
  );
}

class SupabaseAuthRepository implements AuthRepository {
  SupabaseAuthRepository(this.client);
  final SupabaseClient client;
  @override
  String? get currentUserId => client.auth.currentUser?.id;
  @override
  Stream<AuthSignal> watchAuth() => client.auth.onAuthStateChange.map(
    (s) => AuthSignal(
      s.session?.user.id,
      passwordRecovery:
          s.event == AuthChangeEvent.passwordRecovery ||
          s.session?.user.userMetadata?['needs_password'] == true,
    ),
  );
  @override
  Future<Member?> currentMember() async {
    if (currentUserId == null) return null;
    final rows =
        await client.rpc('get_my_store_membership', params: const {}) as List;
    return rows.isEmpty
        ? null
        : memberFromJson(rows.first as Map<String, dynamic>);
  }

  @override
  Future<AccountStatus> accountStatus() async {
    final user = currentUserId;
    if (user == null) return const AccountStatus();
    final results = await Future.wait([
      client
          .from('platform_admins')
          .select('active')
          .eq('user_id', user)
          .maybeSingle(),
      client
          .from('store_applications')
          .select()
          .eq('user_id', user)
          .maybeSingle(),
    ]);
    final admin = results[0];
    final application = results[1];
    return AccountStatus(
      userId: user,
      platformAdmin: admin?['active'] == true,
      application: application == null
          ? null
          : applicationFromJson(application),
    );
  }

  @override
  Future<void> registerStore(OwnerRegistration registration) async {
    registration.validate();
    try {
      final result = await client.functions.invoke(
        'register-store',
        body: registration.toJson(),
      );
      if (result.status != 201) {
        throw StateError(result.data?['error'] ?? 'تعذر إرسال طلب التسجيل');
      }
    } on FunctionException catch (e) {
      final details = e.details;
      throw StateError(
        details is Map && details['error'] is String
            ? details['error'] as String
            : 'تعذر إرسال طلب التسجيل. حاول لاحقًا.',
      );
    }
  }

  @override
  Future<void> login(String email, String password) async {
    await client.auth.signInWithPassword(email: email, password: password);
  }

  @override
  Future<void> logout() => client.auth.signOut();
  @override
  Future<void> recover(String email) => client.auth.resetPasswordForEmail(
    email,
    redirectTo: 'smartstock://auth-callback',
  );
  @override
  Future<void> setPassword(String password) async {
    await client.auth.updateUser(
      UserAttributes(password: password, data: {'needs_password': false}),
    );
  }
}
