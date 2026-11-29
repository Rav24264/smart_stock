import '../../../core/widgets/stock_app_bar.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/domain/store_clock.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/widgets/barcode_screen.dart';
import '../../../core/errors/app_error.dart';
import '../../catalog/presentation/product_form_screen.dart';
import '../../catalog/presentation/stock_product_actions.dart';
import '../../reports/presentation/report_export_button.dart';
import '../domain/expiry_entry.dart';
import '../domain/expiry_repository.dart';
import 'expiry_screen.dart' show ExpiryEntryForm, ExpiryBackupScreen;
import 'expiry_providers.dart';
import 'catalog_sync.dart';

enum CatalogView { home, products, reports, alerts }

class CatalogLauncher extends ConsumerWidget {
  const CatalogLauncher({
    super.key,
    this.view = CatalogView.products,
    this.filter = ExpiryFilter.all,
  });
  final CatalogView view;
  final ExpiryFilter filter;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(memberProvider).requireValue!;
    return UnifiedCatalogScreen(
      scope: ExpiryScope(
        project: ref.watch(configProvider).supabaseUrl,
        user: m.userId,
        store: m.storeId,
        name: ref.watch(settingsProvider).value?.name ?? 'متجري',
      ),
      view: view,
      initialFilter: filter,
      canCreate: m.can('products.add'),
      canAddBatch: m.can('batches.add'),
      canEdit: m.can('products.edit'),
    );
  }
}

class UnifiedCatalogScreen extends ConsumerStatefulWidget {
  const UnifiedCatalogScreen({
    super.key,
    required this.scope,
    this.view = CatalogView.products,
    this.initialFilter = ExpiryFilter.all,
    this.offline = false,
    this.canCreate = true,
    this.canAddBatch = true,
    this.canEdit = true,
  });
  final ExpiryScope scope;
  final CatalogView view;
  final ExpiryFilter initialFilter;
  final bool offline, canCreate, canAddBatch, canEdit;
  @override
  ConsumerState<UnifiedCatalogScreen> createState() =>
      _UnifiedCatalogScreenState();
}

