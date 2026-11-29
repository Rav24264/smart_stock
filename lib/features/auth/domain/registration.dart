class OwnerRegistration {
  const OwnerRegistration({
    required this.name,
    required this.storeName,
    required this.email,
    required this.password,
  });
  final String name, storeName, email, password;
  void validate() {
    if (name.trim().length < 2 ||
        name.trim().length > 120 ||
        storeName.trim().length < 2 ||
        storeName.trim().length > 120 ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email.trim()) ||
        password.length < 12 ||
        password.length > 128) {
      throw const FormatException(
        'أدخل اسمك واسم المتجر وبريدًا صحيحًا وكلمة مرور من 12 إلى 128 حرفًا',
      );
    }
  }

  Map<String, dynamic> toJson() => {
    'full_name': name.trim(),
    'store_name': storeName.trim(),
    'email': email.trim().toLowerCase(),
    'password': password,
  };
}

enum ApplicationStatus { pending, approved, rejected }

class StoreApplication {
  const StoreApplication({
    required this.id,
    required this.name,
    required this.email,
    required this.storeName,
    required this.status,
    required this.createdAt,
    this.rejectionReason,
  });
  final String id, name, email, storeName;
  final ApplicationStatus status;
  final DateTime createdAt;
  final String? rejectionReason;
}

class AccountStatus {
  const AccountStatus({
    this.userId,
    this.platformAdmin = false,
    this.application,
  });
  final String? userId;
  final bool platformAdmin;
  final StoreApplication? application;
}
