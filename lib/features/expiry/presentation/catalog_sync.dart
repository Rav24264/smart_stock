import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_error.dart';
import '../../../core/providers.dart';
import '../domain/expiry_entry.dart';
import 'expiry_providers.dart';

class CatalogSyncState {
  const CatalogSyncState({
    this.busy = false,
    this.message = '',
    this.failed = false,
  });
  final bool busy, failed;
  final String message;
}

final catalogSyncProvider = NotifierProvider.autoDispose
    .family<CatalogSyncController, CatalogSyncState, ExpiryScope>(
      CatalogSyncController.new,
    );

class CatalogSyncController extends Notifier<CatalogSyncState> {
  CatalogSyncController(this.scope);
  final ExpiryScope scope;
  Timer? periodic, next;
  bool _queued = false;
  @override
  CatalogSyncState build() {
    periodic = Timer.periodic(const Duration(seconds: 60), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(sync());
      }
    });
    ref.onDispose(() {
      periodic?.cancel();
      next?.cancel();
    });
    Future.microtask(() async {
      if (ref.mounted) {
        try {
          await ref.read(expiryRepositoryProvider).remember(scope);
          await sync();
        } catch (e) {
          if (ref.mounted) {
            state = CatalogSyncState(message: errorMessage(e), failed: true);
          }
        }
      }
    });
    return const CatalogSyncState();
  }

  Future<void> sync() async {
    if (!ref.mounted) return;
    if (state.busy) {
      _queued = true;
      return;
    }
    state = const CatalogSyncState(busy: true, message: 'جارٍ تحديث المنتجات…');
    try {
      final repo = ref.read(expiryRepositoryProvider);
      await repo.sync(scope).timeout(const Duration(seconds: 40));
      final pending = await repo.pendingCount(scope);
      final entries = await repo.entries(scope);
      final conflicts = entries.where((e) => e.conflict).length;
      if (!ref.mounted) return;
      state = CatalogSyncState(
        message: pending > 0
            ? 'تم الحفظ • متبقي $pending تعديل للمزامنة'
            : conflicts > 0
            ? 'يوجد $conflicts تعديل يحتاج مراجعة'
            : 'المنتجات محدّثة',
        failed: conflicts > 0,
      );
      if (pending > 0) {
        next?.cancel();
        next = Timer(const Duration(seconds: 1), () {
          if (ref.mounted) unawaited(sync());
        });
      }
    } catch (e) {
      if (ref.mounted) {
        state = CatalogSyncState(
          message: 'تعذّرت المزامنة • ${errorMessage(e)}',
          failed: true,
        );
      }
    } finally {
      if (ref.mounted) {
        ref.invalidate(expiryEntriesProvider(scope));
        ref.invalidate(catalogGroupsProvider(scope));
        ref.invalidate(catalogDaysProvider(scope));
        await _localNotifications();
        if (_queued && ref.mounted) {
          _queued = false;
          unawaited(sync());
        }
      }
    }
  }

  void localChanged() {
    ref.invalidate(expiryEntriesProvider(scope));
    ref.invalidate(catalogGroupsProvider(scope));
    unawaited(_localNotifications());
    unawaited(sync());
  }

  Future<void> _localNotifications() async {
    if (!ref.mounted || ref.read(authUserIdProvider) != scope.user) return;
    try {
      final repo = ref.read(expiryRepositoryProvider);
      final adapter = ref.read(expiryNotificationsProvider);
      final settings = ref.read(settingsProvider).value;
      final enabled =
          settings?.pushEnabled ?? await repo.notificationEnabled(scope);
      final member = ref.read(memberProvider).value;
      if (!ref.mounted || ref.read(authUserIdProvider) != scope.user) return;
      if (!enabled || (member != null && !member.can('alerts.view'))) {
        await adapter.clear();
        return;
      }
      if (await adapter.permitted()) {
        final entries = await repo.entries(scope);
        final days = settings?.days ?? await repo.notificationDays(scope);
        if (ref.mounted && ref.read(authUserIdProvider) == scope.user) {
          await adapter.update(scope, entries, days, true);
        }
      }
    } catch (e) {
      if (ref.mounted) {
        state = CatalogSyncState(
          message: 'تعذّر تحديث تنبيهات الجهاز: ${errorMessage(e)}',
          failed: true,
        );
      }
    }
  }
}
