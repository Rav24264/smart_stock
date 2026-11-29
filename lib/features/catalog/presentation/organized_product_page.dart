import '../../../core/widgets/stock_app_bar.dart';
import '../../records/presentation/delete_record.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/domain/store_clock.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../expiry/domain/expiry_entry.dart';
import '../../expiry/domain/expiry_repository.dart';
import '../../expiry/presentation/expiry_providers.dart';
import '../../expiry/presentation/catalog_sync.dart';
import '../../expiry/presentation/expiry_screen.dart';
import '../../sales/presentation/sales_screen.dart';
import 'product_detail_screen.dart';
import 'product_form_screen.dart';
import 'yemeni_price_dialog.dart';
import 'stock_product_actions.dart' show ReceiveTrackedBatchDialog;

class OrganizedProductPage extends ConsumerStatefulWidget {
  const OrganizedProductPage({
    super.key,
    required this.scope,
    required this.barcode,
    this.onOpenSale,
  });
  final ExpiryScope scope;
  final String barcode;
  final VoidCallback? onOpenSale;
  @override
  ConsumerState<OrganizedProductPage> createState() =>
      _OrganizedProductPageState();
}

class _OrganizedProductPageState extends ConsumerState<OrganizedProductPage> {
  bool information = false;
  Future<void> refresh() async {
    if (!mounted) return;
    invalidateStore(ref);
    await ref.read(catalogSyncProvider(widget.scope).notifier).sync();
  }

