abstract interface class TrackedStockRepository {
  Future<String> receive(String store, String entry, int version, int quantity);
}

class ReceiveTrackedStock {
  const ReceiveTrackedStock(this.repository);
  final TrackedStockRepository repository;
  Future<String> call(String store, String entry, int version, int quantity) {
    if (quantity <= 0 || quantity > 2147483647) {
      throw const FormatException('أدخل كمية صحيحة أكبر من صفر');
    }
    return repository.receive(store, entry, version, quantity);
  }
}
