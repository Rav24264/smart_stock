import 'dart:async';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/domain/money.dart';
import '../domain/catalog_repository.dart';
import '../domain/product.dart';

class SupabaseCatalogRepository implements CatalogRepository {
  SupabaseCatalogRepository(this.client);
  final SupabaseClient client;
  final _images = <String, ({String url, DateTime until})>{};
  @override
  Future<List<Product>> products(String store) async {
    final rows = <Map<String, dynamic>>[];
    for (var start = 0; ; start += 500) {
      final page = await client
          .from('products')
          .select('*,categories(name)')
          .eq('store_id', store)
          .order('name')
          .order('id')
          .range(start, start + 499);
      rows.addAll(page);
      if (page.length < 500) break;
    }
    final paths = rows
        .map((row) => row['image_path'])
        .whereType<String>()
        .toSet()
        .toList();
    final urls = <String, String>{};
    final user = client.auth.currentUser?.id ?? 'anonymous';
    final missing = <String>[];
    for (final path in paths) {
      final cached = _images['$user/$path'];
      if (cached != null && cached.until.isAfter(DateTime.now())) {
        urls[path] = cached.url;
      } else {
        missing.add(path);
      }
    }
    if (missing.isNotEmpty) {
      try {
        final signed = await client.storage
            .from('product-images')
            .createSignedUrlsResult(missing, 3600)
            .timeout(const Duration(seconds: 4));
        for (final image in signed.whereType<SignedUrlSuccess>()) {
          urls[image.path] = image.signedUrl;
          _images['$user/${image.path}'] = (
            url: image.signedUrl,
            until: DateTime.now().add(const Duration(minutes: 50)),
          );
        }
        while (_images.length > 1000) {
          _images.remove(_images.keys.first);
        }
      } catch (_) {
        /* Unavailable thumbnails are shown without blocking real product data. */
      }
    }
    return rows
        .map(
          (row) => Product(
            id: row['id'],
            barcode: row['barcode'],
            name: row['name'],
            price: Money.json(
              row['selling_price'],
              currency: row['selling_currency'] ?? 'SAR',
            ),
            priceConfirmed: row['price_confirmed'] ?? true,
            previousSaudiPrice: row['legacy_sar_selling_price'] == null
                ? null
                : Money.json(row['legacy_sar_selling_price']),
            cost: row['purchase_cost'] == null
                ? null
                : Money.json(
                    row['purchase_cost'],
                    currency: row['purchase_currency'] ?? 'SAR',
                  ),
            minimumStock: row['minimum_stock'],
            status: row['status'],
            category: row['categories']?['name'] ?? '',
            description: row['description'],
            imagePath: row['image_path'],
            imageUrl: urls[row['image_path']],
            details: Map<String, String>.from(row['details'] ?? {}),
          ),
        )
        .toList();
  }

  @override
  Future<List<Batch>> batches(String store, {String? product}) async {
    final all = <Map<String, dynamic>>[];
    for (var start = 0; ; start += 500) {
      var query = client
          .from('inventory_batches')
          .select('*,products!inner(name)')
          .eq('store_id', store);
      if (product != null) query = query.eq('product_id', product);
      final page = await query
          .order('expiration_date')
          .order('id')
          .range(start, start + 499);
      all.addAll(page);
      if (page.length < 500) break;
    }
    return all
        .where((r) => r['deleted_at'] == null)
        .map(
          (r) => Batch(
            id: r['id'],
            productId: r['product_id'],
            productName: r['products']['name'],
            expiration: DateTime.parse(r['expiration_date']),
            received: r['received_quantity'],
            remaining: r['remaining_quantity'],
            supplier: r['supplier_batch_number'],
            production: r['production_date'] == null
                ? null
                : DateTime.parse(r['production_date']),
            notes: r['notes'] ?? '',
          ),
        )
        .toList();
  }

  @override
  Future<String> save(
    String store,
    ProductDraft draft, {
    String? product,
  }) async {
    draft.validate();
    final context = await client
        .from('stores')
        .select()
        .eq('id', store)
        .single()
        .timeout(const Duration(seconds: 12));
    final modern = context['currency_revision'] != null;
    if (!modern && draft.price.currency != 'SAR') {
      throw const PostgrestException(
        message: 'طبّق تحديث العملة أولًا',
        code: 'PGRST202',
      );
    }
    return await client.rpc(
      modern
          ? 'save_product_v3'
          : draft.details == null
          ? 'save_product'
          : 'save_product_v2',
      params: {
        'p_store': store,
        'p_product': product,
        'p_data': draft.toJson(),
      },
    ) as String;
  }

  @override
  Future<String> uploadImage(
    String store,
    Uint8List bytes,
    String extension,
  ) async {
    final ext = extension.toLowerCase();
    if (!['jpg', 'jpeg', 'png', 'webp'].contains(ext) ||
        bytes.length > 5242880) {
      throw const FormatException(
        'اختر صورة JPG أو PNG أو WebP بحجم أقل من 5 ميغابايت',
      );
    }
    final path = '$store/${const Uuid().v4()}.$ext';
    await client.storage
        .from('product-images')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: ext == 'jpg' ? 'image/jpeg' : 'image/$ext',
          ),
        );
    return path;
  }

  @override
  Future<void> addBatch(
    String store,
    String product,
    int quantity,
    DateTime expiration,
    String? supplier, {
    DateTime? production,
    String notes = '',
  }) async {
    await client.rpc(
      production == null && notes.isEmpty ? 'add_batch' : 'add_batch_v2',
      params: {
        'p_store': store,
        'p_product': product,
        'p_quantity': quantity,
        'p_expiration': expiration.toIso8601String().split('T').first,
        'p_supplier': supplier,
        if (production != null || notes.isNotEmpty)
          'p_production': production?.toIso8601String().split('T').first,
        if (production != null || notes.isNotEmpty) 'p_notes': notes,
      },
    );
  }

  @override
  Future<void> adjust(
    String store,
    String batch,
    int delta,
    String kind,
    String reason,
  ) async {
    await client.rpc(
      'adjust_inventory',
      params: {
        'p_store': store,
        'p_batch': batch,
        'p_delta': delta,
        'p_kind': kind,
        'p_reason': reason,
      },
    );
  }

  @override
  Stream<void> watchChanges(String store) {
    late StreamController<void> controller;
    RealtimeChannel? channel;
    controller = StreamController<void>(
      onListen: () {
        channel = client.channel('store-$store-${const Uuid().v4()}');
        for (final table in [
          'products',
          'inventory_batches',
          'expiry_entries',
          'sales',
          'inventory_movements',
          'expiration_alerts',
          'store_memberships',
          'store_settings',
        ]) {
          channel!.onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: table,
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'store_id',
              value: store,
            ),
            callback: (_) => controller.add(null),
          );
        }
        channel!.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'member_permissions',
          callback: (_) => controller.add(null),
        );
        channel!.subscribe((status, error) {
          if (status == RealtimeSubscribeStatus.channelError &&
              !controller.isClosed) {
            controller.addError(
              StateError('انقطع التحديث المباشر. اسحب لتحديث البيانات.'),
            );
          }
        });
      },
      onCancel: () async {
        if (channel != null) await client.removeChannel(channel!);
      },
    );
    return controller.stream;
  }
}
