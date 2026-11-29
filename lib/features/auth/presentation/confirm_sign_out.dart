import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/async_panel.dart';

Future<bool> confirmSignOut(
  BuildContext context,
  WidgetRef ref, {
  Future<void> Function()? beforeSignOut,
}) async {
  if (ref.read(actionProvider).isLoading) return false;
  final repository = ref.read(authRepositoryProvider);
  final user = repository.currentUserId;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: const Icon(Icons.logout_rounded, size: 32),
      title: const Text('تسجيل الخروج؟'),
      content: const Text(
        'هل تريد إنهاء الجلسة والعودة إلى شاشة تسجيل الدخول؟',
      ),
      actions: [
        TextButton(
          key: const ValueKey('cancel-sign-out'),
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          key: const ValueKey('confirm-sign-out'),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('تسجيل الخروج'),
        ),
      ],
    ),
  );
  if (confirmed != true ||
      !context.mounted ||
      repository.currentUserId != user) {
    return false;
  }
  return runAction(context, ref, () async {
    await beforeSignOut?.call();
    await repository.logout();
  });
}
