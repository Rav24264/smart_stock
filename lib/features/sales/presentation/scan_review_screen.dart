import '../../../core/widgets/stock_app_bar.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/domain/store_clock.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/domain/quantity.dart';
import '../domain/scanned_sale.dart';
import '../domain/sales_repository.dart';
import 'cart_controller.dart';

class ScanReviewScreen extends ConsumerStatefulWidget {
  const ScanReviewScreen({super.key, required this.codes});
  final List<String> codes;
  @override
  ConsumerState<ScanReviewScreen> createState() => _ScanReviewScreenState();
}

class _ScanReviewScreenState extends ConsumerState<ScanReviewScreen> {
  final controllers = <String, TextEditingController>{};
  final excluded = <String>{};
  bool busy = false;
  String? error;
  List<ScannedProduct>? rows;
  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  Future<void> load() async {
    setState(() => busy = true);
    try {
      ref.invalidate(batchesProvider);
      final products = await ref.read(productsProvider.future);
      final batches = await ref.read(batchesProvider.future);
      await ref.read(batchesProvider.notifier).revalidated;
      final current = await ref.read(cartProvider.future);
      final currency = await ref
          .read(salesRepositoryProvider)
          .currency(ref.read(memberProvider).requireValue!.storeId);
      if (!mounted) return;
      final resolved = resolveScannedProducts(
        widget.codes,
        products,
        ref.read(batchesProvider).value ?? batches,
        current.lines,
        storeDate(),
        currency: currency,
      );
      for (final row in resolved) {
        controllers.putIfAbsent(
          row.code,
          () => TextEditingController(text: '1'),
        );
      }
      setState(() {
        rows = resolved;
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = errorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    for (final c in controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void add() {
    try {
      final current = ref.read(cartProvider).requireValue;
      if (current.pending != null) throw StateError('أكمل البيع المعلّق أولًا');
      final additions = <CartLine>[];
      for (final row in rows ?? <ScannedProduct>[]) {
        if (!row.selectable || excluded.contains(row.code)) continue;
        final quantity = parseWholeQuantity(controllers[row.code]!.text) ?? 0;
        final existing = current.lines
            .where((l) => l.productId == row.product!.id)
            .firstOrNull;
        if (existing?.batchId != row.existing?.batchId) {
          throw StateError('تغيّرت الدفعة المختارة. حدّث المراجعة.');
        }
        validateSaleQuantity(
          quantity,
          row.available - (existing?.quantity ?? 0),
        );
        additions.add(
          CartLine.product(row.product!, quantity, existing?.batchId),
        );
      }
      if (additions.isEmpty) throw StateError('لا توجد أصناف صالحة لإضافتها');
      ref.read(cartProvider.notifier).addMany(additions);
      Navigator.pop(context, true);
    } catch (e) {
      setState(() => error = errorMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: StockAppBar(
      title: 'كميات المنتجات',
      onBack: () => Navigator.pop(context),
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton.icon(
          onPressed: busy || rows == null ? null : add,
          icon: const Icon(Icons.add_shopping_cart),
          label: const Text('متابعة إلى السلة'),
        ),
      ),
    ),
    body: PageBody(
      children: [
        const InfoBanner(
          'حدد كمية كل صنف؛ مثل 5 حليب و5 عصير و1 جبن. ستراجع الطلب قبل تأكيده.',
        ),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (rows == null && !busy)
          TextButton(onPressed: load, child: const Text('إعادة المحاولة')),
        for (final row in rows ?? <ScannedProduct>[])
          if (!excluded.contains(row.code))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            row.product?.name ??
                                'باركود غير مسجّل: ${row.code}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          tooltip: 'استبعاد الصنف',
                          onPressed: () =>
                              setState(() => excluded.add(row.code)),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    if (row.selectable) ...[
                      Text(
                        'المتوفر للبيع: ${row.available}${row.existing == null ? '' : ' • في السلة: ${row.existing!.quantity}'}',
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: controllers[row.code],
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'الكمية المراد إضافتها',
                        ),
                      ),
                    ] else
                      Text(
                        row.product == null
                            ? 'لم يُضف: الباركود غير مسجّل'
                            : row.product!.status != 'active'
                            ? 'لم يُضف: المنتج مؤرشف'
                            : !row.product!.pricedFor(row.currency)
                            ? 'يحتاج تحديد السعر اليمني من المالك'
                            : 'لم يُضف: لا يوجد مخزون صالح للبيع. سجّل الكمية أولًا.',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
            ),
      ],
    ),
  );
}
