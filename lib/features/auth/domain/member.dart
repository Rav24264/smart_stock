const permissionLabels = <String, String>{
  'products.view': 'عرض المنتجات',
  'products.add': 'إضافة المنتجات',
  'products.edit': 'تعديل المنتجات',
  'batches.add': 'إضافة دفعات',
  'sales.create': 'تسجيل المبيعات',
  'sales.view': 'سجل المبيعات',
  'sales.void': 'إلغاء المبيعات وإرجاع المخزون',
  'inventory.adjust': 'تصحيح المخزون',
  'waste.manage': 'إدارة التالف',
  'alerts.view': 'عرض التنبيهات',
  'reports.view': 'عرض التقارير',
};

class Member {
  const Member({
    required this.id,
    required this.storeId,
    required this.userId,
    required this.name,
    required this.email,
    required this.owner,
    required this.active,
    required this.permissions,
    this.deleted = false,
    this.storeStatus = 'active',
  });
  final String id, storeId, userId, name, email;
  final String storeStatus;
  final bool owner, active, deleted;
  final Set<String> permissions;
  bool can(String code) =>
      active && !deleted && (owner || permissions.contains(code));
}

class AuthSignal {
  const AuthSignal(this.userId, {this.passwordRecovery = false});
  final String? userId;
  final bool passwordRecovery;
}
