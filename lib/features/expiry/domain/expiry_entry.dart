import 'dart:convert';

enum ExpiryFilter { all, week, fortnight, month, expired }

const expiryFilterLabels = {
  ExpiryFilter.all: 'الكل',
  ExpiryFilter.week: 'خلال 7 أيام',
  ExpiryFilter.fortnight: 'خلال 15 يومًا',
  ExpiryFilter.month: 'خلال 30 يومًا',
  ExpiryFilter.expired: 'المنتهية',
};
const productDetailLabels = {
  'manufacturer': 'الشركة المصنّعة',
  'country': 'بلد المنشأ',
  'ingredients': 'المكونات',
  'allergens': 'مسببات الحساسية',
  'nutrition': 'المعلومات الغذائية',
  'storage': 'تعليمات التخزين',
  'pack_size': 'حجم العبوة',
};

DateTime dateOnly(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);
String isoDay(DateTime value) => value.toIso8601String().substring(0, 10);

class ExpiryEntry {
  const ExpiryEntry({
    required this.id,
    required this.barcode,
    required this.name,
    required this.expiration,
    this.production,
    this.batchNumber = '',
    this.notes = '',
    this.details = const {},
    this.version = 0,
    this.deleted = false,
    this.pending = false,
    this.conflict = false,
    this.updatedAt,
    this.origin = 'expiry',
    this.productId,
    this.quantity,
  });
  final String id, barcode, name, batchNumber, notes;
  final String origin;
  final String? productId;
  final int? quantity;
  final DateTime expiration;
  final DateTime? production, updatedAt;
  final Map<String, String> details;
  final int version;
  final bool deleted, pending, conflict;
  int daysLeft(DateTime today) =>
      dateOnly(expiration).difference(dateOnly(today)).inDays;
  bool matches(ExpiryFilter filter, DateTime today, String search) {
    if (deleted && !conflict) return false;
    final q = search.trim().toLowerCase();
    if (q.isNotEmpty &&
        !'$name $barcode $batchNumber $notes'.toLowerCase().contains(q)) {
      return false;
    }
    final days = daysLeft(today);
    return switch (filter) {
      ExpiryFilter.all => true,
      ExpiryFilter.expired => days < 0,
      ExpiryFilter.week => days >= 0 && days <= 7,
      ExpiryFilter.fortnight => days >= 0 && days <= 15,
      ExpiryFilter.month => days >= 0 && days <= 30,
    };
  }

  void validate() {
    if (!RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(id) ||
        barcode.trim().isEmpty ||
        barcode.length > 100 ||
        name.trim().length < 2 ||
        name.length > 160 ||
        batchNumber.length > 160 ||
        notes.length > 4000 ||
        (production != null &&
            dateOnly(production!).isAfter(dateOnly(expiration))) ||
        details.entries.any(
          (e) =>
              !productDetailLabels.containsKey(e.key) || e.value.length > 4000,
        )) {
      throw const FormatException(
        'تحقق من الاسم والباركود وتاريخي الإنتاج والانتهاء وطول الملاحظات',
      );
    }
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'barcode': barcode.trim(),
    'name': name.trim(),
    'production_date': production == null ? null : isoDay(production!),
    'expiration_date': isoDay(expiration),
    'batch_number': batchNumber.trim(),
    'notes': notes,
    'details': details,
    'version': version,
    'origin': origin,
    'product_id': productId,
    'remaining_quantity': quantity,
    'deleted': deleted,
  };
  factory ExpiryEntry.fromJson(Map<String, dynamic> r) => ExpiryEntry(
    id: r['id'] as String,
    origin: r['origin'] as String? ?? 'expiry',
    productId: r['product_id'] as String?,
    quantity: r['remaining_quantity'] as int?,
    barcode: r['barcode'] as String,
    name: r['name'] as String,
    expiration: DateTime.parse(r['expiration_date'] as String),
    production: r['production_date'] == null
        ? null
        : DateTime.parse(r['production_date'] as String),
    batchNumber: r['batch_number'] as String? ?? '',
    notes: r['notes'] as String? ?? '',
    details: Map<String, String>.from(
      r['details'] is String ? jsonDecode(r['details']) : r['details'] ?? {},
    ),
    version: r['version'] as int? ?? 0,
    deleted: r['deleted'] == true || r['deleted'] == 1,
    pending: r['pending'] == 1 || r['pending'] == true,
    conflict: r['conflict'] == 1 || r['conflict'] == true,
    updatedAt: r['updated_at'] == null
        ? null
        : DateTime.parse(r['updated_at'] as String),
  );
  ExpiryEntry copy({
    int? version,
    bool? deleted,
    bool? pending,
    bool? conflict,
  }) => ExpiryEntry(
    id: id,
    barcode: barcode,
    name: name,
    expiration: expiration,
    production: production,
    batchNumber: batchNumber,
    notes: notes,
    details: details,
    version: version ?? this.version,
    deleted: deleted ?? this.deleted,
    pending: pending ?? this.pending,
    conflict: conflict ?? this.conflict,
    updatedAt: updatedAt,
    origin: origin,
    productId: productId,
    quantity: quantity,
  );
}