class _UnifiedCatalogScreenState extends ConsumerState<UnifiedCatalogScreen>
    with WidgetsBindingObserver {
  final search = TextEditingController();
  String query = '';
  late ExpiryFilter filter;
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    filter = widget.initialFilter;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant UnifiedCatalogScreen old) {
    super.didUpdateWidget(old);
    if (old.initialFilter != widget.initialFilter) {
      filter = widget.initialFilter;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      unawaited(ref.read(catalogSyncProvider(widget.scope).notifier).sync());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    debounce?.cancel();
    search.dispose();
    super.dispose();
  }

  Future<void> _add([CatalogProduct? product]) async {
    if (!widget.offline) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const ProductFormScreen()),
      );
      if (mounted) {
        ref.read(catalogSyncProvider(widget.scope).notifier).localChanged();
      }
      return;
    }
    final repo = ref.read(expiryRepositoryProvider);
    final known = await repo.entries(widget.scope);
    if (!mounted) return;
    final result = await Navigator.push<ExpiryEntry>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ExpiryEntryForm(catalogProduct: product, knownEntries: known),
      ),
    );
    if (result == null || !mounted) return;
    try {
      await SaveExpiryEntry(repo)(widget.scope, result);
      if (mounted) {
        ref.read(catalogSyncProvider(widget.scope).notifier).localChanged();
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('تم الحفظ')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(e))));
      }
    }
  }

  void _open(CatalogGroup g) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => CatalogProductPage(
        scope: widget.scope,
        barcode: g.barcode,
        canAdd: widget.canAddBatch,
        canEdit: widget.canEdit,
        offline: widget.offline,
      ),
    ),
  );
  void _filter(ExpiryFilter value) {
    if (widget.view == CatalogView.home && !widget.offline) {
      context.go('/products?period=${value.name}');
    } else {
      setState(() => filter = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(catalogSyncProvider(widget.scope));
    final data = ref.watch(catalogGroupsProvider(widget.scope));
    final groups = data.value ?? [];
    final today = storeDate();
    final batches = groups
        .expand((g) => g.batches)
        .where((e) => !e.deleted)
        .toList();
    final days =
        ref.watch(catalogDaysProvider(widget.scope)).value ??
        const [30, 15, 7, 0];
    final threshold = days.isEmpty ? 0 : days.reduce((a, b) => a > b ? a : b);
    final rows = batches
        .where((e) => e.matches(filter, today, query))
        .where(
          (e) =>
              widget.view != CatalogView.alerts ||
              e.daysLeft(today) <= threshold,
        )
        .toList();
    final shown = groups.where((g) {
      final q = query.trim().toLowerCase();
      return (q.isEmpty ||
              '${g.name} ${g.barcode}'.toLowerCase().contains(q) ||
              g.batches.any((e) => e.matches(ExpiryFilter.all, today, q))) &&
          (filter == ExpiryFilter.all ||
              g.batches.any((e) => e.matches(filter, today, '')));
    }).toList();
    final title = switch (widget.view) {
      CatalogView.home => 'متابعة صلاحية المنتجات',
      CatalogView.products => 'منتجات المتجر',
      CatalogView.reports => 'تقارير الصلاحية',
      CatalogView.alerts => 'التنبيهات',
    };
    final home = widget.view == CatalogView.home;
    Widget card(CatalogGroup g) {
      final active = g.batches.where((e) => !e.deleted).toList()
        ..sort((a, b) => a.expiration.compareTo(b.expiration));
      final first = active.firstOrNull;
      return SurfaceCard(
        onTap: () => _open(g),
        child: Row(
          children: [
            IconTile(
              first != null && first.daysLeft(today) < 0
                  ? Icons.warning_amber_rounded
                  : Icons.inventory_2_outlined,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(g.name, style: Theme.of(context).textTheme.titleMedium),
                  Text(
                    g.barcode,
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    first == null
                        ? 'لم تُضف دفعات بعد'
                        : '${active.length == 1 ? 'دفعة واحدة' : '${active.length} دفعات'} • أقرب انتهاء ${isoDay(first.expiration)}',
                  ),
                  if (g.batches.any((e) => e.pending))
                    const Text(
                      'محفوظ على الجهاز • بانتظار المزامنة',
                      style: TextStyle(fontSize: 12),
                    ),
                ],
              ),
            ),
            const Icon(Icons.chevron_left),
          ],
        ),
      );
    }

    final body = CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(18),
          sliver: SliverList.list(
            children: [
              SectionHeading(
                title,
                subtitle: home
                    ? 'كل منتجاتك ودفعاتها في مكان واحد.'
                    : 'ابحث عن المنتج، ثم افتح دفعاته.',
                action: PopupMenuButton<String>(
                  tooltip: 'خيارات المنتجات',
                  onSelected: (v) {
                    if (v == 'backup') {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              ExpiryBackupScreen(scope: widget.scope),
                        ),
                      );
                    } else {
                      unawaited(
                        ref
                            .read(catalogSyncProvider(widget.scope).notifier)
                            .sync(),
                      );
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'sync', child: Text('تحديث المنتجات')),
                    PopupMenuItem(
                      value: 'backup',
                      child: Text('النسخ الاحتياطي والاستعادة'),
                    ),
                  ],
                ),
              ),
              if (home) ...[
                ResponsiveGrid(
                  children: [
                    MetricCard(
                      label: 'المنتجات',
                      value: '${groups.length}',
                      icon: Icons.inventory_2_outlined,
                      onTap: () => _filter(ExpiryFilter.all),
                    ),
                    MetricCard(
                      label: 'خلال 7 أيام',
                      value:
                          '${batches.where((e) => e.matches(ExpiryFilter.week, today, '')).map((e) => e.barcode).toSet().length}',
                      icon: Icons.event_busy,
                      onTap: () => _filter(ExpiryFilter.week),
                    ),
                    MetricCard(
                      label: 'المنتهية',
                      value:
                          '${batches.where((e) => e.daysLeft(today) < 0).map((e) => e.barcode).toSet().length}',
                      icon: Icons.warning_amber_rounded,
                      onTap: () => _filter(ExpiryFilter.expired),
                    ),
                    MetricCard(
                      label: 'الدفعات',
                      value: '${batches.length}',
                      icon: Icons.layers_outlined,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (widget.canCreate)
                  FilledButton.icon(
                    onPressed: () => _add(),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة منتج'),
                  ),
              ],
              if (!home) ...[
                TextField(
                  controller: search,
                  decoration: InputDecoration(
                    hintText: 'اسم المنتج أو الباركود',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(
                      tooltip: 'مسح الباركود',
                      icon: const Icon(Icons.qr_code_scanner),
                      onPressed: () async {
                        final code = await Navigator.push<String>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const BarcodeScreen(),
                          ),
                        );
                        if (code != null && mounted) {
                          search.text = code;
                          setState(() => query = code);
                        }
                      },
                    ),
                  ),
                  onChanged: (v) {
                    debounce?.cancel();
                    debounce = Timer(const Duration(milliseconds: 200), () {
                      if (mounted) setState(() => query = v);
                    });
                  },
                ),
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: expiryFilterLabels.entries
                        .map(
                          (e) => Padding(
                            padding: const EdgeInsetsDirectional.only(end: 8),
                            child: ChoiceChip(
                              label: Text(e.value),
                              selected: filter == e.key,
                              onSelected: (_) => _filter(e.key),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      status.message.isEmpty ? '' : status.message,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (status.busy)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
              if (data.hasError) Text(errorMessage(data.error!)),
              if (data.isLoading && groups.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: LinearProgressIndicator(),
                ),
              if (widget.view == CatalogView.reports && rows.isNotEmpty)
                ReportExportButton(
                  report: exportMapReport(
                    'تقرير الصلاحية • ${expiryFilterLabels[filter]}',
                    rows
                        .map(
                          (e) => {
                            'name': e.name,
                            'barcode': e.barcode,
                            'production': e.production == null
                                ? ''
                                : isoDay(e.production!),
                            'expiration': isoDay(e.expiration),
                            'supplier': e.batchNumber,
                            'notes': e.notes,
                            'details': e.details.entries
                                .map(
                                  (d) =>
                                      '${productDetailLabels[d.key] ?? d.key}: ${d.value}',
                                )
                                .join('\n'),
                          },
                        )
                        .toList(),
                  ),
                ),
              if (!data.isLoading && shown.isEmpty)
                const EmptyState(
                  'لا توجد منتجات مطابقة',
                  subtitle: 'أضف المنتج ودفعتَه الأولى مرة واحدة.',
                ),
              if (home)
                const Padding(
                  padding: EdgeInsets.only(top: 20, bottom: 12),
                  child: SectionHeading('منتجاتك'),
                ),
            ],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 110),
          sliver: SliverList.builder(
            itemCount:
                widget.view == CatalogView.reports ||
                    widget.view == CatalogView.alerts
                ? rows.length
                : shown.length,
            itemBuilder: (context, i) {
              if (widget.view == CatalogView.reports ||
                  widget.view == CatalogView.alerts) {
                final e = rows[i];
                return Card(
                  child: ListTile(
                    title: Text(e.name),
                    subtitle: Text(
                      '${isoDay(e.expiration)} • ${e.daysLeft(today) < 0 ? 'منتهية' : 'متبقي ${e.daysLeft(today)} يوم'}',
                    ),
                    onTap: () =>
                        _open(groups.firstWhere((g) => g.barcode == e.barcode)),
                  ),
                );
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: card(shown[i]),
              );
            },
          ),
        ),
      ],
    );
    return Scaffold(
      appBar: widget.offline
          ? StockAppBar(
              title: 'المنتجات',
              onBack: Navigator.canPop(context)
                  ? () => Navigator.pop(context)
                  : null,
            )
          : null,
      body: body,
      floatingActionButton:
          !home && widget.view == CatalogView.products && widget.canCreate
          ? FloatingActionButton.extended(
              onPressed: () => _add(),
              icon: const Icon(Icons.add),
              label: const Text('إضافة منتج'),
            )
          : null,
    );
  }
}

