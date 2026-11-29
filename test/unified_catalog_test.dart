import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:smart_stock/features/expiry/domain/expiry_entry.dart';
import 'package:smart_stock/features/expiry/data/sqlite_expiry_repository.dart';

import 'expiry_workspace_test.dart' show Remote, scope, entry;

void main() {
  sqfliteFfiInit();
  test('one canonical product groups legacy stock and expiry batches', () {
    final stock = ExpiryEntry.fromJson({
      ...entry(1).toJson(),
      'origin': 'stock',
      'product_id': 'product',
      'remaining_quantity': 8,
    });
    final simple = ExpiryEntry.fromJson({
      ...entry(2).toJson(),
      'barcode': stock.barcode,
      'product_id': 'product',
    });
    final groups = groupCatalog(
      [
        CatalogProduct(
          id: 'product',
          barcode: stock.barcode,
          name: 'Canonical',
          hasBatches: true,
        ),
      ],
      [stock, simple],
    );
    expect(groups.length, 1);
    expect(groups.single.batches.length, 2);
    expect(groups.single.name, 'Canonical');
    expect(groups.single.batches.first.quantity, 8);
  });
  test(
    'sold-out products remain available for restocking while archived hide',
    () {
      final groups = groupCatalog(
        const [
          CatalogProduct(id: 'empty', barcode: 'empty', name: 'Empty'),
          CatalogProduct(
            id: 'sold',
            barcode: '6281',
            name: 'Sold',
            hasBatches: true,
          ),
          CatalogProduct(
            id: 'old',
            barcode: '6282',
            name: 'Old',
            archived: true,
          ),
        ],
        [entry(1).copy(deleted: true), entry(2)],
      );
      expect(groups.map((g) => g.product.id), ['empty', 'sold']);
    },
  );
  test(
    'pending metadata displays under same product until server responds',
    () {
      final groups = groupCatalog(
        const [CatalogProduct(id: 'product', barcode: '6281', name: 'Old')],
        [entry(1, name: 'Edited').copy(pending: true)],
      );
      expect(groups.single.name, 'Edited');
    },
  );
  test(
    'real version 1 SQLite upgrade preserves pending operation and fields',
    () async {
      final dir = await Directory.systemTemp.createTemp('catalog-upgrade-');
      final file = '${dir.path}/data.sqlite';
      final old = await databaseFactoryFfi.openDatabase(
        file,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (d, _) async {
            await d.execute(
              'CREATE TABLE entries(scope TEXT NOT NULL,id TEXT NOT NULL,data TEXT NOT NULL,expiration TEXT NOT NULL,version INTEGER NOT NULL,pending INTEGER NOT NULL,conflict INTEGER NOT NULL DEFAULT 0,operation TEXT NOT NULL,PRIMARY KEY(scope,id))',
            );
            await d.execute(
              'CREATE TABLE preferences(scope TEXT PRIMARY KEY,days TEXT NOT NULL)',
            );
            await d.execute(
              'CREATE TABLE scopes(scope TEXT PRIMARY KEY,project TEXT NOT NULL,user TEXT NOT NULL,data TEXT NOT NULL,touched TEXT NOT NULL)',
            );
          },
        ),
      );
      await old.insert('entries', {
        'scope': scope.key,
        'id': entry(1).id,
        'data': jsonEncode(entry(1).toJson()),
        'expiration': '2026-12-29',
        'version': 0,
        'pending': 1,
        'operation': 'same-old-operation',
      });
      await old.insert('preferences', {'scope': scope.key, 'days': '[30,7,0]'});
      await old.close();
      final upgraded = await SqliteExpiryRepository.open(
        factory: databaseFactoryFfi,
        databasePath: file,
      );
      final repository = SqliteExpiryRepository(() async => upgraded, Remote());
      try {
        expect(
          (await repository.entries(scope)).single.details,
          entry(1).details,
        );
        expect(
          (await upgraded.query('entries')).single['operation'],
          'same-old-operation',
        );
        expect(await repository.notificationDays(scope), [30, 7, 0]);
        expect(await repository.products(scope), isEmpty);
        expect(await repository.notificationEnabled(scope), true);
      } finally {
        await repository.close();
        expect(
          dir.absolute.path.startsWith(Directory.systemTemp.absolute.path),
          true,
        );
        await dir.delete(recursive: true);
      }
    },
  );
}
