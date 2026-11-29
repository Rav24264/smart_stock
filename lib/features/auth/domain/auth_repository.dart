import 'member.dart';
import 'registration.dart';

abstract interface class AuthRepository {
  String? get currentUserId;
  Stream<AuthSignal> watchAuth();
  Future<Member?> currentMember();
  Future<AccountStatus> accountStatus();
  Future<void> registerStore(OwnerRegistration registration);
  Future<void> login(String email, String password);
  Future<void> logout();
  Future<void> recover(String email);
  Future<void> setPassword(String password);
}

class Login {
  const Login(this.repository);
  final AuthRepository repository;
  Future<void> call(String email, String password) {
    if (!email.contains('@') || password.isEmpty) {
      throw const FormatException('أدخل البريد وكلمة المرور');
    }
    return repository.login(email.trim(), password);
  }
}
