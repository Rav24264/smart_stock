import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/theme/stock_theme.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../records/presentation/record_providers.dart';
import '../../records/presentation/delete_record.dart';

bool alertIsActive(Map<String, dynamic> a) {
  if (a['expiry_entry_id'] != null) {
    return a['expiry_entries']?['deleted'] == false;
  }
  return (a['inventory_batches']?['remaining_quantity'] ?? 0) > 0;
}

class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});
  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  bool activeOnly = true;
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
          'تنبيهات الصلاحية',
          subtitle: 'راجع الدفعات التي تحتاج إجراء، ثم احذف التنبيهات التي انتهيت منها.',
        ),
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
          retry: () {
            ref.invalidate(alertsProvider);
            ref.invalidate(hiddenRecordsProvider);
          },
          builder: (alerts) {
            final rows = alerts
                .where((a) => !activeOnly || alertIsActive(a))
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
                  const EmptyState(
                    'لا توجد تنبيهات هنا',
                    subtitle:
                        'تظهر تنبيهات الدفعات حسب مواعيد الصلاحية المحددة.',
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
                              const IconTile(
                                Icons.event_outlined,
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
                              alertIsActive(a)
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
