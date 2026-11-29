import 'package:go_router/go_router.dart';

import '../../../core/widgets/stock_app_bar.dart';
import '../../records/presentation/delete_record.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/providers.dart';
import '../../../core/domain/store_clock.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/theme/stock_theme.dart';
import '../domain/catalog_repository.dart';
import '../domain/product.dart';
import '../../expiry/domain/expiry_entry.dart' show productDetailLabels;
import 'product_form_screen.dart';

class ProductDetailScreen extends ConsumerWidget {
  const ProductDetailScreen({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncPanel(
    value: ref.watch(productsProvider),
    retry: () => ref.invalidate(productsProvider),
    builder: (products) {
      final matches = products.where((p) => p.id == id);
      if (matches.isEmpty) return const EmptyState('المنتج غير موجود');
      final p = matches.first;
      final m = ref.watch(memberProvider).requireValue!;
      return Scaffold(
        appBar: StockAppBar(
          title: p.name,
          onBack: () {
            if (Navigator.canPop(context)) {
              Navigator.pop(context);
            } else {
              context.go('/products');
            }
          },
          actions: [
            if (m.can('products.edit'))
              IconButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ProductFormScreen(product: p),
                  ),
                ),
                icon: const Icon(Icons.edit_outlined),
              ),
          ],
        ),
        body: PageBody(
          children: [
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ProductThumb(url: p.imageUrl, size: 86),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.name,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              p.category.isEmpty ? 'دون تصنيف' : p.category,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              p.pricedFor('YER')
                                  ? p.price.display
                                  : 'السعر اليمني غير محدد',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const Divider(height: 1),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      StatusBadge(
                        p.status == 'active' ? 'منتج نشط' : 'مؤرشف',
                        icon: p.status == 'active'
                            ? Icons.check_circle_outline
                            : Icons.archive_outlined,
                      ),
                      StatusBadge(
                        'حد التنبيه: ${p.minimumStock}',
                        color: StockColors.amber,
                        icon: Icons.notifications_none_rounded,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SelectableText(
                    p.barcode,
                    textDirection: Directionality.of(context),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (p.cost?.currency == 'YER') ...[
                    const SizedBox(height: 8),
                    Text(
                      'تكلفة الشراء: ${p.cost!.display}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                  if (p.description.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(p.description),
                  ],
                  for (final d in p.details.entries.where(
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
            const SizedBox(height: 20),
            if (m.can('batches.add') && p.status == 'active')
              FilledButton.icon(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => BatchDialog(product: p),
                ),
                icon: const Icon(Icons.add_box_outlined),
                label: const Text('استلام دفعة جديدة'),
              ),
            const SizedBox(height: 16),
            const SectionHeading(
              'دفعات المخزون',
              subtitle: 'تابع كل دفعة وكميتها وتاريخ انتهائها',
            ),
            AsyncPanel(
              value: ref.watch(productBatchesProvider(id)),
              retry: () => ref.invalidate(productBatchesProvider(id)),
              builder: (batches) => batches.isEmpty
                  ? const EmptyState(
                      'لم تُستلم دفعات لهذا المنتج',
                      subtitle: 'استلم دفعة جديدة وأضف كميتها وتاريخ صلاحيتها.',
                      icon: Icons.layers_outlined,
                    )
                  : Column(
                      children: batches.map((b) {
                        final expired = b.expiredAt(storeDate());
                        final near =
                            !expired &&
                            b.expiration.difference(storeDate()).inDays <= 30;
                        final color = expired
                            ? StockColors.red
                            : near
                            ? StockColors.amber
                            : Theme.of(context).colorScheme.primary;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: SurfaceCard(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    IconTile(
                                      Icons.event_outlined,
                                      size: 40,
                                      color: color,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            DateFormat('yyyy/MM/dd')
                                                .format(b.expiration),
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium,
                                          ),
                                          Text(
                                            'تاريخ انتهاء الصلاحية',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (m.can('inventory.adjust') ||
                                        m.can('waste.manage'))
                                      IconButton(
                                        tooltip: 'تسجيل حركة',
                                        onPressed: () => showDialog(
                                          context: context,
                                          builder: (_) =>
                                              AdjustmentDialog(batch: b),
                                        ),
                                        icon: const Icon(
                                          Icons.edit_note_rounded,
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    Text(
                                      'المتبقي ${b.remaining} من ${b.received}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall,
                                    ),
                                    StatusBadge(
                                      b.remaining == 0
                                          ? 'نفدت الدفعة'
                                          : expired
                                          ? 'منتهية الصلاحية'
                                          : near
                                          ? 'قريبة الانتهاء'
                                          : 'صلاحية سارية',
                                      color: color,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: LinearProgressIndicator(
                                    value: b.received == 0
                                        ? 0
                                        : (b.remaining / b.received).clamp(
                                            0.0,
                                            1.0,
                                          ),
                                    minHeight: 5,
                                    color: color,
                                    backgroundColor: color.withValues(
                                      alpha: .1,
                                    ),
                                  ),
                                ),
                                if (b.production != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 10),
                                    child: Text(
                                      'تاريخ الإنتاج: ${DateFormat('yyyy/MM/dd').format(b.production!)}',
                                    ),
                                  ),
                                if (b.notes.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Text(b.notes),
                                  ),
                                if (b.supplier != null &&
                                    b.supplier!.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    'دفعة المورد: ${b.supplier}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
            ),
            if (m.can('products.edit'))
              TextButton.icon(
                onPressed: () async {
                  final ok = await deleteRecord(
                    context,
                    ref,
                    kind: 'product',
                    id: p.id,
                    title: p.name,
                    restore: p.status == 'archived',
                  );
                  if (ok && context.mounted) Navigator.pop(context);
                },
                icon: Icon(
                  p.status == 'archived' ? Icons.restore : Icons.delete_outline,
                ),
                label: Text(
                  p.status == 'archived' ? 'استعادة المنتج' : 'حذف المنتج',
                ),
              ),
          ],
        ),
      );
    },
  );
}

class BatchDialog extends ConsumerStatefulWidget {
  const BatchDialog({super.key, required this.product});
  final Product product;
  @override
  ConsumerState<BatchDialog> createState() => _BatchDialogState();
}

class _BatchDialogState extends ConsumerState<BatchDialog> {
  final form = GlobalKey<FormState>();
  final quantity = TextEditingController(), supplier = TextEditingController();
  final notes = TextEditingController();
  DateTime? production;
  DateTime? expiration;
  @override
  void dispose() {
    quantity.dispose();
    supplier.dispose();
    notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EditorDialog(
    title: 'استلام دفعة',
    icon: Icons.add_box_outlined,
    actions: [
      TextButton(
        onPressed: ref.watch(actionProvider).isLoading
            ? null
            : () => Navigator.pop(context),
        child: const Text('رجوع'),
      ),
      FilledButton(
        onPressed: ref.watch(actionProvider).isLoading
            ? null
            : () async {
                if (!form.currentState!.validate()) return;
                if (expiration == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('اختر تاريخ الانتهاء')),
                  );
                  return;
                }
                final ok = await runAction(
                  context,
                  ref,
                  () => AddBatch(ref.read(catalogRepositoryProvider))(
                    ref.read(memberProvider).requireValue!.storeId,
                    widget.product.id,
                    int.parse(quantity.text),
                    expiration!,
                    supplier.text,
                    production: production,
                    notes: notes.text,
                  ),
                  success: 'تم استلام الدفعة',
                );
                if (ok && context.mounted) {
                  invalidateStore(ref);
                  Navigator.pop(context);
                }
              },
        child: const Text('حفظ'),
      ),
    ],
    child: SingleChildScrollView(
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.product.name),
            OutlinedButton.icon(
              onPressed: () async {
                final date = await showDatePicker(
                  context: context,
                  initialDate: production ?? storeDate(),
                  firstDate: DateTime(1990),
                  lastDate: DateTime(2100),
                );
                if (date != null) setState(() => production = date);
              },
              icon: const Icon(Icons.factory_outlined),
              label: Text(
                production == null
                    ? 'تاريخ الإنتاج (اختياري)'
                    : DateFormat('yyyy/MM/dd').format(production!),
              ),
            ),
            if (production != null)
              TextButton(
                onPressed: () => setState(() => production = null),
                child: const Text('مسح تاريخ الإنتاج'),
              ),
            TextFormField(
              controller: quantity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'الكمية المستلمة'),
              validator: (v) =>
                  (int.tryParse(v ?? '') ?? 0) > 0 ? null : 'أدخل كمية صحيحة',
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () async {
                final today = storeDate();
                final date = await showDatePicker(
                  context: context,
                  initialDate:
                      expiration ?? today.add(const Duration(days: 30)),
                  firstDate: today,
                  lastDate: today.add(const Duration(days: 3650)),
                );
                if (date != null) setState(() => expiration = date);
              },
              icon: const Icon(Icons.calendar_month),
              label: Text(
                expiration == null
                    ? 'اختر تاريخ الانتهاء'
                    : DateFormat('yyyy/MM/dd').format(expiration!),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: supplier,
              decoration: const InputDecoration(
                labelText: 'رقم دفعة المورد (اختياري)',
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: notes,
              maxLines: 3,
              maxLength: 4000,
              decoration: const InputDecoration(
                labelText: 'ملاحظات الدفعة (اختياري)',
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class AdjustmentDialog extends ConsumerStatefulWidget {
  const AdjustmentDialog({super.key, required this.batch});
  final Batch batch;
  @override
  ConsumerState<AdjustmentDialog> createState() => _AdjustmentDialogState();
}

class _AdjustmentDialogState extends ConsumerState<AdjustmentDialog> {
  final form = GlobalKey<FormState>();
  final quantity = TextEditingController(), reason = TextEditingController();
  String? kind;
  @override
  void dispose() {
    quantity.dispose();
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(memberProvider).requireValue!;
    final options = <String, String>{
      if (m.can('waste.manage')) ...{
        'damaged': 'تالف',
        'expired': 'منتهي الصلاحية',
        'loss': 'فاقد',
      },
      if (m.can('inventory.adjust')) 'correction': 'تصحيح (+ أو -)',
    };
    kind ??= options.keys.first;
    return EditorDialog(
      title: 'تسجيل حركة مخزون',
      icon: Icons.swap_vert_rounded,
      actions: [
        TextButton(
          onPressed: ref.watch(actionProvider).isLoading
              ? null
              : () => Navigator.pop(context),
          child: const Text('رجوع'),
        ),
        FilledButton(
          onPressed: ref.watch(actionProvider).isLoading
              ? null
              : () async {
                  if (!form.currentState!.validate()) return;
                  final number = int.parse(quantity.text);
                  final ok = await runAction(
                    context,
                    ref,
                    () => ref
                        .read(catalogRepositoryProvider)
                        .adjust(
                          m.storeId,
                          widget.batch.id,
                          kind == 'correction' ? number : -number,
                          kind!,
                          reason.text,
                        ),
                    success: 'تم تسجيل الحركة',
                  );
                  if (ok && context.mounted) {
                    invalidateStore(ref);
                    Navigator.pop(context);
                  }
                },
          child: const Text('تأكيد'),
        ),
      ],
      child: SingleChildScrollView(
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${widget.batch.productName} • المتبقي ${widget.batch.remaining}',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: kind,
                items: options.entries
                    .map(
                      (e) =>
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                    )
                    .toList(),
                onChanged: (v) => setState(() => kind = v),
                decoration: const InputDecoration(labelText: 'نوع الحركة'),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: quantity,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                ),
                decoration: InputDecoration(
                  labelText: kind == 'correction'
                      ? 'التغيير: موجب للإضافة، سالب للخصم'
                      : 'الكمية المراد خصمها',
                ),
                validator: (v) {
                  final n = int.tryParse(v ?? '');
                  return n == null || n == 0 || (kind != 'correction' && n < 0)
                      ? 'أدخل كمية صحيحة'
                      : null;
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: reason,
                decoration: const InputDecoration(labelText: 'سبب الحركة'),
                validator: (v) =>
                    (v?.trim().length ?? 0) >= 3 ? null : 'اكتب سببًا واضحًا',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
