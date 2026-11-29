import '../../features/catalog/domain/product.dart';
import '../../features/reports/domain/report_repository.dart';
import '../../features/settings/domain/settings_repository.dart';
import '../domain/money.dart';
import 'snapshot_cache.dart';

final productCodec = SnapshotCodec<List<Product>>(
  (items) => items
      .map(
        (p) => {
          'id': p.id,
          'barcode': p.barcode,
          'name': p.name,
          'price': p.price.decimal,
          'currency': p.price.currency,
          'cost_currency': p.cost?.currency,
          'confirmed': p.priceConfirmed,
          'previous_sar': p.previousSaudiPrice?.decimal,
          'cost': p.cost?.decimal,
          'minimum': p.minimumStock,
          'status': p.status,
          'category': p.category,
          'description': p.description,
          'image_path': p.imagePath,
          'details': p.details,
        },
      )
      .toList(),
  (raw) => (raw as List)
      .map(
        (r) => Product(
          id: r['id'],
          barcode: r['barcode'],
          name: r['name'],
          price: Money.json(r['price'], currency: r['currency'] ?? 'SAR'),
          cost: r['cost'] == null
              ? null
              : Money.json(r['cost'], currency: r['cost_currency'] ?? 'SAR'),
          priceConfirmed: r['confirmed'] ?? true,
          previousSaudiPrice: r['previous_sar'] == null
              ? null
              : Money.json(r['previous_sar']),
          minimumStock: r['minimum'],
          status: r['status'],
          category: r['category'],
          description: r['description'],
          imagePath: r['image_path'],
          details: Map<String, String>.from(r['details'] ?? {}),
        ),
      )
      .toList(),
);
final batchCodec = SnapshotCodec<List<Batch>>(
  (items) => items
      .map(
        (b) => {
          'id': b.id,
          'product': b.productId,
          'name': b.productName,
          'expiration': b.expiration.toIso8601String(),
          'received': b.received,
          'remaining': b.remaining,
          'supplier': b.supplier,
          'production': b.production?.toIso8601String(),
          'notes': b.notes,
        },
      )
      .toList(),
  (raw) => (raw as List)
      .map(
        (r) => Batch(
          id: r['id'],
          productId: r['product'],
          productName: r['name'],
          expiration: DateTime.parse(r['expiration']),
          received: r['received'],
          remaining: r['remaining'],
          supplier: r['supplier'],
          production: r['production'] == null
              ? null
              : DateTime.parse(r['production']),
          notes: r['notes'] ?? '',
        ),
      )
      .toList(),
);
const dashboardCodec = SnapshotCodec<DashboardData>(
  _dashboardEncode,
  _dashboardDecode,
);
Object _dashboardEncode(DashboardData data) => data.values;
DashboardData _dashboardDecode(Object? raw) =>
    DashboardData(Map<String, dynamic>.from(raw as Map));
final settingsCodec = SnapshotCodec<StoreSettings>(
  (s) => {
    'name': s.name,
    'days': s.days,
    'push': s.pushEnabled,
    'currency': s.currency,
    'currency_revision': s.currencyRevision,
    'actions_revision': s.actionsRevision,
  },
  (raw) {
    final r = raw as Map;
    return StoreSettings(
      name: r['name'],
      days: List<int>.from(r['days']),
      pushEnabled: r['push'],
      currency: r['currency'] ?? 'SAR',
      currencyRevision: r['currency_revision'] ?? 0,
      actionsRevision: r['actions_revision'] ?? 0,
    );
  },
);
final rowsCodec = SnapshotCodec<List<Map<String, dynamic>>>(
  (rows) => rows,
  (raw) => (raw as List).map((r) => Map<String, dynamic>.from(r)).toList(),
);

SnapshotCodec<T> memoryCodec<T>() => SnapshotCodec<T>(
  (value) => null,
  (_) => throw StateError('Memory-only data is never decoded from disk'),
);
