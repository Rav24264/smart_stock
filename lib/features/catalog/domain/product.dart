import '../../../core/domain/money.dart';

class Product {
  const Product({
    required this.id,
    required this.barcode,
    required this.name,
    required this.price,
    required this.minimumStock,
    required this.status,
    this.cost,
    this.category = '',
    this.description = '',
    this.imagePath,
    this.imageUrl,
    this.details = const {},
    this.priceConfirmed = true,
    this.previousSaudiPrice,
  });
  final String id, barcode, name, status, category, description;
  final Money price;
  final Money? cost;
  final int minimumStock;
  final String? imagePath, imageUrl;
  final Map<String, String> details;
  final bool priceConfirmed;
  final Money? previousSaudiPrice;
  bool pricedFor(String currency) =>
      priceConfirmed && price.currency == currency;
}

class Batch {
  const Batch({
    required this.id,
    required this.productId,
    required this.productName,
    required this.expiration,
    required this.received,
    required this.remaining,
    this.supplier,
    this.production,
    this.notes = '',
  });
  final String id, productId, productName;
  final DateTime expiration;
  final int received, remaining;
  final String? supplier;
  final DateTime? production;
  final String notes;
  bool expiredAt(DateTime today) =>
      expiration.isBefore(DateTime(today.year, today.month, today.day));
  bool sellableAt(DateTime today) => remaining > 0 && !expiredAt(today);
}

class ProductDraft {
  const ProductDraft({
    required this.barcode,
    required this.name,
    required this.price,
    required this.minimumStock,
    this.cost,
    this.category = '',
    this.description = '',
    this.status = 'active',
    this.imagePath,
    this.details,
    this.confirmPrice = false,
  });
  final String barcode, name, category, description, status;
  final Money price;
  final Money? cost;
  final int minimumStock;
  final String? imagePath;
  final Map<String, String>? details;
  final bool confirmPrice;
  void validate() {
    if (name.trim().length < 2 ||
        barcode.trim().isEmpty ||
        barcode.length > 100 ||
        minimumStock < 0 ||
        price.cents < 0) {
      throw const FormatException(
        'تحقق من اسم المنتج والباركود والسعر والحد الأدنى',
      );
    }
  }

  Map<String, dynamic> toJson() => {
    'barcode': barcode.trim(),
    'name': name.trim(),
    'category': category.trim(),
    'description': description.trim(),
    'selling_price': price.decimal,
    'selling_currency': price.currency,
    'purchase_currency': cost?.currency ?? price.currency,
    'confirm_price': confirmPrice,
    'purchase_cost': cost?.decimal,
    'minimum_stock': minimumStock,
    'status': status,
    'image_path': imagePath,
    if (details != null) 'details': details,
  };
}
