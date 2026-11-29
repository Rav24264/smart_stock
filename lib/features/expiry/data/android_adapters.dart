import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../domain/expiry_entry.dart';
import '../domain/expiry_repository.dart';

class AndroidDocuments implements DocumentAdapter, LocalBackupDeletion {
  static const channel = MethodChannel('smart_stock/documents');
  @override
  Future<void> deleteLocal(String value) async =>
      deleteBackupFile(await _directory(), value);
  static Future<void> deleteBackupFile(
    Directory directory,
    String value,
  ) async {
    final root = await directory.resolveSymbolicLinks();
    final file = File(value);
    final target = await file.resolveSymbolicLinks();
    if (!path.isWithin(root, target) ||
        path.extension(target).toLowerCase() != '.json') {
      throw const FormatException(
        'هذا الملف ليس نسخة احتياطية داخل مجلد التطبيق',
      );
    }
    await File(target).delete();
  }

  @override
  Future<String?> save(
    Uint8List bytes,
    String name,
    String mime, {
    bool drive = false,
  }) => channel.invokeMethod<String>('save', {
    'bytes': bytes,
    'name': name,
    'mime': mime,
    'drive': drive,
  });
  @override
  Future<Uint8List?> open({bool drive = false}) =>
      channel.invokeMethod<Uint8List>('open', {'drive': drive});
  Future<Directory> _directory() async => Directory(
    path.join(
      (await getApplicationDocumentsDirectory()).path,
      'Expire',
      'Backup',
    ),
  ).create(recursive: true);
  @override
  Future<String> saveLocal(Uint8List bytes, String name) async {
    final location = await channel.invokeMethod<String>('backup', {
      'bytes': bytes,
      'name': name,
      'mime': 'application/json',
    });
    if (location == null) throw StateError('أُلغي حفظ النسخة');
    final file = File(
      path.join((await _directory()).path, path.basename(name)),
    );
    await file.writeAsBytes(bytes, flush: true);
    return location;
  }

  @override
  Future<List<String>> localBackups() async =>
      (await (await _directory())
              .list()
              .where((e) => e is File && e.path.endsWith('.json'))
              .toList())
          .map((e) => e.path)
          .toList()
        ..sort((a, b) => b.compareTo(a));
  @override
  Future<Uint8List> readLocal(String value) async {
    final dir = await _directory();
    if (path.dirname(value) != dir.path) {
      throw const FormatException('مسار غير صالح');
    }
    final file = File(value);
    if (await file.length() > 20 * 1024 * 1024) {
      throw const FormatException('النسخة أكبر من 20 ميغابايت');
    }
    return file.readAsBytes();
  }
}

class AndroidExpiryNotifications implements ExpiryNotificationAdapter {
  AndroidExpiryNotifications({this.offlineOnly = true});
  final bool offlineOnly;
  static const channel = MethodChannel('smart_stock/documents');
  @override
  Future<bool> permitted() async =>
      await channel.invokeMethod<bool>('notificationPermission') ?? false;
  @override
  Future<bool> enabled(ExpiryScope scope) async =>
      await channel.invokeMethod<bool>('notificationState', {
        'scope': scope.key,
      }) ??
      false;
  @override
  Future<void> update(
    ExpiryScope scope,
    List<ExpiryEntry> entries,
    List<int> days,
    bool enabled,
  ) => channel.invokeMethod<void>('notifications', {
    'data': jsonEncode({
      'scope': scope.key,
      'offline_only': offlineOnly,
      'store': scope.name,
      'days': days,
      'entries': entries
          .where((e) => !e.deleted)
          .map(
            (e) => {
              'id': e.id,
              'name': e.name,
              'expiration': isoDay(e.expiration),
            },
          )
          .toList(),
    }),
    'enabled': enabled,
  });
  @override
  Future<void> clear() => channel.invokeMethod<void>('clearNotifications');
}
