import '../../records/presentation/record_providers.dart';
import '../../records/presentation/delete_record.dart';

import 'package:material_ui/material_ui.dart';

import 'report_export_button.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/domain/money.dart';
import '../../../core/providers.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/cache/cached_query.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/theme/stock_theme.dart';
import '../../../core/domain/store_clock.dart';
import '../domain/report_repository.dart';

const reportLabels = {
  ReportKind.sales: 'المبيعات',
  ReportKind.inventory: 'المخزون',
  ReportKind.nearExpiry: 'قريبة الانتهاء',
  ReportKind.expired: 'منتهية الصلاحية',
  ReportKind.waste: 'التالف والفاقد',
  ReportKind.activity: 'نشاط الموظفين',
};
final reportFilterProvider =
    NotifierProvider<ReportFilterController, ReportFilter>(
      ReportFilterController.new,
    );

class ReportFilterController extends Notifier<ReportFilter> {
  @override
  ReportFilter build() {
    final today = storeDate();
    return ReportFilter(
      kind: ReportKind.sales,
      currency: 'YER',
      from: today.subtract(const Duration(days: 30)),
      to: today.add(const Duration(days: 1)),
    );
  }

  void change({
    ReportKind? kind,
    DateTime? from,
    DateTime? to,
    String? search,
    String? currency,
    bool? includeDeleted,
  }) => state = ReportFilter(
    kind: kind ?? state.kind,
    from: from ?? state.from,
    to: to ?? state.to,
    search: search ?? state.search,
    currency: currency ?? state.currency,
    includeDeleted: includeDeleted ?? state.includeDeleted,
  );
}

final reportRowsProvider = FutureProvider<List<Map<String, dynamic>>>((ref) {
  return _loadReport(ref).timeout(readDeadline);
}, retry: noReadRetry);

Future<List<Map<String, dynamic>>> _loadReport(Ref ref) async {
  final f = ref.watch(reportFilterProvider);
  final m = requireMember(ref);
  final repo = ref.watch(reportRepositoryProvider);
  List<Map<String, dynamic>> rows;
  switch (f.kind) {
    case ReportKind.sales:
      rows = await repo.sales(m.storeId, _riyadhUtc(f.from), _riyadhUtc(f.to));
      rows = rows
          .where(
            (r) =>
                (r['currency_code'] ?? 'SAR') == 'YER' &&
                (f.includeDeleted || r['voided_at'] == null),
          )
          .map((r) => {...r, 'currency_code': 'YER'})
          .toList();
    case ReportKind.waste:
      rows = await repo.movements(
        m.storeId,
        _riyadhUtc(f.from),
        _riyadhUtc(f.to),
        wasteOnly: true,
      );
    case ReportKind.activity:
      rows = await repo.audit(m.storeId, _riyadhUtc(f.from), _riyadhUtc(f.to));
    case ReportKind.inventory:
    case ReportKind.nearExpiry:
    case ReportKind.expired:
      final today = storeDate();
      final batches = await ref.watch(batchesProvider.future);
      rows = batches
          .where(
            (b) =>
                f.kind == ReportKind.inventory ||
                (b.remaining > 0 &&
                    (f.kind == ReportKind.expired
                        ? b.expiredAt(today)
                        : !b.expiredAt(today) &&
                              !b.expiration.isAfter(
                                today.add(const Duration(days: 30)),
                              ))),
          )
          .map(
            (b) => {
              'id': b.id,
              'name': b.productName,
              'quantity': b.remaining,
              'received': b.received,
              'expiration': DateFormat('yyyy/MM/dd').format(b.expiration),
              'production': b.production == null
                  ? ''
                  : DateFormat('yyyy/MM/dd').format(b.production!),
              'notes': b.notes,
              'supplier': b.supplier ?? '',
            },
          )
          .toList();
  }
  final hidden = await ref.watch(hiddenRecordsProvider.future);
  final kind = f.kind == ReportKind.waste
      ? 'movement'
      : f.kind == ReportKind.activity
      ? 'audit'
      : null;
  if (kind != null) {
    rows = rows.where((r) => !hidden.contains('$kind:${r['id']}')).toList();
  }
  final search = f.search.trim().toLowerCase();
  return search.isEmpty
      ? rows
      : rows
            .where((r) => r.values.join(' ').toLowerCase().contains(search))
            .toList();
}

