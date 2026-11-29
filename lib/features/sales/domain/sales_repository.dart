import '../../catalog/domain/product.dart';
import '../../../core/domain/money.dart';

class CartLine {
  const CartLine({
    required this.productId,
    required this.name,
    required this.price,
    required this.quantity,
    this.batchId,
  });
  factory CartLine.product(Product p, int quantity, String? batch) => CartLine(
    productId: p.id,
    name: p.name,
    price: p.price,
    quantity: quantity,
    batchId: batch,
  );
  final String productId, name;
  final Money price;
  final int quantity;
  final String? batchId;
  Money get total => price * quantity;
  Map<String, dynamic> get request => {
    'product_id': productId,
    'quantity': quantity,
    if (batchId != null) 'batch_id': batchId,
  };
  Map<String, dynamic> toJson() => {
    ...request,
    'name': name,
    'price': price.decimal,
    'currency': price.currency,
  };
  factory CartLine.fromJson(Map<String, dynamic> j) => CartLine(
    productId: j['product_id'],
    name: j['name'],
    price: Money.parse(j['price'], currency: j['currency'] ?? 'SAR'),
    quantity: j['quantity'],
    batchId: j['batch_id'],
  );
}

class PendingSale {
  const PendingSale({
    required this.key,
    required this.store,
    required this.user,
    required this.lines,
  });
  final String key, store, user;
  final List<CartLine> lines;
  String get currency => lines.isEmpty ? 'SAR' : lines.first.price.currency;
  Map<String, dynamic> toJson() => {
    'key': key,
    'store': store,
    'user': user,
    'lines': lines.map((l) => l.toJson()).toList(),
  };
  factory PendingSale.fromJson(Map<String, dynamic> j) => PendingSale(
    key: j['key'],
    store: j['store'],
    user: j['user'],
    lines: (j['lines'] as List)
        .map((l) => CartLine.fromJson(Map<String, dynamic>.from(l)))
        .toList(),
  );
}

abstract interface class PendingSaleStore {
  Future<PendingSale?> read(String user);
  Future<void> write(PendingSale sale);
  Future<void> clear(String user);
}

abstract interface class SalesRepository {
  Future<String> currency(String store);
  Future<String?> lookup(String store, String key, List<CartLine> lines);
  Future<String> submit(String store, String key, List<CartLine> lines);
}

class SubmitSale {
  const SubmitSale(this.repository);
  final SalesRepository repository;
  Future<String> call(PendingSale sale) {
    if (sale.lines.isEmpty ||
        sale.lines.any((l) => l.quantity <= 0 || l.quantity > 1000000) ||
        sale.lines.map((l) => l.price.currency).toSet().length != 1 ||
        sale.lines.map((l) => l.productId).toSet().length !=
            sale.lines.length) {
      throw const FormatException('تحقق من كميات السلة');
    }
    return repository.submit(sale.store, sale.key, sale.lines);
  }
}
