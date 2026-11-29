class StoreSettings {
  const StoreSettings({
    required this.name,
    required this.days,
    required this.pushEnabled,
    this.currency = 'SAR',
    this.currencyRevision = 0,
    this.actionsRevision = 0,
  });
  final String name;
  final List<int> days;
  final bool pushEnabled;
  final String currency;
  final int currencyRevision, actionsRevision;
}

abstract interface class SettingsRepository {
  Future<StoreSettings> read(String store, {required bool owner});
  Future<void> save(String store, String name, List<int> days);
  Future<void> setPush(bool enabled);
}
