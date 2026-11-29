import 'dart:typed_data';

import 'expiry_entry.dart';

enum RestoreMode { merge, replace }

class RestorePreview {
  const RestorePreview(
    this.entries,
    this.sourceStore,
    this.createdAt,
    this.sourceProject, [
    this.days = const [30, 15, 7, 0],
    this.products = const [],
  ]);
  final List<ExpiryEntry> entries;
  final String sourceStore, createdAt, sourceProject;
  final List<int> days;
  final List<CatalogProduct> products;
}

abstract interface class ExpiryRepository {
  Future<void> remember(ExpiryScope scope);
  Future<ExpiryScope?> lastScope(String project, String user);
  Future<List<int>> notificationDays(ExpiryScope scope);
  Future<bool> notificationEnabled(ExpiryScope scope);
  Future<void> saveDays(ExpiryScope scope, List<int> days);
  Future<List<ExpiryEntry>> entries(ExpiryScope scope);
  Future<List<CatalogProduct>> products(ExpiryScope scope);
  Future<void> save(ExpiryScope scope, ExpiryEntry entry);
  Future<void> remove(ExpiryScope scope, ExpiryEntry entry);
  Future<void> sync(ExpiryScope scope);
  Future<int> pendingCount(ExpiryScope scope);
  Future<void> resolve(ExpiryScope scope, String id, {required bool keepLocal});
  Future<Uint8List> backup(ExpiryScope scope);
  RestorePreview preview(Uint8List bytes);
  Future<void> restore(
    ExpiryScope scope,
    RestorePreview preview,
    RestoreMode mode,
  );
}

class SaveExpiryEntry {
  const SaveExpiryEntry(this.repository);
  final ExpiryRepository repository;
  Future<void> call(ExpiryScope scope, ExpiryEntry entry) {
    entry.validate();
    return repository.save(scope, entry);
  }
}

class RestoreExpiryNotebook {
  const RestoreExpiryNotebook(this.repository);
  final ExpiryRepository repository;
  Future<void> call(
    ExpiryScope scope,
    RestorePreview preview,
    RestoreMode mode,
  ) {
    if (scope.store != preview.sourceStore ||
        scope.project != preview.sourceProject) {
      throw const FormatException('النسخة تخص متجرًا أو مشروعًا آخر');
    }
    for (final entry in preview.entries) {
      entry.validate();
    }
    return repository.restore(scope, preview, mode);
  }
}

abstract interface class DocumentAdapter {
  Future<String?> save(
    Uint8List bytes,
    String name,
    String mime, {
    bool drive = false,
  });
  Future<Uint8List?> open({bool drive = false});
  Future<String> saveLocal(Uint8List bytes, String name);
  Future<List<String>> localBackups();
  Future<Uint8List> readLocal(String path);
}

abstract interface class ExpiryNotificationAdapter {
  Future<bool> permitted();
  Future<bool> enabled(ExpiryScope scope);
  Future<void> update(
    ExpiryScope scope,
    List<ExpiryEntry> entries,
    List<int> days,
    bool enabled,
  );
  Future<void> clear();
}

abstract interface class LocalBackupDeletion {
  Future<void> deleteLocal(String file);
}
