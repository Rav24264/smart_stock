import 'package:flutter/services.dart';
import 'package:smart_stock/core/errors/app_error.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:smart_stock/features/expiry/domain/expiry_entry.dart';
import 'package:smart_stock/features/expiry/domain/expiry_repository.dart';
import 'package:smart_stock/features/expiry/data/sqlite_expiry_repository.dart';

const scope = ExpiryScope(
  project: 'https://project.example.test',
  user: 'user-a',
  store: 'store-a',
  name: 'متجر الاختبار',
);
const other = ExpiryScope(
  project: 'https://project.example.test',
  user: 'user-b',
  store: 'store-b',
  name: 'متجر آخر',
);
ExpiryEntry entry(
  int index, {
  String name = 'حليب',
  int version = 0,
  DateTime? production,
}) => ExpiryEntry(
  id: '00000000-0000-4000-8000-${index.toString().padLeft(12, '0')}',
  barcode: '628$index',
  name: name,
  expiration: DateTime(2026, 12, 29),
  production: production,
  version: version,
  details: const {'ingredients': 'حليب طبيعي', 'allergens': 'الحليب'},
  notes: 'دفعة محفوظة محليًا',
);

class Remote implements ExpiryRemote {
  final records = <String, Map<String, ExpiryEntry>>{};
  final operations = <String, ExpiryEntry>{};
  bool unavailable = false;
  Completer<void>? hold;
  final pushed = Completer<void>();
  @override
  Future<ExpiryEntry> push(ExpiryScope scope, ExpiryEntry e, String op) async {
    if (unavailable) throw StateError('offline');
    if (!pushed.isCompleted) pushed.complete();
    await hold?.future;
    final prior = operations[op];
    if (prior != null) return prior;
    final items = records.putIfAbsent(scope.store, () => {});
    if ((items[e.id]?.version ?? 0) != e.version) throw const ExpiryConflict();
    final saved = e.copy(
      version: e.version + 1,
      pending: false,
      conflict: false,
    );
    items[e.id] = saved;
    operations[op] = saved;
    return saved;
  }

  @override
  Future<List<ExpiryEntry>> pull(ExpiryScope scope) async {
    if (unavailable) throw StateError('offline');
    return records[scope.store]?.values.toList() ?? [];
  }
}

