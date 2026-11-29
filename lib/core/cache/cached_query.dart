import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../errors/app_error.dart';
import 'snapshot_cache.dart';

const readDeadline = Duration(seconds: 12);
Duration? noReadRetry(int count, Object error) => null;

class CachedQuery<T> extends AsyncNotifier<T> {
  CachedQuery({
    required this.resource,
    required this.cache,
    required this.key,
    required this.fetch,
    required this.codec,
    this.persist = false,
    this.deadline = readDeadline,
  });
  final String resource;
  final SnapshotCache Function(Ref) cache;
  final String Function(Ref, String) key;
  final Future<T> Function(Ref) fetch;
  final SnapshotCodec<T> codec;
  final bool persist;
  final Duration deadline;
  Future<void> _revalidated = Future.value();
  Future<void> get revalidated => _revalidated;

  @override
  Future<T> build() async {
    final store = cache(ref);
    final cacheKey = key(ref, resource);
    final done = Completer<void>();
    _revalidated = done.future;
    final generation = store.generation;
    var active = true;
    ref.onDispose(() => active = false);
    bool current() => active && ref.mounted && generation == store.generation;
    // Resolve dependencies synchronously while the provider is building.
    final request = AsyncValue.guard(
      () => store.fetch(cacheKey, () => fetch(ref).timeout(deadline)),
    );
    final snapshot = await store.read(cacheKey, codec, persist: persist);
    if (!current()) {
      done.complete();
      throw StateError('تغيّرت جلسة الحساب');
    }
    store.status(
      cacheKey,
      ReadStatus(
        savedAt: snapshot?.savedAt,
        cached: snapshot != null,
        refreshing: true,
      ),
    );
    Future<T> fresh() async {
      final response = await request;
      if (response.hasError) {
        Error.throwWithStackTrace(response.error!, response.stackTrace!);
      }
      final value = response.requireValue;
      if (current()) {
        store.store(cacheKey, value, codec, persist: persist, current: current);
      }
      return value;
    }

    if (snapshot == null) {
      try {
        return await fresh();
      } catch (e) {
        if (current()) {
          store.status(cacheKey, ReadStatus(error: errorMessage(e)));
        }
        rethrow;
      } finally {
        done.complete();
      }
    }
    // The cached result completes first; revalidation never replaces it by a spinner.
    unawaited(
      Future<void>(() async {
        try {
          final value = await fresh();
          if (current()) state = AsyncData(value);
        } catch (e, stack) {
          if (!current()) return;
          if (_denied(e)) {
            await store.evict(cacheKey);
            if (current()) state = AsyncError(e, stack);
          } else {
            store.status(
              cacheKey,
              ReadStatus(
                savedAt: snapshot.savedAt,
                cached: true,
                error: errorMessage(e),
              ),
            );
          }
        } finally {
          done.complete();
        }
      }),
    );
    return snapshot.value;
  }

  bool _denied(Object e) =>
      e is AuthException ||
      (e is PostgrestException &&
          ['42501', 'PGRST301', 'PGRST302', 'PGRST303'].contains(e.code));
}