class CatalogProduct {
  const CatalogProduct({
    required this.id,
    required this.barcode,
    required this.name,
    this.description = '',
    this.details = const {},
    this.archived = false,
    this.hasBatches = false,
  });
  final String id, barcode, name, description;
  final Map<String, String> details;
  final bool archived;
  final bool hasBatches;
  Map<String, dynamic> toJson() => {
    'id': id,
    'barcode': barcode,
    'name': name,
    'description': description,
    'details': details,
    'archived': archived,
    'has_batches': hasBatches,
  };
  factory CatalogProduct.fromJson(Map<String, dynamic> row) => CatalogProduct(
    id: row['id'],
    barcode: row['barcode'],
    name: row['name'],
    description: row['description'] ?? '',
    details: Map<String, String>.from(row['details'] ?? {}),
    archived: row['archived'] == true || row['status'] == 'archived',
    hasBatches: row['has_batches'] == true,
  );
}

class CatalogGroup {
  const CatalogGroup(this.product, this.batches);
  final CatalogProduct product;
  final List<ExpiryEntry> batches;
  String get barcode => product.barcode;
  String get name =>
      batches.where((e) => e.pending && !e.deleted).firstOrNull?.name ??
      product.name;
  Map<String, String> get details =>
      batches.where((e) => e.pending && !e.deleted).firstOrNull?.details ??
      product.details;
}

List<CatalogGroup> groupCatalog(
  List<CatalogProduct> products,
  List<ExpiryEntry> entries,
) {
  final groups = <String, List<ExpiryEntry>>{};
  for (final entry in entries.where((e) => !e.deleted || e.conflict)) {
    groups.putIfAbsent(entry.barcode, () => []).add(entry);
  }
  final index = {for (final p in products) p.barcode: p};
  for (final e in entries) {
    index.putIfAbsent(
      e.barcode,
      () => CatalogProduct(
        id: e.productId ?? e.id,
        barcode: e.barcode,
        name: e.name,
        details: e.details,
      ),
    );
  }
  return index.values
      .where((p) => !p.archived)
      .map((p) => CatalogGroup(p, groups[p.barcode] ?? []))
      .toList()
    ..sort((a, b) => a.name.compareTo(b.name));
}

class ExpiryScope {
  const ExpiryScope({
    required this.project,
    required this.user,
    required this.store,
    required this.name,
  });
  final String project, user, store, name;
  String get key => jsonEncode([project, user, store]);
  @override
  bool operator ==(Object other) =>
      other is ExpiryScope && other.key == key && other.name == name;
  @override
  int get hashCode => Object.hash(key, name);
  Map<String, dynamic> toJson() => {
    'project': project,
    'user': user,
    'store': store,
    'name': name,
  };
  factory ExpiryScope.fromJson(Map<String, dynamic> r) => ExpiryScope(
    project: r['project'],
    user: r['user'],
    store: r['store'],
    name: r['name'],
  );
}