void main() {
  sqfliteFfiInit();
  late Directory directory;
  late Remote remote;
  late SqliteExpiryRepository repository;
  SqliteExpiryRepository create() => SqliteExpiryRepository(
    () => SqliteExpiryRepository.open(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}/expiry.sqlite',
    ),
    remote,
  );
  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'smart-stock-expiry-test-',
    );
    remote = Remote();
    repository = create();
  });
  tearDown(() async {
    await repository.close();
    expect(
      directory.absolute.path.startsWith(Directory.systemTemp.absolute.path),
      true,
    );
    await directory.delete(recursive: true);
  });
  test(
    'SQLite survives restart and isolates users stores and projects',
    () async {
      await repository.save(scope, entry(1));
      await repository.remember(scope);
      await repository.close();
      repository = create();
      expect((await repository.entries(scope)).single.name, 'حليب');
      expect(await repository.entries(other), isEmpty);
      expect(await repository.lastScope(scope.project, scope.user), scope);
      expect(await repository.lastScope(scope.project, other.user), isNull);
      expect(await repository.lastScope('another-project', scope.user), isNull);
    },
  );
  test(
    'offline writes remain pending and successful sync clears them',
    () async {
      await repository.save(scope, entry(1));
      remote.unavailable = true;
      await expectLater(repository.sync(scope), throwsStateError);
      expect((await repository.entries(scope)).single.pending, true);
      remote.unavailable = false;
      await repository.sync(scope);
      expect((await repository.entries(scope)).single.pending, false);
      expect(remote.records[scope.store]!.length, 1);
      await repository.sync(scope);
      expect(remote.operations.length, 1);
    },
  );
  test('edit while upload is in flight is not discarded', () async {
    await repository.save(scope, entry(1));
    remote.hold = Completer<void>();
    final sync = repository.sync(scope);
    await remote.pushed.future;
    await repository.save(scope, entry(1, name: 'اسم أحدث'));
    remote.hold!.complete();
    await sync;
    final current = (await repository.entries(scope)).single;
    expect(current.name, 'اسم أحدث');
    expect(current.pending, true);
    expect(current.version, 1);
    await repository.sync(scope);
    expect(remote.records[scope.store]!.values.single.name, 'اسم أحدث');
  });
  test('conflicts preserve data and require an explicit choice', () async {
    await repository.save(scope, entry(1));
    await repository.sync(scope);
    remote.records[scope.store]![entry(1).id] = entry(
      1,
      name: 'تعديل الجهاز الآخر',
      version: 2,
    );
    await repository.save(scope, entry(1, name: 'تعديلي'));
    await repository.sync(scope);
    expect((await repository.entries(scope)).single.conflict, true);
    await repository.resolve(scope, entry(1).id, keepLocal: true);
    await repository.sync(scope);
    expect(remote.records[scope.store]!.values.single.name, 'تعديلي');
    expect((await repository.entries(scope)).single.conflict, false);
  });
  test(
    'conflicting archive remains visible and can accept server version',
    () async {
      await repository.save(scope, entry(1));
      await repository.sync(scope);
      remote.records[scope.store]![entry(1).id] = entry(
        1,
        name: 'نسخة الخادم',
        version: 2,
      );
      await repository.remove(scope, entry(1));
      await repository.sync(scope);
      expect((await repository.entries(scope)).single.conflict, true);
      await repository.resolve(scope, entry(1).id, keepLocal: false);
      expect((await repository.entries(scope)).single.name, 'نسخة الخادم');
    },
  );
  test('backup preserves details and merge retains existing IDs', () async {
    await repository.save(scope, entry(1));
    final preview = repository.preview(await repository.backup(scope));
    expect(preview.entries.single.details['allergens'], 'الحليب');
    await repository.save(scope, entry(1, name: 'اسم أحدث'));
    await repository.restore(scope, preview, RestoreMode.merge);
    expect((await repository.entries(scope)).single.name, 'اسم أحدث');
  });
  test('replace excludes old records and synchronizes tombstones', () async {
    await repository.save(scope, entry(1));
    await repository.sync(scope);
    final preview = repository.preview(await repository.backup(scope));
    await repository.save(scope, entry(2));
    await repository.sync(scope);
    await repository.restore(scope, preview, RestoreMode.replace);
    expect((await repository.entries(scope)).map((e) => e.id), [entry(1).id]);
    await repository.sync(scope);
    expect(remote.records[scope.store]![entry(2).id]!.deleted, true);
  });
  test(
    'tampering and cross-store restore reject without changing data',
    () async {
      await repository.save(scope, entry(1));
      final bytes = await repository.backup(scope);
      final raw = jsonDecode(utf8.decode(bytes));
      raw['payload'] = '{}';
      expect(
        () => repository.preview(
          Uint8List.fromList(utf8.encode(jsonEncode(raw))),
        ),
        throwsFormatException,
      );
      await expectLater(
        repository.restore(
          other,
          repository.preview(bytes),
          RestoreMode.replace,
        ),
        throwsFormatException,
      );
      expect((await repository.entries(scope)).length, 1);
    },
  );
  test(
    'production precedes expiry and calendar filters include boundary days',
    () {
      expect(
        () => entry(1, production: DateTime(2027)).validate(),
        throwsFormatException,
      );
      expect(
        entry(1).matches(ExpiryFilter.week, DateTime(2026, 12, 22), 'حليب'),
        true,
      );
      expect(
        entry(1).matches(ExpiryFilter.week, DateTime(2026, 12, 21), ''),
        false,
      );
      expect(
        entry(1).matches(ExpiryFilter.expired, DateTime(2026, 12, 30), ''),
        true,
      );
      expect(
        entry(1).matches(ExpiryFilter.expired, DateTime(2026, 12, 29), ''),
        false,
      );
    },
  );
  test(
    'large queues are bounded per pass and continue without losing rows',
    () async {
      for (var i = 1; i <= 105; i++) {
        await repository.save(scope, entry(i));
      }
      await repository.sync(scope);
      expect(await repository.pendingCount(scope), 5);
      await repository.sync(scope);
      expect(await repository.pendingCount(scope), 0);
      expect((await repository.entries(scope)).length, 105);
    },
  );
  test('notification stages survive backup and replacement restore', () async {
    await repository.saveDays(scope, [35, 15, 7, 0]);
    await repository.save(scope, entry(1));
    final preview = repository.preview(await repository.backup(scope));
    await repository.saveDays(scope, [7, 0]);
    await repository.restore(scope, preview, RestoreMode.replace);
    expect(await repository.notificationDays(scope), [35, 15, 7, 0]);
    await expectLater(repository.saveDays(scope, [-1]), throwsFormatException);
  });
  test(
    'restoring on a fresh phone retains the optimistic server version',
    () async {
      await repository.save(scope, entry(1));
      await repository.sync(scope);
      final preview = repository.preview(await repository.backup(scope));
      final phone = SqliteExpiryRepository(
        () => SqliteExpiryRepository.open(
          factory: databaseFactoryFfi,
          databasePath: '${directory.path}/second.sqlite',
        ),
        remote,
      );
      try {
        await phone.restore(scope, preview, RestoreMode.merge);
        await phone.sync(scope);
        expect((await phone.entries(scope)).single.conflict, false);
        expect((await phone.entries(scope)).single.pending, false);
      } finally {
        await phone.close();
      }
    },
  );
  test(
    'Android Drive and permission failures have actionable Arabic messages',
    () {
      expect(
        errorMessage(PlatformException(code: 'SELECT_DRIVE')),
        contains('Google Drive'),
      );
      expect(
        errorMessage(PlatformException(code: 'PERMISSION_REQUIRED')),
        contains('التنبيهات المحلية'),
      );
    },
  );
}
