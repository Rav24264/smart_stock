import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class SnapshotCodec<T> {
  const SnapshotCodec(this.encode, this.decode);
  final Object? Function(T) encode;
  final T Function(Object?) decode;
}

class Snapshot<T> {
  const Snapshot(this.value, this.savedAt);
  final T value;
  final DateTime savedAt;
}

class ReadStatus {
  const ReadStatus({
    this.savedAt,
    this.refreshing = false,
    this.cached = false,
    this.error,
  });
  final DateTime? savedAt;
  final bool refreshing, cached;
  final String? error;
}

/// Read-only snapshots. Auth, roles, passwords and pending sales never enter here.
class SnapshotCache {
  SnapshotCache({
    this.maxAge = const Duration(hours: 24),
    DateTime Function()? clock,
  }) : now = clock ?? DateTime.now;
  static const prefix = 'stock.read.v2.';
  final Duration maxAge;
  final DateTime Function() now;
  final _memory = <String, Snapshot<Object?>>{};
  final _inflight = <String, Future<Object?>>{};
  final _status = <String, ReadStatus>{};
  final _events = StreamController<Map<String, ReadStatus>>.broadcast();
  Future<void> _writes = Future.value();
  bool _closed = false;
  int generation = 0;

  Future<T> fetch<T>(String key, Future<T> Function() load) {
    final existing = _inflight[key];
    if (existing != null) return existing.then((value) => value as T);
    final operation = Future<T>.sync(load);
    _inflight[key] = operation;
    void release() {
      if (identical(_inflight[key], operation)) _inflight.remove(key);
    }

    operation.then(
      (_) => release(),
      onError: (Object _, StackTrace _) => release(),
    );
    return operation;
  }

  Stream<Map<String, ReadStatus>> watch() => Stream.multi((sink) {
    final subscription = _events.stream.listen(
      sink.add,
      onError: sink.addError,
      onDone: sink.close,
    );
    sink.add(Map.unmodifiable(_status));
    sink.onCancel = subscription.cancel;
  });

  void status(String key, ReadStatus value) {
    if (_closed) return;
    _status[key] = value;
    _events.add(Map.unmodifiable(_status));
  }

  Future<Snapshot<T>?> read<T>(
    String key,
    SnapshotCodec<T> codec, {
    required bool persist,
  }) async {
    final memory = _memory[key];
    if (memory != null && _valid(memory.savedAt)) {
      return Snapshot(memory.value as T, memory.savedAt);
    }
    if (!persist) return null;
    try {
      final prefs = await SharedPreferences.getInstance().timeout(
        const Duration(seconds: 2),
      );
      final raw = prefs.getString('$prefix$key');
      if (raw == null) return null;
      final row = jsonDecode(raw) as Map<String, dynamic>;
      final saved = DateTime.parse(row['saved_at'] as String);
      if (!_valid(saved)) return null;
      final value = codec.decode(row['value']);
      _remember(key, Snapshot(value, saved));
      return Snapshot(value, saved);
    } catch (_) {
      // A corrupt/old snapshot is a cache miss; the real request still runs.
      return null;
    }
  }

  bool _valid(DateTime saved) =>
      !saved.isAfter(now().add(const Duration(minutes: 1))) &&
      now().difference(saved) <= maxAge;

  void _remember(String key, Snapshot<Object?> value) {
    _memory.remove(key);
    _memory[key] = value;
    while (_memory.length > 24) {
      _memory.remove(_memory.keys.first);
    }
  }

  void store<T>(
    String key,
    T value,
    SnapshotCodec<T> codec, {
    required bool persist,
    required bool Function() current,
  }) {
    if (_closed || !current()) return;
    final saved = now();
    _remember(key, Snapshot(value, saved));
    status(key, ReadStatus(savedAt: saved));
    if (!persist) return;
    _writes = _writes
        .then((_) async {
          if (_closed || !current()) return;
          final raw = jsonEncode({
            'saved_at': saved.toIso8601String(),
            'value': codec.encode(value),
          });
          // Preferences is a small snapshot cache, not an unlimited local database.
          if (utf8.encode(raw).length > 524288) return;
          final prefs = await SharedPreferences.getInstance();
          if (!current()) return;
          await prefs.setString('$prefix$key', raw);
          final keys = prefs
              .getKeys()
              .where((k) => k.startsWith(prefix))
              .toList();
          if (keys.length > 16) {
            keys.sort(
              (a, b) => (prefs.getString(a) ?? '').compareTo(
                prefs.getString(b) ?? '',
              ),
            );
            for (final expired in keys.take(keys.length - 16)) {
              await prefs.remove(expired);
            }
          }
        })
        .catchError((Object _) {
          /* Memory caching remains available if disk is full. */
        });
  }

  Future<void> evict(String key) async {
    _memory.remove(key);
    _status.remove(key);
    if (!_closed) _events.add(Map.unmodifiable(_status));
    _writes = _writes
        .then((_) async {
          await (await SharedPreferences.getInstance()).remove('$prefix$key');
        })
        .catchError((Object _) {});
    await _writes;
  }

  Future<void> clear() async {
    generation++;
    _inflight.clear();
    _memory.clear();
    _status.clear();
    if (!_closed) _events.add(const {});
    _writes = _writes
        .then((_) async {
          final prefs = await SharedPreferences.getInstance();
          for (final key in prefs.getKeys().where(
            (k) => k.startsWith(prefix),
          )) {
            await prefs.remove(key);
          }
        })
        .catchError((Object _) {});
    await _writes;
  }

  Future<void> flush() => _writes;
  void dispose() {
    _closed = true;
    _events.close();
  }
}