  Future<void> editBatch(ExpiryEntry entry) async {
    final changed = await Navigator.push<ExpiryEntry>(
      context,
      MaterialPageRoute(builder: (_) => ExpiryEntryForm(entry: entry)),
    );
    if (changed == null || !mounted) return;
    try {
      await SaveExpiryEntry(ref.read(expiryRepositoryProvider))(
        widget.scope,
        changed,
      );
      if (mounted) {
        ref.read(catalogSyncProvider(widget.scope).notifier).localChanged();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(e))));
      }
    }
  }

  Future<void> resolve(ExpiryEntry entry) async {
    final keep = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('مراجعة تعديل الدفعة'),
        content: const Text(
          'يوجد تعديل من جهاز آخر. اختر البيانات التي تريد الاحتفاظ بها.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('بيانات المتجر'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('تعديلي'),
          ),
        ],
      ),
    );
    if (keep == null || !mounted) return;
    try {
      await ref
          .read(expiryRepositoryProvider)
          .resolve(widget.scope, entry.id, keepLocal: keep);
      if (mounted) {
        ref.read(catalogSyncProvider(widget.scope).notifier).localChanged();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessage(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final member = ref.watch(memberProvider).requireValue!;
    final products = ref.watch(productsProvider);
    final product = products.value
        ?.where((p) => p.barcode == widget.barcode)
        .firstOrNull;
    final group = ref
        .watch(catalogGroupsProvider(widget.scope))
        .value
        ?.where((g) => g.barcode == widget.barcode)
        .firstOrNull;
    final actual = product == null
        ? null
        : ref.watch(productBatchesProvider(product.id)).value;
    final title = product?.name ?? group?.name ?? 'المنتج';
    final qty = actual
        ?.where((b) => b.sellableAt(storeDate()))
        .fold(0, (sum, b) => sum + b.remaining);
    final entries = <ExpiryEntry>[
      ...group?.batches.where((e) => e.origin != 'stock') ?? [],
    ];
    if (actual != null) {
      for (final b in actual.where((b) => b.remaining > 0)) {
        final cached = group?.batches.where((e) => e.id == b.id).firstOrNull;
        entries.add(
          ExpiryEntry(
            id: b.id,
            barcode: widget.barcode,
            name: title,
            expiration: b.expiration,
            production: b.production,
            batchNumber: b.supplier ?? '',
            notes: b.notes,
            details: product?.details ?? {},
            origin: 'stock',
            productId: product?.id,
            quantity: b.remaining,
            version: cached?.version ?? 0,
            pending: cached?.pending ?? false,
            conflict: cached?.conflict ?? false,
          ),
        );
      }
    } else {
      entries.addAll(group?.batches.where((e) => e.origin == 'stock') ?? []);
    }
    entries.sort((a, b) => a.expiration.compareTo(b.expiration));
    const target = 'YER';
    final ready =
        product?.pricedFor(target) == true && product?.status == 'active';
    return Scaffold(
      appBar: StockAppBar(
        title: title,
        onBack: () => Navigator.pop(context),
        actions: [
          if (product != null && member.can('products.edit'))
            PopupMenuButton<String>(
              tooltip: 'خيارات المنتج',
              onSelected: (value) async {
                if (value == 'delete') {
                  final ok = await deleteRecord(
                    context,
                    ref,
                    kind: 'product',
                    id: product.id,
                    title: product.name,
                    restore: product.status == 'archived',
                  );
                  if (ok && context.mounted) Navigator.pop(context);
                  return;
                }
                if (value == 'edit') {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ProductFormScreen(product: product),
                    ),
                  );
                } else {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ProductDetailScreen(id: product.id),
                    ),
                  );
                }
                if (mounted) await refresh();
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    leading: Icon(Icons.delete_outline),
                    title: Text(
                      product.status == 'archived'
                          ? 'استعادة المنتج'
                          : 'حذف المنتج',
                    ),
                  ),
                ),
                PopupMenuItem(
                  value: 'edit',
                  child: Text('تعديل بيانات المنتج'),
                ),
                PopupMenuItem(
                  value: 'advanced',
                  child: Text('حركات المخزون والأرشفة'),
                ),
              ],
            ),
        ],
      ),
      body: PageBody(
        children: [
          SurfaceCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ProductThumb(url: product?.imageUrl, size: 64),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            widget.barcode,
                            textDirection: TextDirection.ltr,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('سعر البيع'),
                          Text(
                            product?.pricedFor('YER') == true
                                ? product!.price.display
                                : 'لم يُحدد بعد',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('متوفر للبيع'),
                          Text(
                            qty == null ? 'قيد التحديث' : '$qty وحدة',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (product != null && !ready && target == 'YER') ...[
                  const SizedBox(height: 12),
                  const Text(
                    'المالك يحتاج تحديد السعر اليمني قبل البيع. البيانات السابقة محفوظة.',
                  ),
                  if (member.can('products.edit'))
                    TextButton(
                      onPressed: () async {
                        await showDialog(
                          context: context,
                          builder: (_) => YemeniPriceDialog(product: product),
                        );
                        if (mounted) await refresh();
                      },
                      child: const Text('تحديد السعر بالريال اليمني'),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (member.can('sales.create'))
                FilledButton.icon(
                  onPressed: product == null || !ready || (qty ?? 0) == 0
                      ? null
                      : () async {
                          final added = await showDialog<bool>(
                            context: context,
                            builder: (_) => CartLineDialog(product: product),
                          );
                          if (added == true && context.mounted) {
                            Navigator.pop(context);
                            widget.onOpenSale?.call();
                          }
                        },
                  icon: const Icon(Icons.add_shopping_cart_outlined),
                  label: const Text('إضافة إلى سلة البيع'),
                ),
              if (member.can('batches.add'))
                OutlinedButton.icon(
                  onPressed: product == null
                      ? null
                      : () async {
                          await showDialog(
                            context: context,
                            builder: (_) => BatchDialog(product: product),
                          );
                          if (mounted) await refresh();
                        },
                  icon: const Icon(Icons.add_box_outlined),
                  label: const Text('استلام دفعة'),
                ),
            ],
          ),
          const SizedBox(height: 22),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(
                value: false,
                label: Text('الدفعات (${entries.length})'),
              ),
              const ButtonSegment(value: true, label: Text('معلومات الصنف')),
            ],
            selected: {information},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => information = v.first),
          ),
          const SizedBox(height: 16),
          if (information) ...[
            if (product?.description.isNotEmpty == true)
              SurfaceCard(child: Text(product!.description)),
            for (final d
                in (product?.details ?? group?.details ?? <String, String>{})
                    .entries
                    .where((e) => e.value.isNotEmpty))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SurfaceCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        productDetailLabels[d.key] ?? d.key,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 5),
                      Text(d.value),
                    ],
                  ),
                ),
              ),
            if (member.owner && product?.cost?.currency == 'YER')
              Text('تكلفة الشراء: ${product!.cost!.display}'),
            if (product?.details.isEmpty != false &&
                product?.description.isEmpty != false)
              const EmptyState('لا توجد معلومات إضافية للصنف'),
          ] else ...[
            if (entries.isEmpty)
              const EmptyState(
                'لا توجد دفعات متبقية',
                subtitle: 'استلم دفعة جديدة لإضافة الكمية وتاريخ صلاحيتها.',
              ),
            for (final e in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SurfaceCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'الانتهاء: ${isoDay(e.expiration)}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          if (member.can('products.edit') ||
                              member.can('waste.manage') ||
                              member.can('inventory.adjust'))
                            PopupMenuButton<String>(
                              tooltip: 'خيارات الدفعة',
                              onSelected: (v) async {
                                if (v == 'delete') {
                                  if (e.origin == 'stock') {
                                    await deleteRecord(
                                      context,
                                      ref,
                                      kind: 'batch',
                                      id: e.id,
                                      title: 'الدفعة',
                                      detail:
                                          'سيُحذف المتبقي ${e.quantity ?? 0} وحدة بحركة فاقد مسجلة. تبقى المبيعات السابقة محفوظة.',
                                    );
                                  } else {
                                    final yes = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: const Text('حذف الدفعة؟'),
                                        content: const Text(
                                          'تُزال من قائمة الصلاحية مع حفظ سجلها.',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, false),
                                            child: const Text('رجوع'),
                                          ),
                                          FilledButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, true),
                                            child: const Text('حذف'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (yes == true) {
                                      if (!context.mounted) return;
                                      final ok = await runAction(
                                        context,
                                        ref,
                                        () => ref
                                            .read(expiryRepositoryProvider)
                                            .remove(widget.scope, e),
                                        success: 'حُذفت الدفعة',
                                      );
                                      if (!ok) return;
                                      if (mounted) {
                                        ref
                                            .read(
                                              catalogSyncProvider(widget.scope)
                                                  .notifier,
                                            )
                                            .localChanged();
                                      }
                                    }
                                  }
                                  if (mounted) await refresh();
                                  return;
                                }
                                if (v == 'edit') {
                                  await editBatch(e);
                                } else {
                                  final b = actual
                                      ?.where((b) => b.id == e.id)
                                      .firstOrNull;
                                  if (b != null && mounted) {
                                    await showDialog(
                                      context: context,
                                      builder: (_) =>
                                          AdjustmentDialog(batch: b),
                                    );
                                    if (mounted) await refresh();
                                  }
                                }
                              },
                              itemBuilder: (_) => [
                                if ((e.origin == 'stock' &&
                                        member.can('inventory.adjust')) ||
                                    (e.origin != 'stock' &&
                                        member.can('products.edit')))
                                  const PopupMenuItem(
                                    value: 'delete',
                                    child: ListTile(
                                      leading: Icon(Icons.delete_outline),
                                      title: Text('حذف الدفعة'),
                                    ),
                                  ),
                                if (member.can('products.edit') &&
                                    e.version > 0)
                                  const PopupMenuItem(
                                    value: 'edit',
                                    child: Text('تعديل الدفعة'),
                                  ),
                                if (e.origin == 'stock' &&
                                    (member.can('waste.manage') ||
                                        member.can('inventory.adjust')))
                                  const PopupMenuItem(
                                    value: 'adjust',
                                    child: Text('تسجيل تالف أو تصحيح'),
                                  ),
                              ],
                            ),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              e.quantity == null
                                  ? 'الكمية غير مسجّلة'
                                  : 'المتبقي: ${e.quantity} وحدة',
                            ),
                          ),
                          StatusBadge(
                            e.daysLeft(storeDate()) < 0
                                ? 'منتهية'
                                : e.daysLeft(storeDate()) <= 7
                                ? 'قريبة الانتهاء'
                                : 'صالحة',
                            icon: Icons.event_outlined,
                          ),
                        ],
                      ),
                      if (e.pending)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text('محفوظة على الجهاز · بانتظار المزامنة'),
                        ),
                      if (e.conflict)
                        TextButton(
                          onPressed: () => resolve(e),
                          child: const Text('مراجعة التعديل'),
                        ),
                      if (e.quantity == null &&
                          member.can('batches.add') &&
                          !e.pending &&
                          !e.conflict)
                        OutlinedButton(
                          onPressed: () => showDialog(
                            context: context,
                            builder: (_) => ReceiveTrackedBatchDialog(
                              scope: widget.scope,
                              entry: e,
                            ),
                          ),
                          child: const Text('تسجيل كمية هذه الدفعة'),
                        ),
                      if (e.notes.isNotEmpty ||
                          e.production != null ||
                          e.batchNumber.isNotEmpty)
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: const Text('تفاصيل الدفعة'),
                          children: [
                            if (e.production != null)
                              ListTile(
                                title: Text(
                                  'الإنتاج: ${isoDay(e.production!)}',
                                ),
                              ),
                            if (e.batchNumber.isNotEmpty)
                              ListTile(
                                title: Text('رقم الدفعة: ${e.batchNumber}'),
                              ),
                            if (e.notes.isNotEmpty)
                              ListTile(title: Text(e.notes)),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
          ],
          if (products.hasError)
            TextButton(
              onPressed: () => ref.invalidate(productsProvider),
              child: const Text('إعادة تحديث بيانات المنتج'),
            ),
        ],
      ),
    );
  }
}