class CatalogProductPage extends ConsumerWidget {
  const CatalogProductPage({
    super.key,
    required this.scope,
    required this.barcode,
    required this.canAdd,
    required this.canEdit,
    this.offline = false,
  });
  final ExpiryScope scope;
  final String barcode;
  final bool canAdd, canEdit;
  final bool offline;
  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    CatalogGroup group, [
    ExpiryEntry? entry,
  ]) async {
    final result = await Navigator.push<ExpiryEntry>(
      context,
      MaterialPageRoute(
        builder: (_) => ExpiryEntryForm(
          entry: entry,
          catalogProduct: group.product,
          knownEntries: group.batches,
        ),
      ),
    );
    if (result == null || !context.mounted) return;
    try {
      await SaveExpiryEntry(ref.read(expiryRepositoryProvider))(scope, result);
      ref.read(catalogSyncProvider(scope).notifier).localChanged();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(e))));
      }
    }
  }

  Future<void> _archive(
    BuildContext context,
    WidgetRef ref,
    ExpiryEntry entry,
  ) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('أرشفة هذه الدفعة؟'),
        content: const Text(
          'تُستبعد من متابعة الصلاحية. تبقى الكميات وسجلات البيع محفوظة.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('أرشفة'),
          ),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    try {
      await ref.read(expiryRepositoryProvider).remove(scope, entry);
      ref.read(catalogSyncProvider(scope).notifier).localChanged();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(e))));
      }
    }
  }

  Future<void> _resolve(
    BuildContext context,
    WidgetRef ref,
    ExpiryEntry e,
  ) async {
    final choice = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('مراجعة تعديل من جهاز آخر'),
        content: const Text('اختر البيانات التي تريد الاحتفاظ بها.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('رجوع'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('نسخة المتجر'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('تعديلي'),
          ),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    try {
      await ref
          .read(expiryRepositoryProvider)
          .resolve(scope, e.id, keepLocal: choice);
      ref.read(catalogSyncProvider(scope).notifier).localChanged();
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(error))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(catalogGroupsProvider(scope));
    final group = value.value?.where((g) => g.barcode == barcode).firstOrNull;
    return Scaffold(
      appBar: StockAppBar(
        title: group?.name ?? 'المنتج',
        onBack: () => Navigator.pop(context),
      ),
      body: group == null
          ? Center(
              child: value.isLoading
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          value.hasError
                              ? errorMessage(value.error!)
                              : 'لا توجد دفعات ظاهرة لهذا المنتج',
                        ),
                        TextButton(
                          onPressed: () =>
                              ref.invalidate(catalogGroupsProvider(scope)),
                          child: const Text('تحديث'),
                        ),
                      ],
                    ),
            )
          : PageBody(
              children: [
                SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        group.name,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      SelectableText(
                        group.barcode,
                        textDirection: TextDirection.ltr,
                      ),
                      if (group.product.description.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(group.product.description),
                        ),
                      for (final d in group.details.entries.where(
                        (d) => d.value.isNotEmpty,
                      ))
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            '${productDetailLabels[d.key] ?? d.key}: ${d.value}',
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                if (!offline)
                  StockProductActions(
                    scope: scope,
                    productId: group.product.id,
                  ),
                if (canAdd && offline)
                  FilledButton.icon(
                    onPressed: () => _edit(context, ref, group),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة دفعة'),
                  ),
                const SizedBox(height: 18),
                const SectionHeading('دفعات المنتج'),
                if (group.batches.isEmpty)
                  const EmptyState('أضف أول دفعة بتاريخ انتهائها'),
                for (final e in group.batches)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'الانتهاء: ${isoDay(e.expiration)}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (e.production != null)
                            Text('الإنتاج: ${isoDay(e.production!)}'),
                          if (e.batchNumber.isNotEmpty)
                            Text('رقم الدفعة: ${e.batchNumber}'),
                          if (e.notes.isNotEmpty) Text(e.notes),
                          Text(
                            e.conflict
                                ? 'يوجد تعديل يحتاج مراجعة'
                                : e.pending
                                ? 'محفوظة على الجهاز • بانتظار المزامنة'
                                : e.daysLeft(storeDate()) < 0
                                ? 'منتهية الصلاحية'
                                : 'متبقي ${e.daysLeft(storeDate())} يومًا',
                          ),
                          if (e.quantity != null)
                            Text('الكمية الحالية: ${e.quantity}'),
                          if (e.quantity == null) ...[
                            const Text('كمية هذه الدفعة لم تُسجّل بعد'),
                            if (canAdd && !offline && !e.pending && !e.conflict)
                              OutlinedButton.icon(
                                onPressed: () => showDialog(
                                  context: context,
                                  builder: (_) => ReceiveTrackedBatchDialog(
                                    scope: scope,
                                    entry: e,
                                  ),
                                ),
                                icon: const Icon(Icons.inventory_outlined),
                                label: const Text('تسجيل كمية هذه الدفعة'),
                              ),
                          ],
                          Wrap(
                            spacing: 8,
                            children: [
                              if (e.conflict)
                                TextButton(
                                  onPressed: () => _resolve(context, ref, e),
                                  child: const Text('مراجعة التعديل'),
                                ),
                              if (canEdit)
                                TextButton.icon(
                                  onPressed: () =>
                                      _edit(context, ref, group, e),
                                  icon: const Icon(Icons.edit_outlined),
                                  label: const Text('تعديل الدفعة'),
                                ),
                              if (canEdit)
                                TextButton.icon(
                                  onPressed: () => _archive(context, ref, e),
                                  icon: const Icon(Icons.archive_outlined),
                                  label: const Text('أرشفة الدفعة'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
