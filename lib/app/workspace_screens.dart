import '../features/expiry/domain/expiry_entry.dart';
import '../features/expiry/presentation/expiry_screen.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/providers.dart';
import '../core/domain/money.dart';
import '../core/widgets/async_panel.dart';
import '../core/widgets/stock_widgets.dart';

class WorkspaceHome extends ConsumerWidget {
  const WorkspaceHome({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(memberProvider).requireValue!;
    Widget action(String title, String subtitle, IconData icon, String path) =>
        SurfaceCard(
          onTap: () => context.go(path),
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconTile(icon, size: 44),
              const SizedBox(height: 14),
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        );
    return PageBody(
      children: [
        Text(
          'ماذا تريد أن تنجز الآن؟',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        const Text('اختر المهمة، وستجد خطواتها في مكان واحد.'),
        const SizedBox(height: 20),
        ResponsiveGrid(
          children: [
            if (member.can('sales.create'))
              action(
                'بيع للعميل',
                'مسح الأصناف وتأكيد الطلب',
                Icons.point_of_sale_outlined,
                '/sales',
              ),
            if (member.can('products.view'))
              action(
                'المنتجات والمخزون',
                'بحث، كميات، واستلام دفعات',
                Icons.inventory_2_outlined,
                '/products',
              ),
          ],
        ),
        const SizedBox(height: 26),
        const SectionHeading(
          'ملخص اليوم',
          subtitle: 'للمتابعة السريعة؛ التفاصيل من المزيد.',
        ),
        if (member.can('reports.view'))
          AsyncPanel(
            value: ref.watch(dashboardProvider),
            keepDataOnRefresh: true,
            retry: () => ref.invalidate(dashboardProvider),
            builder: (data) => ResponsiveGrid(
              children: [
                SurfaceCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('مبيعات اليوم'),
                      const SizedBox(height: 10),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          data.currency == 'YER'
                              ? Money.json(
                                  data.value('today_sales'),
                                  currency: 'YER',
                                ).display
                              : '—',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ),
                    ],
                  ),
                ),
                MetricCard(
                  label: 'المنتجات',
                  value: '${data.value('products')}',
                  icon: Icons.inventory_2_outlined,
                ),
                MetricCard(
                  label: 'قريبة الانتهاء',
                  value: '${data.value('near_expiry')}',
                  icon: Icons.event_outlined,
                  onTap: () => context.go('/alerts'),
                ),
                MetricCard(
                  label: 'مخزون نافد',
                  value: '${data.value('out_of_stock')}',
                  icon: Icons.remove_shopping_cart_outlined,
                  onTap: () => context.go('/products?stock=empty'),
                ),
              ],
            ),
          )
        else
          const InfoBanner(
            'استخدم المنتجات للاطلاع على الكمية، والبيع لتسجيل طلب العميل.',
          ),
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: () => context.go('/more'),
          icon: const Icon(Icons.grid_view_outlined),
          label: const Text('بقية أدوات المتجر'),
        ),
      ],
    );
  }
}

class WorkspaceMore extends ConsumerWidget {
  const WorkspaceMore({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(memberProvider).requireValue!;
    Widget item(
      String title,
      String subtitle,
      IconData icon,
      VoidCallback action,
    ) => ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: IconTile(icon, size: 38),
      title: Text(title, style: Theme.of(context).textTheme.titleSmall),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_left, size: 20),
      onTap: action,
    );
    Widget route(String title, String subtitle, IconData icon, String path) =>
        item(title, subtitle, icon, () => context.go(path));
    Widget section(String title, List<Widget> items) => items.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: 10),
                SurfaceCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (var i = 0; i < items.length; i++) ...[
                        if (i > 0)
                          const Divider(height: 1, indent: 16, endIndent: 16),
                        items[i],
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
    return PageBody(
      children: [
        const SectionHeading(
          'أدوات المتجر',
          subtitle: 'المتابعة والإدارة مرتبة حسب المهمة.',
        ),
        section('المتابعة', [
          if (m.can('alerts.view'))
            route(
              'الصلاحية والتنبيهات',
              'الدفعات التي تحتاج مراجعة',
              Icons.notifications_none_outlined,
              '/alerts',
            ),
          if (m.can('reports.view') ||
              m.can('sales.view') ||
              m.can('waste.manage'))
            route(
              'سجل المبيعات والتقارير',
              'العمليات والتصفية والتصدير',
              Icons.receipt_long_outlined,
              '/reports',
            ),
          if (m.can('reports.view'))
            route(
              'إحصاءات المتجر',
              'ملخص المبيعات وحركة المخزون',
              Icons.bar_chart_outlined,
              '/overview',
            ),
        ]),
        section('الإدارة والبيانات', [
          if (m.owner)
            route(
              'إدارة الموظفين',
              'الحسابات والصلاحيات والمحذوفون',
              Icons.people_alt_outlined,
              '/team',
            ),
          if (m.can('products.view'))
            item(
              'النسخ الاحتياطي والاستعادة',
              'نسخة على الهاتف أو Google Drive',
              Icons.backup_outlined,
              () {
                final scope = ExpiryScope(
                  project: ref.read(configProvider).supabaseUrl,
                  user: m.userId,
                  store: m.storeId,
                  name: ref.read(settingsProvider).value?.name ?? 'متجري',
                );
                Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute(
                    builder: (_) => ExpiryBackupScreen(scope: scope),
                  ),
                );
              },
            ),
        ]),
        section('الحساب', [
          route(
            'إعدادات المتجر والحساب',
            'التنبيهات والمظهر وأمان الحساب',
            Icons.settings_outlined,
            '/settings',
          ),
        ]),
        Row(
          children: [
            const IconTile(Icons.person_outline, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(m.name, style: Theme.of(context).textTheme.titleSmall),
                  Text(
                    m.owner ? 'مالك المتجر' : 'موظف المتجر',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
