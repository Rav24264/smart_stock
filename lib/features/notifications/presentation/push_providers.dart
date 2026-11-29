import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';

import '../../../core/cache/cached_query.dart';

import '../../../core/providers.dart';
import '../data/firebase_push_repository.dart';
import '../domain/push_repository.dart';

final pushRepositoryProvider = Provider<PushRepository>((ref) {
  ref.watch(authUserIdProvider);
  final repo = FirebasePushRepository(ref.watch(clientProvider));
  ref.onDispose(repo.dispose);
  return repo;
});
final notificationRouteProvider = NotifierProvider<NotificationRoute, String?>(
  NotificationRoute.new,
);
final pushErrorsProvider = StreamProvider<String>(
  (ref) => ref.watch(configProvider).firebaseEnabled
      ? ref.watch(pushRepositoryProvider).errors
      : const Stream.empty(),
);

class NotificationRoute extends Notifier<String?> {
  @override
  String? build() => null;
  void open(String route) => state = route;
  void clear() => state = null;
}

final pushStatusProvider = FutureProvider<PushStatus>((ref) async {
  final identity = ref.watch(
    memberProvider.select((v) => (v.value?.userId, v.value?.active)),
  );
  if (identity.$1 == null || identity.$2 != true) {
    return const PushStatus(
      enabled: false,
      message: 'سجّل الدخول لتفعيل التنبيهات',
    );
  }
  if (!ref.watch(configProvider).firebaseEnabled) {
    return const PushStatus(
      enabled: false,
      message: 'إشعارات الهاتف غير مفعّلة في هذه النسخة. يمكنك متابعة التنبيهات داخل التطبيق.',
    );
  }
  final repo = ref.watch(pushRepositoryProvider);
  ref.onDispose(() => unawaited(repo.dispose()));
  try {
    return await repo.start((route) {
      if (ref.mounted) ref.read(notificationRouteProvider.notifier).open(route);
    });
  } catch (e) {
    if (ref.mounted) await repo.dispose();
    final description = switch (e) {
      FirebaseException() => '${e.plugin}/${e.code}: ${e.message ?? ''}',
      PlatformException() => '${e.code}: ${e.message ?? ''}',
      _ => '${e.runtimeType}: $e',
    };
    final safe = description
        .replaceAll(RegExp(r'AIza[\w-]+'), '[redacted-key]')
        .replaceAll(
          RegExp(r'Bearer\s+\S+', caseSensitive: false),
          'Bearer [redacted]',
        )
        .replaceAll(RegExp(r'eyJ[\w-]+\.[\w-]+\.[\w-]+'), '[redacted-jwt]');
    debugPrint('SmartStockPush registration failed: $safe');
    rethrow;
  }
}, retry: noReadRetry);
