import '../../records/presentation/record_providers.dart';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../core/domain/money.dart';
import '../../../core/providers.dart';
import '../../../core/cache/cached_query.dart';
import '../../../core/theme/stock_theme.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(memberProvider).requireValue!;
    final colors = Theme.of(context).colorScheme;
    if (ref.watch(dashboardProvider).value?.currency != 'YER') {
      return const PageBody(
        children: [
          InfoBanner(
            'تظهر الإحصاءات المالية بعد تفعيل الريال اليمني. البيانات السابقة محفوظة.',
          ),
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: () async {
        invalidateStore(ref);
        ref.invalidate(recentActivityProvider);
        await ref.read(dashboardProvider.future);
        await ref.read(dashboardProvider.notifier).revalidated;
      },
      child: PageBody(
        children: [
          SectionHeading(
            'نظرة على متجرك',
            subtitle: 'أهلًا ${member.name}، هذا ملخّص يومك.',
          ),
          AsyncPanel(
            value: ref.watch(dashboardProvider),
            retry: () => ref.invalidate(dashboardProvider),
            builder: (data) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HeroPanel(
                  eyebrow: 'مبيعات اليوم',
                  title: Money.json(
                    data.value('today_sales'),
                    currency: data.currency,
                  ).display,
                  icon: Icons.trending_up_rounded,

                  child: Column(
                    children: [
                      Divider(
                        color: Colors.white.withValues(alpha: .13),
                        height: 1,
                      ),
                      const SizedBox(height: 18),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _HeroMetric(
                              'آخر 7 أيام',
                              Money.json(
                                data.value('week_sales'),
                                currency: data.currency,
                              ).display,
                            ),
                          ),
                          const SizedBox(width: 18),
                          Expanded(
                            child: _HeroMetric(
                              'مبيعات الشهر',
                              Money.json(
                                data.value('month_sales'),
                                currency: data.currency,
                              ).display,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (member.can('sales.create') ||
                    member.can('products.add')) ...[
                  ResponsiveGrid(
                    children: [
                      if (member.can('sales.create'))
                        _QuickAction(
                          'بيع جديد',
                          'ابدأ عملية بيع',
                          Icons.qr_code_scanner_rounded,
                          () => context.go('/sales'),
                        ),
                      if (member.can('products.add'))
                        _QuickAction(
                          'إضافة منتج',
                          'وسّع كتالوج متجرك',
                          Icons.add_box_outlined,
                          () => context.push('/products/new'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 22),
                ],
                const SectionHeading('المخزون في لمحة'),
                ResponsiveGrid(
                  wideColumns: 4,
                  children: [
                    MetricCard(
                      label: 'إجمالي المنتجات',
                      value: '${data.value('products')}',
                      icon: Icons.inventory_2_outlined,
                      onTap: () => context.go('/products'),
                    ),
                    MetricCard(
                      label: 'وحدات المخزون',
                      value: '${data.value('stock')}',
                      icon: Icons.layers_outlined,
                      color: StockColors.blue,
                    ),
                    MetricCard(
                      label: 'دفعات قريبة الانتهاء',
                      value: '${data.value('near_expiry')}',
                      icon: Icons.event_outlined,
                      color: StockColors.amber,
                    ),
                    MetricCard(
                      label: 'منتجات منخفضة',
                      value: '${data.value('low_stock')}',
                      icon: Icons.trending_down_rounded,
                      color: StockColors.red,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SurfaceCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Wrap(
                    spacing: 18,
                    runSpacing: 10,
                    children: [
                      StatusBadge(
                        '${data.value('expired')} دفعات منتهية',
                        color: StockColors.red,
                        icon: Icons.event_busy_outlined,
                      ),
                      StatusBadge(
                        '${data.value('out_of_stock')} منتجات نافدة',
                        color: StockColors.amber,
                        icon: Icons.remove_shopping_cart_outlined,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SectionHeading(
                        'حركة المبيعات',
                        subtitle: 'إجمالي المبيعات خلال آخر 7 أيام',
                      ),
                      if (data.daily.isEmpty ||
                          !data.daily.any((d) => (d['total'] as num) > 0))
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: Column(
                            children: [
                              IconTile(Icons.bar_chart_rounded, size: 54),
                              SizedBox(height: 12),
                              Text('لم تُسجّل مبيعات خلال هذه الفترة'),
                            ],
                          ),
                        )
                      else
                        SizedBox(
                          height: 200,
                          child: Directionality(
                            textDirection: TextDirection.ltr,
                            child: BarChart(
                              BarChartData(
                                alignment: BarChartAlignment.spaceAround,
                                gridData: FlGridData(
                                  show: true,
                                  drawVerticalLine: false,
                                  getDrawingHorizontalLine: (_) => FlLine(
                                    color: colors.outlineVariant,
                                    strokeWidth: 1,
                                    dashArray: [4, 4],
                                  ),
                                ),
                                borderData: FlBorderData(show: false),
                                titlesData: FlTitlesData(
                                  topTitles: const AxisTitles(
                                    sideTitles: SideTitles(showTitles: false),
                                  ),
                                  rightTitles: const AxisTitles(
                                    sideTitles: SideTitles(showTitles: false),
                                  ),
                                  leftTitles: AxisTitles(
                                    sideTitles: SideTitles(
                                      showTitles: true,
                                      reservedSize: 42,
                                      getTitlesWidget: (v, _) => Text(
                                        NumberFormat.compact().format(v),
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ),
                                  bottomTitles: AxisTitles(
                                    sideTitles: SideTitles(
                                      showTitles: true,
                                      reservedSize: 30,
                                      getTitlesWidget: (v, _) {
                                        final i = v.toInt();
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                            top: 8,
                                          ),
                                          child: Text(
                                            i >= 0 && i < data.daily.length
                                                ? DateFormat('MM/dd').format(
                                                    DateTime.parse(
                                                      data.daily[i]['day'],
                                                    ),
                                                  )
                                                : '',
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: colors.onSurfaceVariant,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                                barGroups: [
                                  for (var i = 0; i < data.daily.length; i++)
                                    BarChartGroupData(
                                      x: i,
                                      barRods: [
                                        BarChartRodData(
                                          toY: (data.daily[i]['total'] as num)
                                              .toDouble(),
                                          width: 18,
                                          color: colors.primary,
                                          borderRadius:
                                              const BorderRadius.vertical(
                                                top: Radius.circular(6),
                                              ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          SectionHeading(
            'آخر العمليات',
            action: TextButton(
              onPressed: () => context.go('/reports'),
              child: const Text('عرض الكل'),
            ),
          ),
          AsyncPanel(
            value: ref.watch(recentActivityProvider),
            retry: () => ref.invalidate(recentActivityProvider),
            builder: (rows) => rows.isEmpty
                ? const EmptyState(
                    'لا توجد عمليات خلال آخر 30 يومًا',
                    subtitle:
                        'ستظهر المبيعات وحركات المخزون هنا بمجرد تسجيلها.',
                    icon: Icons.receipt_long_outlined,
                  )
                : SurfaceCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var i = 0; i < rows.take(5).length; i++) ...[
                          if (i > 0)
                            const Divider(height: 1, indent: 18, endIndent: 18),
                          ListTile(
                            leading: IconTile(
                              rows[i].containsKey('total')
                                  ? Icons.receipt_long_outlined
                                  : Icons.swap_vert_rounded,
                              size: 40,
                            ),
                            title: Text(
                              rows[i].containsKey('total')
                                  ? 'عملية بيع'
                                  : rows[i]['products']?['name'] ??
                                        'حركة مخزون',
                            ),
                            subtitle: Text(
                              _activityDate(rows[i]['created_at']),
                            ),
                            trailing: Text(
                              rows[i].containsKey('total')
                                  ? ((rows[i]['currency_code'] ?? 'SAR') ==
                                            'YER'
                                        ? Money.json(
                                            rows[i]['total'],
                                            currency: 'YER',
                                          ).display
                                        : 'عملية سابقة محفوظة')
                                  : '${rows[i]['quantity']} وحدة',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
          if (member.can('alerts.view')) ...[
            const SizedBox(height: 22),
            SectionHeading(
              'تنبيهات الصلاحية',
              action: TextButton(
                onPressed: () => context.go('/alerts'),
                child: const Text('عرض الكل'),
              ),
            ),
            AsyncPanel(
              value: ref.watch(visibleAlertsProvider),
              retry: () => ref.invalidate(alertsProvider),
              builder: (rows) {
                final current = rows
                    .where(
                      (r) =>
                          (r['inventory_batches']?['remaining_quantity'] ?? 0) >
                              0 ||
                          (r['expiry_entry_id'] != null &&
                              r['expiry_entries']?['deleted'] == false),
                    )
                    .take(3)
                    .toList();
                return current.isEmpty
                    ? const InfoBanner(
                        'لا توجد تنبيهات قائمة. تابع المخزون باستمرار.',
                        icon: Icons.verified_outlined,
                      )
                    : Column(
                        children: current
                            .map(
                              (r) => Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: SurfaceCard(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const IconTile(
                                        Icons.event_outlined,
                                        color: StockColors.amber,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              r['title'],
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium,
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              r['body'],
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      );
              },
            ),
          ],
          const SizedBox(height: 14),
        ],
      ),
    );
  }
}

class _HeroMetric extends StatelessWidget {
  const _HeroMetric(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(color: Color(0xffb7d4cc), fontSize: 11),
      ),
      const SizedBox(height: 5),
      Text(
        value,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  );
}

class _QuickAction extends StatelessWidget {
  const _QuickAction(this.title, this.subtitle, this.icon, this.onTap);
  final String title, subtitle;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
    onTap: onTap,
    child: Row(
      children: [
        IconTile(icon, size: 34),
        const SizedBox(width: 10),
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleSmall),
        ),
      ],
    ),
  );
}

String _activityDate(dynamic value) {
  final parsed = DateTime.tryParse('$value');
  return parsed == null
      ? ''
      : DateFormat('MM/dd  HH:mm')
            .format(parsed.toUtc().add(const Duration(hours: 3)));
}

final recentActivityProvider = FutureProvider<List<Map<String, dynamic>>>((
  ref,
) async {
  final m = requireMember(ref);
  final repo = ref.watch(reportRepositoryProvider);
  final now = DateTime.now();
  final results = await Future.wait([
    repo.sales(m.storeId, now.subtract(const Duration(days: 30)), now),
    if (m.can('reports.view') ||
        m.can('inventory.adjust') ||
        m.can('waste.manage'))
      repo.movements(m.storeId, now.subtract(const Duration(days: 30)), now)
    else
      Future<List<Map<String, dynamic>>>.value([]),
  ]).timeout(readDeadline);
  final hidden = await ref.watch(hiddenRecordsProvider.future);
  return [
    ...results[0].where((r) => r['voided_at'] == null),
    ...results[1].where((r) => !hidden.contains('movement:${r['id']}')),
  ]..sort((a, b) => (b['created_at'] as String).compareTo(a['created_at']));
}, retry: noReadRetry);