DateTime _riyadhUtc(DateTime d) =>
    DateTime.utc(d.year, d.month, d.day).subtract(const Duration(hours: 3));

class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(reportFilterProvider);
    final member = ref.watch(memberProvider).requireValue!;
    final allowed = reportLabels.entries
        .where(
          (e) => switch (e.key) {
            ReportKind.activity => member.owner,
            ReportKind.sales =>
              member.can('sales.view') || member.can('reports.view'),
            ReportKind.waste =>
              member.can('waste.manage') || member.can('reports.view'),
            _ => member.can('reports.view'),
          },
        )
        .toList();
    if (!allowed.any((e) => e.key == filter.kind)) {
      return PageBody(
        children: [
          const EmptyState('اختر تقريرًا متاحًا لحسابك'),
          ...allowed.map(
            (e) => OutlinedButton(
              onPressed: () =>
                  ref.read(reportFilterProvider.notifier).change(kind: e.key),
              child: Text(e.value),
            ),
          ),
        ],
      );
    }
    return PageBody(
      children: [
        const SectionHeading(
          'التقارير',
          subtitle: 'حدد النوع والفترة، ثم راجع النتائج أو صدّرها.',
        ),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<ReportKind>(
                key: ValueKey(filter.kind),
                initialValue: filter.kind,
                items: allowed
                    .map(
                      (e) =>
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                    )
                    .toList(),
                onChanged: (kind) =>
                    ref.read(reportFilterProvider.notifier).change(kind: kind),
                decoration: const InputDecoration(labelText: 'نوع التقرير'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: ValueKey(('search', filter.kind)),
                initialValue: filter.search,
                decoration: const InputDecoration(
                  labelText: 'بحث داخل النتائج',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (v) =>
                    ref.read(reportFilterProvider.notifier).change(search: v),
              ),
              if (filter.kind == ReportKind.sales)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('إظهار المبيعات الملغاة'),
                  value: filter.includeDeleted,
                  onChanged: (v) => ref
                      .read(reportFilterProvider.notifier)
                      .change(includeDeleted: v),
                ),
              const SizedBox(height: 12),
              if ([
                ReportKind.sales,
                ReportKind.waste,
                ReportKind.activity,
              ].contains(filter.kind))
                OutlinedButton.icon(
                  onPressed: () async {
                    final range = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(2020),
                      lastDate: storeDate(),
                      initialDateRange: DateTimeRange(
                        start: filter.from,
                        end: filter.to.subtract(const Duration(days: 1)),
                      ),
                    );
                    if (range != null) {
                      ref
                          .read(reportFilterProvider.notifier)
                          .change(
                            from: range.start,
                            to: range.end.add(const Duration(days: 1)),
                          );
                    }
                  },
                  icon: const Icon(Icons.date_range),
                  label: Text(
                    '${DateFormat('yyyy/MM/dd').format(filter.from)} — ${DateFormat('yyyy/MM/dd').format(filter.to.subtract(const Duration(days: 1)))}',
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        AsyncPanel(
          value: ref.watch(reportRowsProvider),
          retry: () => ref.invalidate(reportRowsProvider),
          builder: (rows) {
            if (rows.isEmpty) {
              return EmptyState(
                filter.kind == ReportKind.sales
                    ? 'لا توجد مبيعات يمنية ضمن هذه الفترة'
                    : 'لا توجد نتائج ضمن التصفية الحالية',
                subtitle: filter.kind == ReportKind.sales
                    ? 'العمليات السابقة محفوظة في البيانات ولم تُحوّل أرقامها إلى عملة أخرى.'
                    : null,
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ResponsiveGrid(
                  children: [
                    MetricCard(
                      label: 'عدد النتائج',
                      value: '${rows.length}',
                      icon: Icons.receipt_long_outlined,
                      color: StockColors.blue,
                    ),
                    if (filter.kind == ReportKind.sales)
                      MetricCard(
                        label: 'إجمالي المبيعات',
                        value: rows
                            .where((r) => r['voided_at'] == null)
                            .fold(
                              Money(0, currency: filter.currency),
                              (s, r) =>
                                  s +
                                  Money.json(
                                    r['total'],
                                    currency: r['currency_code'] ?? 'SAR',
                                  ),
                            )
                            .display,
                        icon: Icons.trending_up_rounded,
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: ReportExportButton(
                    report: exportMapReport(reportLabels[filter.kind]!, rows),
                  ),
                ),
                ...rows.map((r) => ReportCard(row: r, kind: filter.kind)),
              ],
            );
          },
        ),
      ],
    );
  }
}

class ReportCard extends ConsumerWidget {
  const ReportCard({super.key, required this.row, required this.kind});
  final Map<String, dynamic> row;
  final ReportKind kind;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(memberProvider).requireValue!;
    final sale = kind == ReportKind.sales,
        activity = kind == ReportKind.activity,
        waste = kind == ReportKind.waste;
    final cancelled = row['voided_at'] != null;
    final recordKind = sale
        ? 'sale'
        : activity
        ? 'audit'
        : waste
        ? 'movement'
        : 'batch';
    final mayDelete = sale
        ? member.can('sales.void') && !cancelled
        : activity
        ? member.owner
        : waste
        ? member.can('reports.view') || member.can('waste.manage')
        : member.can('inventory.adjust');
    String title;
    if (sale) {
      title = Money.json(
        row['total'],
        currency: row['currency_code'] ?? 'YER',
      ).display;
    } else if (activity) {
      title = _auditLabel(row['action']);
    } else if (waste) {
      title = row['products']?['name'] ?? 'منتج';
    } else {
      title = row['name'] ?? 'دفعة';
    }
    final subtitle = sale
        ? _date(row['created_at'])
        : activity
        ? '${row['profiles']?['full_name'] ?? 'موظف المتجر'} · ${_date(row['created_at'])}'
        : waste
        ? '${row['reason']} · ${_date(row['created_at'])}'
        : 'انتهاء ${row['expiration']} · المتبقي ${row['quantity']} وحدة';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SurfaceCard(
        padding: EdgeInsets.zero,
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          leading: IconTile(
            sale
                ? Icons.receipt_long_outlined
                : activity
                ? Icons.person_outline
                : waste
                ? Icons.inventory_outlined
                : Icons.layers_outlined,
            size: 36,
          ),
          title: Text(title),
          subtitle: Text(cancelled ? 'ملغاة · $subtitle' : subtitle),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sale) ...[
              for (final item in (row['sale_items'] as List? ?? []))
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${item['product_name']} × ${item['quantity']}'),
                  trailing: Text(
                    Money.json(item['line_total'], currency: 'YER').display,
                  ),
                ),
              if (cancelled) Text('سبب الإلغاء: ${row['void_reason'] ?? ''}'),
            ],
            if (!sale && !activity && !waste) ...[
              Text('المستلم: ${row['received']} وحدة'),
              if ('${row['supplier'] ?? ''}'.isNotEmpty)
                Text('رقم الدفعة: ${row['supplier']}'),
              if ('${row['notes'] ?? ''}'.isNotEmpty) Text(row['notes']),
            ],
            const SizedBox(height: 8),
            SelectableText(
              'رقم السجل: ${row['id']}',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            if (mayDelete)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: () => deleteRecord(
                    context,
                    ref,
                    kind: recordKind,
                    id: row['id'],
                    title: sale
                        ? 'البيع'
                        : activity
                        ? 'سجل النشاط'
                        : waste
                        ? 'سجل الفاقد'
                        : 'الدفعة',
                  ),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: Text(
                    sale
                        ? 'إلغاء البيع وإرجاع المخزون'
                        : activity || waste
                        ? 'حذف من قائمتي'
                        : 'حذف الدفعة',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _date(dynamic value) {
  final d = DateTime.parse(value).toUtc().add(const Duration(hours: 3));
  return DateFormat('yyyy/MM/dd HH:mm').format(d);
}

String _auditLabel(String action) =>
    const {
      'owner.bootstrap': 'تأسيس المتجر',
      'product.save': 'حفظ منتج',
      'batch.add': 'استلام دفعة',
      'sale.create': 'تسجيل بيع',
      'employee.invite': 'دعوة موظف',
      'employee.create': 'إنشاء حساب موظف',
      'employee.update': 'تعديل موظف',
      'settings.update': 'تعديل الإعدادات',
      'inventory.correction': 'تصحيح مخزون',
      'inventory.expired': 'تسجيل منتهي',
      'inventory.damaged': 'تسجيل تالف',
      'inventory.loss': 'تسجيل فاقد',
    }[action] ??
    'عملية إدارية';
