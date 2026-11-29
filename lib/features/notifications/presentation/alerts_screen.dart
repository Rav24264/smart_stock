import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/theme/stock_theme.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../records/presentation/record_providers.dart';
import '../../records/presentation/delete_record.dart';

bool alertIsActive(Map<String, dynamic> a) {
  if (a['kind'] == 'low_stock' || a['kind'] == 'out_of_stock') {
    return a['resolved_at'] == null;
  }
  if (a['expiry_entry_id'] != null) {
    return a['expiry_entries']?['deleted'] == false;
  }
  return (a['inventory_batches']?['remaining_quantity'] ?? 0) > 0;
}

class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key, this.initialStock = false});
  final bool initialStock;
  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  bool activeOnly = true;
  late bool stock = widget.initialStock;
  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () async {
      ref.invalidate(alertsProvider);
      ref.invalidate(hiddenRecordsProvider);
      await ref.read(visibleAlertsProvider.future);
    },
    child: PageBody(
      children: [
        const SectionHeading(
          'التنبيهات',
          subtitle: 'الصلاحية والمخزون في قسمين واضحين.',
        ),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('تنبيهات الصلاحية')),
            ButtonSegment(value: true, label: Text('تنبيهات نفاذ المخزون')),
          ],
          selected: {stock},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => stock = v.first),
        ),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('تحتاج مراجعة')),
            ButtonSegment(value: false, label: Text('كل التنبيهات')),
          ],
          selected: {activeOnly},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => activeOnly = v.first),
        ),
        const SizedBox(height: 16),
        AsyncPanel(
          value: ref.watch(visibleAlertsProvider),
          extraFailureAction: stock
              ? null
              : TextButton(
                  onPressed: () => context.go('/alerts-local'),
                  child: const Text('متابعة الصلاحية المحفوظة على الجهاز'),
                ),
          retry: () {
            ref.invalidate(alertsProvider);
            ref.invalidate(hiddenRecordsProvider);
          },
          builder: (alerts) {
            final rows = alerts
                .where(
                  (a) =>
                      ((a['kind'] ?? 'expiry') != 'expiry') == stock &&
                      (!activeOnly || alertIsActive(a)),
                )
                .toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${rows.length} تنبيه',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 12),
                if (rows.isEmpty)
                  EmptyState(
                    'لا توجد تنبيهات هنا',
                    subtitle: stock
                        ? 'تظهر هنا المنتجات التي بلغت حد انخفاض المخزون أو نفدت كميتها.'
                        : 'تظهر تنبيهات الدفعات حسب مواعيد الصلاحية المحددة.',
                    icon: Icons.notifications_none_outlined,
                  ),
                for (final a in rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SurfaceCard(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              IconTile(
                                stock
                                    ? Icons.inventory_2_outlined
                                    : Icons.event_outlined,
                                color: StockColors.amber,
                                size: 38,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      a['title'] ?? 'تنبيه صلاحية',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall,
                                    ),
                                    const SizedBox(height: 5),
                                    Text(a['body'] ?? ''),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'حذف التنبيه',
                                onPressed: () => deleteRecord(
                                  context,
                                  ref,
                                  kind: 'alert',
                                  id: a['id'],
                                  title: 'التنبيه',
                                ),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: StatusBadge(
                              stock
                                  ? (alertIsActive(a)
                                        ? 'يحتاج إعادة تعبئة'
                                        : 'انتهت الحالة')
                                  : alertIsActive(a)
                                  ? a['expiry_entry_id'] != null
                                        ? 'دفعة تحتاج مراجعة'
                                        : 'المتبقي ${a['inventory_batches']?['remaining_quantity']} وحدة'
                                  : 'انتهت متابعة الدفعة',
                              icon: Icons.layers_outlined,
                              color: alertIsActive(a)
                                  ? StockColors.amber
                                  : StockColors.emerald,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
}
