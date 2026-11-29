import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/domain/store_clock.dart';
import '../../../core/domain/quantity.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../domain/tracked_stock_repository.dart';
import '../../expiry/domain/expiry_entry.dart';
import '../../expiry/presentation/catalog_sync.dart';
import '../../sales/presentation/sales_screen.dart';
import 'product_form_screen.dart';
import 'product_detail_screen.dart';

class StockProductActions extends ConsumerWidget {
  const StockProductActions({
    super.key,
    required this.scope,
    required this.productId,
  });
  final ExpiryScope scope;
  final String productId;
  Future<void> refresh(WidgetRef ref) async {
    invalidateStore(ref);
    await ref.read(catalogSyncProvider(scope).notifier).sync();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncPanel(
    value: ref.watch(productsProvider),
    retry: () => ref.invalidate(productsProvider),
    builder: (products) {
      final product = products.where((p) => p.id == productId).firstOrNull;
      if (product == null) {
        return const InfoBanner(
          'الصنف غير متاح في المخزون بعد. أكمل المزامنة أولًا.',
        );
      }
      final member = ref.watch(memberProvider).requireValue!;
      return SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ProductThumb(url: product.imageUrl, size: 52),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    product.pricedFor('YER')
                        ? 'سعر الوحدة: ${product.price.display}'
                        : 'السعر اليمني غير محدد',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            AsyncPanel(
              value: ref.watch(productBatchesProvider(productId)),
              retry: () => ref.invalidate(productBatchesProvider(productId)),
              builder: (batches) => Text(
                'المخزون الصالح للبيع: ${batches.where((b) => b.sellableAt(storeDate())).fold(0, (sum, b) => sum + b.remaining)} وحدة',
              ),
            ),
            const SizedBox(height: 12),
            if (member.can('batches.add'))
              FilledButton.icon(
                onPressed: () async {
                  await showDialog(
                    context: context,
                    builder: (_) => BatchDialog(product: product),
                  );
                  if (context.mounted) await refresh(ref);
                },
                icon: const Icon(Icons.add_box_outlined),
                label: const Text('استلام دفعة بكمية'),
              ),
            if (member.can('sales.create'))
              OutlinedButton.icon(
                onPressed: () async {
                  final added = await showDialog<bool>(
                    context: context,
                    builder: (_) => CartLineDialog(product: product),
                  );
                  if (added == true && context.mounted) context.go('/sales');
                },
                icon: const Icon(Icons.add_shopping_cart),
                label: const Text('إضافة إلى سلة البيع'),
              ),
            if (member.can('products.edit'))
              TextButton.icon(
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ProductFormScreen(product: product),
                    ),
                  );
                  if (context.mounted) await refresh(ref);
                },
                icon: const Icon(Icons.edit_outlined),
                label: const Text('تعديل السعر وبيانات المنتج'),
              ),
            TextButton.icon(
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ProductDetailScreen(id: productId),
                  ),
                );
                if (context.mounted) await refresh(ref);
              },
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('تفاصيل المخزون والتالف والأرشفة'),
            ),
          ],
        ),
      );
    },
  );
}

class ReceiveTrackedBatchDialog extends ConsumerStatefulWidget {
  const ReceiveTrackedBatchDialog({
    super.key,
    required this.scope,
    required this.entry,
  });
  final ExpiryScope scope;
  final ExpiryEntry entry;
  @override
  ConsumerState<ReceiveTrackedBatchDialog> createState() =>
      _ReceiveTrackedBatchDialogState();
}

class _ReceiveTrackedBatchDialogState
    extends ConsumerState<ReceiveTrackedBatchDialog> {
  final quantity = TextEditingController();
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    quantity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EditorDialog(
    title: 'تسجيل كمية الدفعة الحالية',
    icon: Icons.inventory_outlined,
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
                final ok = await runAction(
                  context,
                  ref,
                  () =>
                      ReceiveTrackedStock(
                            ref.read(trackedStockRepositoryProvider),
                          )(
                            widget.scope.store,
                            widget.entry.id,
                            widget.entry.version,
                            parseWholeQuantity(quantity.text)!,
                          )
                          .then((_) {}),
                  success: 'تم تسجيل الكمية في المخزون',
                );
                if (ok && context.mounted) {
                  invalidateStore(ref);
                  ref
                      .read(catalogSyncProvider(widget.scope).notifier)
                      .localChanged();
                  Navigator.pop(context, true);
                }
              },
        child: const Text('تسجيل الكمية'),
      ),
    ],
    child: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${widget.entry.name} • انتهاء ${isoDay(widget.entry.expiration)}',
          ),
          const SizedBox(height: 12),
          const Text(
            'أدخل العدد الموجود فعليًا في هذه الدفعة. سيُخصم منه عند البيع.',
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: quantity,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'الكمية الحالية'),
            validator: (v) {
              final n = parseWholeQuantity(v ?? '');
              return n == null || n <= 0 || n > 2147483647
                  ? 'أدخل عددًا صحيحًا أكبر من صفر'
                  : null;
            },
          ),
        ],
      ),
    ),
  );
}
