import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/providers.dart';
import '../../../core/domain/store_clock.dart';
import '../../../core/domain/quantity.dart';
import '../../../core/widgets/workflow_steps.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/errors/app_error.dart';
import '../../catalog/domain/product.dart';
import '../domain/sales_repository.dart';
import 'cart_controller.dart';
import '../domain/scanned_sale.dart';
import 'multi_barcode_screen.dart';
import 'scan_review_screen.dart';
import '../../expiry/domain/expiry_entry.dart';
import '../../expiry/presentation/catalog_sync.dart';

class SalesScreen extends ConsumerStatefulWidget {
  const SalesScreen({super.key, this.startInReview = false});
  final bool startInReview;
  @override
  ConsumerState<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends ConsumerState<SalesScreen> {
  final search = TextEditingController();
  String query = '';
  bool scanning = false;
  late bool review;
  @override
  void initState() {
    super.initState();
    review = widget.startInReview;
  }

  @override
  void didUpdateWidget(covariant SalesScreen old) {
    super.didUpdateWidget(old);
    if (widget.startInReview && !old.startInReview) review = true;
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void message(Object error) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errorMessage(error))));
    }
  }

  Future<void> scan() async {
    if (scanning) return;
    setState(() => scanning = true);
    try {
      final products = await ref.read(productsProvider.future);
      if (!mounted) return;
      final codes = await Navigator.of(context, rootNavigator: true)
          .push<List<String>>(
            MaterialPageRoute(
              builder: (_) => MultiBarcodeScreen(products: products),
            ),
          );
      if (!mounted || codes == null || codes.isEmpty) return;
      final added = await Navigator.of(context, rootNavigator: true).push<bool>(
        MaterialPageRoute(builder: (_) => ScanReviewScreen(codes: codes)),
      );
      if (added == true && mounted) setState(() => review = true);
    } catch (e) {
      message(e);
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  Future<void> select(Product product, {CartLine? initial}) async {
    final added = await showDialog<bool>(
      context: context,
      builder: (_) => CartLineDialog(product: product, initial: initial),
    );
    if (added == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم تحديث سلة العميل'),
          duration: Duration(seconds: 1),
        ),
      );
    }
  }

  void changeQuantity(CartLine line, int delta) {
    try {
      final count = line.quantity + delta;
      if (count <= 0) {
        ref.read(cartProvider.notifier).remove(line.productId);
        return;
      }
      final batches = ref.read(batchesProvider).value;
      if (batches != null) {
        final available = batches
            .where(
              (b) =>
                  b.productId == line.productId &&
                  b.sellableAt(storeDate()) &&
                  (line.batchId == null || line.batchId == b.id),
            )
            .fold(0, (sum, b) => sum + b.remaining);
        validateSaleQuantity(count, available);
      }
      ref
          .read(cartProvider.notifier)
          .replace(
            CartLine(
              productId: line.productId,
              name: line.name,
              price: line.price,
              quantity: count,
              batchId: line.batchId,
            ),
          );
    } catch (e) {
      message(e);
    }
  }

  Future<void> clearCart() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إفراغ السلة؟'),
        content: const Text(
          'تُحذف أصناف الطلب الحالي قبل تأكيد البيع. لا تتغير كميات المخزون.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('إفراغ السلة'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      ref.read(cartProvider.notifier).clear();
      setState(() => review = false);
    }
  }

  Future<void> checkout() async {
    await runAction(context, ref, () async {
      final sold = ref.read(cartProvider).requireValue.lines;
      final receipt = await ref.read(cartProvider.notifier).checkout();
      if (!mounted) return;
      final m = ref.read(memberProvider).requireValue!;
      if (m.can('products.view')) {
        final scope = ExpiryScope(
          project: ref.read(configProvider).supabaseUrl,
          user: m.userId,
          store: m.storeId,
          name: ref.read(settingsProvider).value?.name ?? 'متجري',
        );
        unawaited(ref.read(catalogSyncProvider(scope).notifier).sync());
      }
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.check_circle_outline, size: 56),
          title: const Text('تم تأكيد البيع'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final l in sold)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('${l.name} × ${l.quantity}'),
                  ),
                const Divider(),
                const Text('رقم العملية'),
                SelectableText(
                  receipt,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('بيع جديد'),
            ),
          ],
        ),
      );
      if (mounted) {
        search.clear();
        setState(() {
          review = false;
          query = '';
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final busy = ref.watch(actionProvider).isLoading;
    final value = ref.watch(cartProvider);
    final cart = value.value;
    final products = ref.watch(productsProvider);
    final batches = ref.watch(batchesProvider).value;
    final settings = ref.watch(settingsProvider).value;
    const currency = 'YER';
    final inReview = review || cart?.pending != null;
    final mismatch =
        cart != null && cart.lines.any((l) => l.price.currency != currency);
    final locked = busy || cart?.pending != null;
    final found = (products.value ?? <Product>[])
        .where(
          (p) =>
              p.status == 'active' &&
              (query.isEmpty ||
                  '${p.name} ${p.barcode}'.toLowerCase().contains(
                    query.toLowerCase(),
                  )),
        )
        .take(60)
        .toList();
    Widget cartLine(CartLine line) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SurfaceCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    line.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'إزالة من السلة',
                  onPressed: locked
                      ? null
                      : () => ref
                            .read(cartProvider.notifier)
                            .remove(line.productId),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              line.price.currency == 'YER'
                  ? '${line.price.display} للوحدة'
                  : 'حدّث سعر الصنف قبل البيع',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: 'إنقاص الكمية',
                  onPressed: locked ? null : () => changeQuantity(line, -1),
                  icon: const Icon(Icons.remove),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    '${line.quantity}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'زيادة الكمية',
                  onPressed: locked ? null : () => changeQuantity(line, 1),
                  icon: const Icon(Icons.add),
                ),
                const Spacer(),
                Flexible(
                  child: Text(
                    line.total.currency == 'YER' ? line.total.display : '—',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            TextButton.icon(
              onPressed: locked
                  ? null
                  : () {
                      final p = products.value
                          ?.where((p) => p.id == line.productId)
                          .firstOrNull;
                      if (p != null) select(p, initial: line);
                    },
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: Text(
                line.batchId == null
                    ? 'تعديل العدد أو اختيار دفعة'
                    : 'تعديل العدد والدفعة المحددة',
              ),
            ),
          ],
        ),
      ),
    );
    if (settings != null &&
        (settings.currency != 'YER' || settings.currencyRevision == 0)) {
      return const PageBody(
        children: [
          InfoBanner(
            'يلزم تفعيل عملة المتجر اليمنية من مالك النظام قبل تسجيل مبيعات جديدة. بياناتك السابقة محفوظة.',
          ),
        ],
      );
    }
    return Scaffold(
      bottomNavigationBar: cart == null || cart.lines.isEmpty
          ? null
          : SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  border: Border(
                    top: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${cart.lines.length} أصناف · ${cart.units} قطع',
                          ),
                        ),
                        IconButton(
                          tooltip: 'إفراغ السلة',
                          onPressed: locked ? null : clearCart,
                          icon: const Icon(Icons.delete_outline, size: 20),
                        ),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              cart.total.currency == 'YER'
                                  ? cart.total.display
                                  : '—',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed:
                          busy || (inReview && mismatch && cart.pending == null)
                          ? null
                          : inReview
                          ? checkout
                          : () => setState(() => review = true),
                      icon: Icon(
                        inReview
                            ? Icons.check_circle_outline
                            : Icons.shopping_cart_checkout,
                      ),
                      label: Text(
                        busy
                            ? 'جارٍ التأكيد…'
                            : inReview
                            ? (cart.pending != null
                                  ? 'التحقق وإعادة التأكيد'
                                  : 'تأكيد البيع')
                            : 'مراجعة الطلب',
                      ),
                    ),
                  ],
                ),
              ),
            ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverList.list(
              children: [
                WorkflowSteps(review: inReview),
                const SizedBox(height: 18),
                if (inReview) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'راجع مشتريات العميل',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      if (cart?.pending == null)
                        TextButton.icon(
                          onPressed: () => setState(() => review = false),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('منتجات أخرى'),
                        ),
                    ],
                  ),
                  const Text('الخصم من المخزون يحدث بعد تأكيد البيع فقط.'),
                  const SizedBox(height: 14),
                  if (cart?.pending != null)
                    const InfoBanner(
                      'يوجد طلب محفوظ لم تتأكد نتيجته. تحقّق منه قبل إنشاء بيع آخر.',
                    ),
                  if (mismatch && cart.pending == null) ...[
                    const InfoBanner(
                      'السلة السابقة محفوظة. حدّث أسعارها اليمنية قبل البيع.',
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => runAction(
                              context,
                              ref,
                              () => ref
                                  .read(cartProvider.notifier)
                                  .refreshPrices(),
                              success: 'تم تحديث أسعار السلة',
                            ),
                      child: const Text('تحديث أسعار السلة'),
                    ),
                  ],
                ] else ...[
                  Text(
                    'أضف مشتريات العميل',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: scanning || locked ? null : scan,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text(
                      scanning
                          ? 'جارٍ تجهيز الماسح…'
                          : 'مسح الباركود بالكاميرا',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: search,
                    onChanged: (v) => setState(() => query = v.trim()),
                    decoration: InputDecoration(
                      hintText: 'أو ابحث عن المنتج بالاسم أو الباركود',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'مسح البحث',
                              onPressed: () {
                                search.clear();
                                setState(() => query = '');
                              },
                              icon: const Icon(Icons.close),
                            ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'اختر المنتج وحدد الكمية',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (products.isLoading && products.value == null)
                    const LinearProgressIndicator(),
                  if (products.hasError)
                    TextButton(
                      onPressed: () => ref.invalidate(productsProvider),
                      child: const Text('إعادة جلب المنتجات'),
                    ),
                ],
                if (value.hasError)
                  TextButton(
                    onPressed: () => ref.invalidate(cartProvider),
                    child: const Text('إعادة قراءة السلة'),
                  ),
              ],
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            sliver: SliverList.list(
              children: inReview
                  ? [
                      if (cart?.lines.isEmpty != false)
                        const EmptyState(
                          'السلة فارغة',
                          subtitle: 'ارجع لاختيار المنتجات أو امسح الباركود.',
                        ),
                      for (final line in cart?.lines ?? <CartLine>[])
                        cartLine(line),
                    ]
                  : [
                      if (!products.isLoading && found.isEmpty)
                        const EmptyState(
                          'لا توجد منتجات مطابقة',
                          subtitle: 'تحقق من الاسم أو الباركود.',
                        ),
                      for (final p in found)
                        (() {
                          final available = batches
                              ?.where(
                                (b) =>
                                    b.productId == p.id &&
                                    b.sellableAt(storeDate()),
                              )
                              .fold(0, (sum, b) => sum + b.remaining);
                          final ready = p.pricedFor(currency);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: SurfaceCard(
                              padding: const EdgeInsets.all(14),
                              onTap: locked || !ready || available == 0
                                  ? null
                                  : () => select(p),
                              child: Row(
                                children: [
                                  ProductThumb(url: p.imageUrl, size: 44),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          p.name,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium,
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          !ready
                                              ? 'المالك يحتاج تحديد السعر اليمني'
                                              : available == null
                                              ? 'جارٍ جلب الكمية'
                                              : available == 0
                                              ? 'نفد المخزون'
                                              : 'متوفر: $available',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        p.pricedFor('YER')
                                            ? p.price.display
                                            : 'السعر غير محدد',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall,
                                      ),
                                      Icon(
                                        !ready || available == 0
                                            ? Icons.info_outline
                                            : Icons.add_circle_outline,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        size: 22,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        })(),
                    ],
            ),
          ),
        ],
      ),
    );
  }
}

