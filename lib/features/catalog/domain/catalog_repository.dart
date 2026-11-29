import 'dart:typed_data';

import 'product.dart';

abstract interface class CatalogRepository {
  Future<List<Product>> products(String store);
  Future<List<Batch>> batches(String store, {String? product});
  Future<String> save(String store, ProductDraft draft, {String? product});
  Future<String> uploadImage(String store, Uint8List bytes, String extension);
  Future<void> addBatch(
    String store,
    String product,
    int quantity,
    DateTime expiration,
    String? supplier, {
    DateTime? production,
    String notes = '',
  });
  Future<void> adjust(
    String store,
    String batch,
    int delta,
    String kind,
    String reason,
  );
  Stream<void> watchChanges(String store);
}

class AddBatch {
  const AddBatch(this.repository);
  final CatalogRepository repository;
  Future<void> call(
    String store,
    String product,
    int quantity,
    DateTime expiration,
    String? supplier, {
    DateTime? production,
    String notes = '',
  }) {
    if (quantity <= 0) throw const FormatException('أدخل كمية أكبر من صفر');
    if (production != null && production.isAfter(expiration) ||
        notes.length > 4000) {
      throw const FormatException('تحقق من تاريخ الإنتاج والملاحظات');
    }
    return repository.addBatch(
      store,
      product,
      quantity,
      expiration,
      supplier,
      production: production,
      notes: notes,
    );
  }
}
