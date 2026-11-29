import '../../auth/domain/member.dart';

abstract interface class TeamRepository {
  Future<List<Member>> employees(String store);
  Future<void> create(
    String store,
    String name,
    String email,
    String password,
    Set<String> permissions,
  );
  Future<void> update(
    String store,
    Member member,
    String name,
    bool active,
    Set<String> permissions,
  );
}
