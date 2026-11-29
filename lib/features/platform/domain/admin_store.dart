enum StoreLifecycle { active, suspended, deleting }

enum PurgeStage { storage, database, accounts, complete }

class AdminStore {
  const AdminStore({
    required this.id,
    required this.name,
    required this.lifecycle,
    this.ownerName,
    this.ownerEmail,
    this.employees = 0,
    this.products = 0,
    this.sales = 0,
    this.jobId,
    this.stage,
    this.lastError,
  });
  final String id, name;
  final StoreLifecycle lifecycle;
  final String? ownerName, ownerEmail, jobId, lastError;
  final int employees, products, sales;
  final PurgeStage? stage;
}

class StorePurgeProgress {
  const StorePurgeProgress(this.stage, {this.busy = false});
  final PurgeStage stage;
  final bool busy;
  bool get complete => stage == PurgeStage.complete;
}

String purgeStageLabel(PurgeStage stage) => switch (stage) {
  PurgeStage.storage => 'حذف صور المتجر وملفاته',
  PurgeStage.database => 'حذف بيانات المتجر وسجلاته',
  PurgeStage.accounts => 'حذف حسابات المتجر الخاصة به',
  PurgeStage.complete => 'اكتمل الحذف النهائي',
};
