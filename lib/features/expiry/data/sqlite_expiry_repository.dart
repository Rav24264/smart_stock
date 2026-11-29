import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../domain/expiry_entry.dart';
import '../domain/expiry_repository.dart';

abstract interface class ExpiryRemote {
  Future<ExpiryEntry> push(
    ExpiryScope scope,
    ExpiryEntry entry,
    String operation,
  );
  Future<List<ExpiryEntry>> pull(ExpiryScope scope);
}

abstract interface class CatalogIndexSource {
  Future<List<CatalogProduct>> products(ExpiryScope scope);
  Future<List<int>> notificationDays(ExpiryScope scope);
  Future<bool> notificationEnabled(ExpiryScope scope);
}

class ExpiryConflict implements Exception {
  const ExpiryConflict();
  @override
  String toString() =>
      'يوجد تعديل أحدث على جهاز آخر. راجع التعارض قبل إعادة المزامنة.';
}

class SqliteExpiryRepository implements ExpiryRepository {
  SqliteExpiryRepository(this.openDatabaseFile, this.remote);
  final Future<Database> Function() openDatabaseFile;
  final ExpiryRemote remote;
  Future<Database>? _database;
  final _syncing = <String, Future<void>>{};
  Future<Database> get db {
    if (_database case final existing?) return existing;
    final opening = Future<Database>.sync(openDatabaseFile);
    _database = opening;
    opening.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {
        if (identical(_database, opening)) _database = null;
      },
    );
    return opening;
  }

  static void validateDays(List<int> days) {
    if (days.isEmpty || days.length > 10 || days.any((d) => d < 0 || d > 365)) {
      throw const FormatException('أدخل من 1 إلى 10 مدد بين 0 و365');
    }
  }

  @override
  Future<List<int>> notificationDays(ExpiryScope scope) async {
    final rows = await (await db).query(
      'preferences',
      where: 'scope=?',
      whereArgs: [scope.key],
    );
    return rows.isEmpty
        ? [30, 15, 7, 0]
        : List<int>.from(jsonDecode(rows.single['days'] as String));
  }

  @override
  Future<bool> notificationEnabled(ExpiryScope scope) async {
    final rows = await (await db).query(
      'preferences',
      where: 'scope=?',
      whereArgs: [scope.key],
    );
    return rows.isEmpty || rows.single['push_enabled'] != 0;
  }

  @override
  Future<void> saveDays(ExpiryScope scope, List<int> days) async {
    validateDays(days);
    await (await db).transaction((txn) => _saveDays(txn, scope, days));
  }

  Future<void> _saveDays(
    DatabaseExecutor database,
    ExpiryScope scope,
    List<int> days,
  ) async {
    final values = {
      'days': jsonEncode(days.toSet().toList()..sort((a, b) => b.compareTo(a))),
    };
    final changed = await database.update(
      'preferences',
      values,
      where: 'scope=?',
      whereArgs: [scope.key],
    );
    if (changed == 0) {
      await database.insert('preferences', {'scope': scope.key, ...values});
    }
  }

  static Future<Database> open({
    DatabaseFactory? factory,
    String? databasePath,
  }) async {
    final f = factory ?? databaseFactory;
    return f.openDatabase(
      databasePath ??
          path.join(await f.getDatabasesPath(), 'smart_stock_expiry.db'),
      options: OpenDatabaseOptions(
        version: 2,
        onUpgrade: (d, oldVersion, _) async {
          if (oldVersion < 2) {
            await d.execute(
              'CREATE TABLE catalog_products (scope TEXT NOT NULL, barcode TEXT NOT NULL, data TEXT NOT NULL, PRIMARY KEY(scope,barcode))',
            );
            await d.execute(
              'ALTER TABLE preferences ADD COLUMN push_enabled INTEGER NOT NULL DEFAULT 1',
            );
          }
        },
        onCreate: (d, _) async {
          await d.execute(
            'CREATE TABLE catalog_products (scope TEXT NOT NULL, barcode TEXT NOT NULL, data TEXT NOT NULL, PRIMARY KEY(scope,barcode))',
          );
          await d.execute(
            'CREATE TABLE preferences (scope TEXT PRIMARY KEY, days TEXT NOT NULL, push_enabled INTEGER NOT NULL DEFAULT 1)',
          );
          await d.execute(
            'CREATE TABLE scopes (scope TEXT PRIMARY KEY, project TEXT NOT NULL, user TEXT NOT NULL, data TEXT NOT NULL, touched TEXT NOT NULL)',
          );
          await d.execute(
            'CREATE TABLE entries (scope TEXT NOT NULL, id TEXT NOT NULL, data TEXT NOT NULL, expiration TEXT NOT NULL, version INTEGER NOT NULL, pending INTEGER NOT NULL DEFAULT 0, conflict INTEGER NOT NULL DEFAULT 0, operation TEXT NOT NULL, PRIMARY KEY(scope,id))',
          );
          await d.execute(
            'CREATE INDEX entries_scope_date ON entries(scope,expiration,id)',
          );
        },
      ),
    );
  }

  @override
  Future<void> remember(ExpiryScope scope) async =>
      (await db).insert('scopes', {
        'scope': scope.key,
        'project': scope.project,
        'user': scope.user,
        'data': jsonEncode(scope.toJson()),
        'touched': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
  @override
  Future<ExpiryScope?> lastScope(String project, String user) async {
    final rows = await (await db).query(
      'scopes',
      where: 'project=? AND user=?',
      whereArgs: [project, user],
      orderBy: 'touched DESC',
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : ExpiryScope.fromJson(jsonDecode(rows.first['data'] as String));
  }

  ExpiryEntry _decode(Map<String, Object?> row) => ExpiryEntry.fromJson({
    ...Map<String, dynamic>.from(jsonDecode(row['data'] as String)),
    'version': row['version'],
    'pending': row['pending'],
    'conflict': row['conflict'],
  });
  Map<String, Object?> _row(
    ExpiryScope scope,
    ExpiryEntry entry, {
    required bool pending,
    String? operation,
  }) => {
    'scope': scope.key,
    'id': entry.id,
    'data': jsonEncode(entry.toJson()),
    'expiration': isoDay(entry.expiration),
    'version': entry.version,
    'pending': pending ? 1 : 0,
    'conflict': 0,
    'operation': operation ?? const Uuid().v4(),
  };
  @override
  Future<List<ExpiryEntry>> entries(ExpiryScope scope) async =>
      (await (await db).query(
        'entries',
        where: 'scope=?',
        whereArgs: [scope.key],
        orderBy: 'expiration,id',
      )).map(_decode).where((e) => !e.deleted || e.conflict).toList();
  @override
  Future<void> save(ExpiryScope scope, ExpiryEntry entry) async {
    entry.validate();
    await (await db).transaction((txn) async {
      final old = await txn.query(
        'entries',
        where: 'scope=? AND id=?',
        whereArgs: [scope.key, entry.id],
      );
      final version = old.isEmpty ? 0 : old.first['version'] as int;
      await txn.insert(
        'entries',
        _row(scope, entry.copy(version: version), pending: true),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  @override
  Future<List<CatalogProduct>> products(ExpiryScope scope) async =>
      (await (await db).query(
            'catalog_products',
            where: 'scope=?',
            whereArgs: [scope.key],
          ))
          .map((r) => CatalogProduct.fromJson(jsonDecode(r['data'] as String)))
          .toList();

  @override
  Future<void> remove(ExpiryScope scope, ExpiryEntry entry) =>
      save(scope, entry.copy(deleted: true));
  @override
  Future<void> sync(ExpiryScope scope) =>
      _syncing[scope.key] ??= _sync(scope).whenComplete(() {
        _syncing.remove(scope.key);
      });
  @override
  Future<int> pendingCount(ExpiryScope scope) async =>
      Sqflite.firstIntValue(
        await (await db).rawQuery(
          'SELECT COUNT(*) FROM entries WHERE scope=? AND pending=1 AND conflict=0',
          [scope.key],
        ),
      ) ??
      0;
  Future<void> _sync(ExpiryScope scope) async {
    final database = await db;
    final pending = await database.query(
      'entries',
      where: 'scope=? AND pending=1 AND conflict=0',
      whereArgs: [scope.key],
      orderBy: 'id',
      limit: 100,
    );
    Future<void> upload(Map<String, Object?> row) async {
      final entry = _decode(row);
      try {
        final saved = await remote.push(
          scope,
          entry,
          row['operation'] as String,
        );
        await database.transaction((txn) async {
          final current = await txn.query(
            'entries',
            where: 'scope=? AND id=?',
            whereArgs: [scope.key, entry.id],
          );
          if (current.isEmpty) return;
          if (current.first['operation'] == row['operation']) {
            await txn.insert(
              'entries',
              _row(scope, saved, pending: false),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          } else {
            await txn.update(
              'entries',
              {'version': saved.version},
              where: 'scope=? AND id=?',
              whereArgs: [scope.key, entry.id],
            );
          }
        });
      } on ExpiryConflict {
        await database.update(
          'entries',
          {'conflict': 1},
          where: 'scope=? AND id=?',
          whereArgs: [scope.key, entry.id],
        );
      }
    }

    for (var start = 0; start < pending.length; start += 4) {
      await Future.wait(pending.skip(start).take(4).map(upload));
    }
    if (await pendingCount(scope) > 0) return;
    final server = await remote.pull(scope);
    final index = remote is CatalogIndexSource
        ? await (remote as CatalogIndexSource).products(scope)
        : <CatalogProduct>[];
    final stages = remote is CatalogIndexSource
        ? await (remote as CatalogIndexSource).notificationDays(scope)
        : null;
    final enabled = remote is CatalogIndexSource
        ? await (remote as CatalogIndexSource).notificationEnabled(scope)
        : true;
    await database.transaction((txn) async {
      if (remote is CatalogIndexSource) {
        await txn.delete(
          'catalog_products',
          where: 'scope=?',
          whereArgs: [scope.key],
        );
        for (final product in index) {
          await txn.insert('catalog_products', {
            'scope': scope.key,
            'barcode': product.barcode,
            'data': jsonEncode(product.toJson()),
          });
        }
        if (stages != null) {
          await txn.insert('preferences', {
            'scope': scope.key,
            'days': jsonEncode(stages),
            'push_enabled': enabled ? 1 : 0,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      for (final entry in server) {
        final local = await txn.query(
          'entries',
          where: 'scope=? AND id=?',
          whereArgs: [scope.key, entry.id],
        );
        if (local.isNotEmpty && local.first['pending'] == 1) continue;
        await txn.insert(
          'entries',
          _row(scope, entry, pending: false),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  @override
  Future<void> resolve(
    ExpiryScope scope,
    String id, {
    required bool keepLocal,
  }) async {
    final current = (await remote.pull(scope))
        .where((e) => e.id == id)
        .firstOrNull;
    if (current == null) {
      throw StateError('تعذر قراءة نسخة الخادم. أعد المزامنة أولًا.');
    }
    final database = await db;
    await database.transaction((txn) async {
      final rows = await txn.query(
        'entries',
        where: 'scope=? AND id=?',
        whereArgs: [scope.key, id],
      );
      if (rows.isEmpty) return;
      final entry = keepLocal
          ? _decode(rows.first).copy(version: current.version, conflict: false)
          : current;
      await txn.insert(
        'entries',
        _row(scope, entry, pending: keepLocal),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  @override
  Future<Uint8List> backup(ExpiryScope scope) async {
    final payload = jsonEncode({
      'format': 'smart-stock-expiry',
      'schema': 1,
      'project': scope.project,
      'store': scope.store,
      'store_name': scope.name,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'days': await notificationDays(scope),
      'products': (await products(scope)).map((p) => p.toJson()).toList(),
      'entries': (await entries(scope))
          .where((e) => !e.deleted)
          .map((e) => e.toJson())
          .toList(),
    });
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'payload': payload,
          'sha256': sha256.convert(utf8.encode(payload)).toString(),
        }),
      ),
    );
  }

  @override
  RestorePreview preview(Uint8List bytes) {
    if (bytes.length > 20 * 1024 * 1024) {
      throw const FormatException('النسخة أكبر من الحد المسموح 20 ميغابايت');
    }
    try {
      final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final payload = envelope['payload'] as String;
      if (sha256.convert(utf8.encode(payload)).toString() !=
          envelope['sha256']) {
        throw const FormatException('بصمة النسخة غير مطابقة');
      }
      final data = jsonDecode(payload) as Map<String, dynamic>;
      if (data['format'] != 'smart-stock-expiry' || data['schema'] != 1) {
        throw const FormatException('صيغة النسخة غير مدعومة');
      }
      final items = (data['entries'] as List)
          .map((e) => ExpiryEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      if (items.length > 50000 ||
          items.map((e) => e.id).toSet().length != items.length) {
        throw const FormatException(
          'عدد السجلات غير صالح أو توجد معرفات مكررة',
        );
      }
      for (final item in items) {
        item.validate();
        if (item.deleted) throw const FormatException('نسخة غير صالحة');
      }
      return RestorePreview(
        items,
        data['store'] as String,
        data['created_at'] as String,
        data['project'] as String,
        List<int>.from(data['days'] ?? [30, 15, 7, 0]),
        (data['products'] as List? ?? [])
            .map((r) => CatalogProduct.fromJson(Map<String, dynamic>.from(r)))
            .toList(),
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('ملف النسخة تالف أو ليس نسخة Smart Stock');
    }
  }

  @override
  Future<void> restore(
    ExpiryScope scope,
    RestorePreview preview,
    RestoreMode mode,
  ) async {
    if (preview.sourceStore != scope.store ||
        preview.sourceProject != scope.project) {
      throw const FormatException('النسخة تخص متجرًا أو مشروعًا آخر');
    }
    validateDays(preview.days);
    final database = await db;
    await database.transaction((txn) async {
      final rows = await txn.query(
        'entries',
        where: 'scope=?',
        whereArgs: [scope.key],
      );
      final existing = {for (final r in rows) r['id'] as String: _decode(r)};
      final incomingIds = preview.entries.map((e) => e.id).toSet();
      if (mode == RestoreMode.replace) {
        await txn.delete(
          'catalog_products',
          where: 'scope=?',
          whereArgs: [scope.key],
        );
      }
      for (final product in preview.products) {
        await txn.insert(
          'catalog_products',
          {
            'scope': scope.key,
            'barcode': product.barcode,
            'data': jsonEncode(product.toJson()),
          },
          conflictAlgorithm: mode == RestoreMode.merge
              ? ConflictAlgorithm.ignore
              : ConflictAlgorithm.replace,
        );
      }
      if (mode == RestoreMode.replace) {
        await _saveDays(txn, scope, preview.days);
      }
      if (mode == RestoreMode.replace) {
        for (final entry in existing.values.where(
          (e) => !incomingIds.contains(e.id),
        )) {
          await txn.insert(
            'entries',
            _row(scope, entry.copy(deleted: true), pending: true),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
      for (final entry in preview.entries) {
        // Merge retains any existing ID; never silently overwrites newer work.
        if (mode == RestoreMode.merge && existing.containsKey(entry.id)) {
          continue;
        }
        await txn.insert(
          'entries',
          _row(
            scope,
            entry.copy(version: existing[entry.id]?.version ?? entry.version),
            pending: true,
          ),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<void> close() async {
    if (_database != null) {
      try {
        await (await _database!).close();
      } catch (_) {
        /* An unsuccessful open owns no database handle. */
      }
    }
  }
}
