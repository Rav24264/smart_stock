import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import '../theme/stock_theme.dart';

class ReadSyncStrip extends ConsumerWidget {
  const ReadSyncStrip({super.key, required this.location});
  final String location;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resources = switch (location.split('/').elementAtOrNull(1)) {
      'dashboard' => ['dashboard'],
      'products' => ['products', 'batches'],
      'sales' => ['products', 'batches'],
      'team' => ['employees'],
      'settings' => ['settings'],
      'alerts' => ['alerts'],
      _ => <String>[],
    };
    final states = ref.watch(readStatusProvider).value ?? const {};
    final relevant = resources
        .map((r) => states[ref.watch(readKeyProvider(r))])
        .where((s) => s?.savedAt != null)
        .toList();
    if (relevant.isEmpty) return const SizedBox.shrink();
    final failed = relevant.any((s) => s!.error != null);
    final refreshing = relevant.any((s) => s!.refreshing);
    final date = relevant
        .map((s) => s!.savedAt!)
        .reduce((a, b) => a.isBefore(b) ? a : b)
        .toLocal();
    final time =
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final color = failed
        ? StockColors.amber
        : Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
      color: color.withValues(alpha: failed ? .08 : .025),
      child: Row(
        children: [
          Icon(
            failed
                ? Icons.cloud_off_outlined
                : refreshing
                ? Icons.sync_rounded
                : Icons.check_circle_outline_rounded,
            size: 15,
            color: color,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              failed
                  ? 'الاتصال غير متاح · نسخة محفوظة من $time'
                  : refreshing
                  ? 'نعرض آخر نسخة · يتم تحديثها في الخلفية'
                  : 'آخر مزامنة $time',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (failed)
            IconButton(
              tooltip: 'إعادة المزامنة',
              visualDensity: VisualDensity.compact,
              onPressed: () => invalidateStore(ref),
              icon: const Icon(Icons.refresh_rounded, size: 19),
            ),
        ],
      ),
    );
  }
}
