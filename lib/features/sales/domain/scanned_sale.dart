import '../../catalog/domain/product.dart';
import 'sales_repository.dart';

const maxSaleQuantity = 1000000;

/// One SKU per camera session, regardless of repeated video frames.
class BarcodeBasket {
  final _seen = <String>{};
  final _codes = <String>[];
  List<String> get codes => List.unmodifiable(_codes);
  bool get full => _codes.length >= 100;
  bool capture(Iterable<String> values) {
    var changed = false;
    for (final raw in values) {
      final code = raw.trim();
      if (code.isEmpty || code.length > 100 || _seen.contains(code) || full) {
        continue;
      }
      _seen.add(code);
      _codes.add(code);
      changed = true;
    }
    return changed;
  }

  void remove(String code) => _codes.remove(code);
}

class ScannedProduct {
  const ScannedProduct(
    this.code,
    this.product,
    this.available,
    this.existing, {
    this.currency = 'YER',
  });
  final String currency;
  final String code;
  final Product? product;
  final int available;
  final CartLine? existing;
  bool get selectable =>
      product != null &&
      product!.status == 'active' &&
      available > 0 &&
      product!.pricedFor(currency);
}

List<ScannedProduct> resolveScannedProducts(
  Iterable<String> codes,
  List<Product> products,
  List<Batch> batches,
  List<CartLine> cart,
  DateTime today, {
  String currency = 'YER',
}) => [
  for (final code in codes.toSet())
    (() {
      final p = products.where((p) => p.barcode == code).firstOrNull;
      final current = cart.where((l) => l.productId == p?.id).firstOrNull;
      final stock = batches
          .where(
            (b) =>
                b.productId == p?.id &&
                b.sellableAt(today) &&
                (current?.batchId == null || b.id == current!.batchId),
          )
          .fold(0, (sum, b) => sum + b.remaining);
      return ScannedProduct(code, p, stock, current, currency: currency);
    })(),
];

void validateSaleQuantity(int quantity, int available) {
  if (quantity <= 0 || quantity > maxSaleQuantity) {
    throw const FormatException('أدخل كمية صحيحة أكبر من صفر');
  }
  if (quantity > available) {
    throw FormatException(
      'الكمية المطلوبة أكبر من المخزون الصالح للبيع ($available)',
    );
  }
}

List<CartLine> mergeCartLines(
  List<CartLine> current,
  Iterable<CartLine> additions,
) {
  final lines = [...current];
  for (final line in additions) {
    if (lines.isNotEmpty && lines.first.price.currency != line.price.currency) {
      throw StateError('حدّث أسعار السلة بعملة المتجر قبل إضافة أصناف جديدة');
    }
    if (line.quantity <= 0 || line.quantity > maxSaleQuantity) {
      throw const FormatException('تحقق من الكمية');
    }
    final index = lines.indexWhere((l) => l.productId == line.productId);
    if (index < 0) {
      if (lines.length >= 100) {
        throw StateError('الحد الأقصى 100 صنف لكل عملية بيع');
      }
      lines.add(line);
      continue;
    }
    final prior = lines[index];
    if (prior.batchId != line.batchId) {
      throw StateError('للمنتج دفعة مختارة مختلفة. عدّل سطره في السلة.');
    }
    final total = prior.quantity + line.quantity;
    if (total > maxSaleQuantity) {
      throw const FormatException('الكمية أكبر من الحد المسموح');
    }
    lines[index] = CartLine(
      productId: line.productId,
      name: line.name,
      price: line.price,
      quantity: total,
      batchId: line.batchId,
    );
  }
  return List.unmodifiable(lines);
}
