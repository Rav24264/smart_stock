import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../errors/app_error.dart';
import '../providers.dart';
import 'stock_widgets.dart';
import 'startup_splash.dart';

class AsyncPanel<T> extends StatelessWidget {
  const AsyncPanel({
    super.key,
    required this.value,
    required this.builder,
    required this.retry,
    this.keepDataOnRefresh = true,
    this.startup = false,
    this.onSignOut,
    this.extraFailureAction,
  });
  final AsyncValue<T> value;
  final Widget Function(T) builder;
  final VoidCallback retry;
  final bool keepDataOnRefresh;
  final bool startup;
  final VoidCallback? onSignOut;
  final Widget? extraFailureAction;
  @override
  Widget build(BuildContext context) => value.when(
    skipLoadingOnRefresh: keepDataOnRefresh,
    data: builder,
    loading: () => startup
        ? Stack(
            children: [
              const StartupSplash(),
              if (extraFailureAction != null)
                Positioned(
                  left: 18,
                  right: 18,
                  bottom: 24,
                  child: SafeArea(
                    child: Material(
                      borderRadius: BorderRadius.circular(18),
                      child: extraFailureAction!,
                    ),
                  ),
                ),
            ],
          )
        : const ContentSkeleton(),
    error: (e, _) => startup
        ? Scaffold(body: SafeArea(child: _failure(context, e)))
        : _failure(context, e),
  );
  Widget _failure(BuildContext context, Object error) => Center(
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const IconTile(Icons.cloud_off_outlined, size: 60),
            const SizedBox(height: 12),
            Text(errorMessage(error), textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: retry,
              icon: const Icon(Icons.refresh),
              label: const Text('إعادة المحاولة'),
            ),
            if (onSignOut != null)
              TextButton(
                onPressed: onSignOut,
                child: const Text('تسجيل الخروج'),
              ),
            ?extraFailureAction,
          ],
        ),
      ),
    ),
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState(
    this.message, {
    super.key,
    this.icon = Icons.inventory_2_outlined,
    this.subtitle,
    this.action,
  });
  final String message;
  final IconData icon;
  final String? subtitle;
  final Widget? action;
  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconTile(icon, size: 68),
          const SizedBox(height: 16),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 8),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 20), action!],
        ],
      ),
    ),
  );
}

class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 18 : 28),
    children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ],
  );
}

Future<bool> runAction(
  BuildContext context,
  WidgetRef ref,
  Future<void> Function() action, {
  String? success,
}) async {
  final ok = await ref.read(actionProvider.notifier).run(action);
  if (context.mounted) {
    final error = ref.read(actionProvider).error;
    if (error != null || success != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error == null ? success! : errorMessage(error))),
      );
    }
  }
  return ok;
}
