import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:smart_stock/features/expiry/data/sqlite_expiry_repository.dart';
import 'package:smart_stock/features/expiry/domain/expiry_repository.dart';

import 'expiry_workspace_test.dart' show Remote, scope, entry;

void main() {
  sqfliteFfiInit();
  late Directory directory;
  late SqliteExpiryRepository repository;
  Future<Database> open() => SqliteExpiryRepository.open(
    factory: databaseFactoryFfi,
    databasePath: '${directory.path}/expiry.sqlite',
  );
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('stock-pref-safety-');
    repository = SqliteExpiryRepository(open, Remote());
  });
  tearDown(() async {
    await repository.close();
    expect(
      directory.absolute.path.startsWith(Directory.systemTemp.absolute.path),
      isTrue,
    );
    await directory.delete(recursive: true);
  });

  Future<void> disable() async {
    await (await repository.db).insert('preferences', {
      'scope': scope.key,
      'days': '[30,7,0]',
      'push_enabled': 0,
    });
  }

  test(
    'changing local alert days preserves an explicitly disabled preference',
    () async {
      await disable();
      await repository.saveDays(scope, [5, 2, 0]);
      expect(await repository.notificationDays(scope), [5, 2, 0]);
      expect(await repository.notificationEnabled(scope), isFalse);
    },
  );

  test(
    'replacing a backup does not re-enable notifications on this phone',
    () async {
      await repository.save(scope, entry(1));
      final preview = repository.preview(await repository.backup(scope));
      await disable();
      await repository.restore(scope, preview, RestoreMode.replace);
      expect(await repository.notificationEnabled(scope), isFalse);
      expect((await repository.entries(scope)).single.id, entry(1).id);
    },
  );

  test('a transient database open failure can be retried without restarting the app', () async {
    var attempts = 0;
    repository = SqliteExpiryRepository(() {
      if (++attempts == 1) throw StateError('temporary open failure');
      return open();
    }, Remote());
    await expectLater(repository.entries(scope), throwsStateError);
    await repository.save(scope, entry(1));
    expect((await repository.entries(scope)).single.id, entry(1).id);
    expect(attempts, 2);
  });
}
