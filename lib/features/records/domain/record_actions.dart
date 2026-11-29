abstract interface class RecordActions {
  Future<void> setDeleted(
    String store,
    String kind,
    String id, {
    bool deleted = true,
    String reason = '',
  });
  Future<void> voidSale(String store, String id, String reason);
  Future<Set<String>> hidden(String store);
}