class CartLineDialog extends ConsumerStatefulWidget {
  const CartLineDialog({super.key, required this.product, this.initial});
  final Product product;
  final CartLine? initial;
  @override
  ConsumerState<CartLineDialog> createState() => _CartLineDialogState();
}

class _CartLineDialogState extends ConsumerState<CartLineDialog> {
  late final TextEditingController quantity;
  String? selected;
  final form = GlobalKey<FormState>();
  bool saving = false;
  @override
  void initState() {
    super.initState();
    quantity = TextEditingController(text: '${widget.initial?.quantity ?? 1}');
    selected = widget.initial?.batchId;
  }

  @override
  void dispose() {
    quantity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EditorDialog(
    title: widget.product.name,
    icon: Icons.shopping_bag_outlined,
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('رجوع'),
      ),
      FilledButton(
        onPressed: saving || !widget.product.pricedFor('YER')
            ? null
            : () async {
                if (!form.currentState!.validate()) return;
                setState(() => saving = true);
                try {
                  final member = ref.read(memberProvider).requireValue!;
                  final currency = await ref
                      .read(salesRepositoryProvider)
                      .currency(member.storeId);
                  if (!widget.product.pricedFor(currency)) {
                    throw StateError(
                      'المالك يحتاج تحديد السعر اليمني للصنف قبل البيع',
                    );
                  }
                  final batches = await ref.read(
                    productBatchesProvider(widget.product.id).future,
                  );
                  final available = batches
                      .where(
                        (b) =>
                            b.sellableAt(storeDate()) &&
                            (selected == null || b.id == selected),
                      )
                      .fold(0, (sum, b) => sum + b.remaining);
                  final cart = ref.read(cartProvider).requireValue;
                  final existing = cart.lines
                      .where((l) => l.productId == widget.product.id)
                      .firstOrNull;
                  final count = parseWholeQuantity(quantity.text)!;
                  validateSaleQuantity(
                    count +
                        (widget.initial == null
                            ? (existing?.quantity ?? 0)
                            : 0),
                    available,
                  );
                  final line = CartLine.product(
                    widget.product,
                    count,
                    selected,
                  );
                  if (widget.initial == null) {
                    ref.read(cartProvider.notifier).add(line);
                  } else {
                    ref.read(cartProvider.notifier).replace(line);
                  }
                  if (context.mounted) Navigator.pop(context, true);
                } catch (e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(errorMessage(e))));
                } finally {
                  if (mounted) setState(() => saving = false);
                }
              },
        child: Text(widget.initial == null ? 'إضافة للسلة' : 'حفظ التعديل'),
      ),
    ],
    child: SingleChildScrollView(
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.product.pricedFor('YER')
                  ? widget.product.price.display
                  : 'يلزم تحديد سعر البيع بالريال اليمني',
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: quantity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'الكمية'),
              validator: (v) => (parseWholeQuantity(v ?? '') ?? 0) > 0
                  ? null
                  : 'أدخل كمية صحيحة',
            ),
            const SizedBox(height: 16),
            AsyncPanel(
              value: ref.watch(productBatchesProvider(widget.product.id)),
              retry: () =>
                  ref.invalidate(productBatchesProvider(widget.product.id)),
              builder: (batches) {
                final available = batches
                    .where((b) => b.sellableAt(storeDate()))
                    .toList();
                if (available.isEmpty) {
                  return const Text('لا يوجد مخزون صالح للبيع');
                }
                return DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: selected ?? '',
                  decoration: const InputDecoration(
                    labelText: 'الدفعة الفعلية',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('الأقرب انتهاءً تلقائيًا'),
                    ),
                    ...available.map(
                      (b) => DropdownMenuItem(
                        value: b.id,
                        child: Text(
                          '${DateFormat('yyyy/MM/dd').format(b.expiration)} • ${b.remaining}',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (v) =>
                      setState(() => selected = v == '' ? null : v),
                );
              },
            ),
            const SizedBox(height: 12),
            const Text(
              'الباركود لا يحدد الصلاحية. اختر الدفعة المطابقة للعبوة عند الحاجة.',
            ),
          ],
        ),
      ),
    ),
  );
}
