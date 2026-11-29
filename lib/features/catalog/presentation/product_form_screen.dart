import 'package:go_router/go_router.dart';

import '../../../core/widgets/stock_app_bar.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/domain/money.dart';
import '../../../core/domain/quantity.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/widgets/barcode_screen.dart';
import '../domain/product.dart';

class ProductFormScreen extends ConsumerStatefulWidget {
  const ProductFormScreen({super.key, this.product});
  final Product? product;
  @override
  ConsumerState<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends ConsumerState<ProductFormScreen> {
  final form = GlobalKey<FormState>();
  late final TextEditingController name, barcode, price, minimum;
  bool currencyReady = false;
  String? currency, error;
  @override
  void initState() {
    super.initState();
    final p = widget.product;
    name = TextEditingController(text: p?.name);
    barcode = TextEditingController(text: p?.barcode);
    price = TextEditingController();
    minimum = TextEditingController(text: '${p?.minimumStock ?? 5}');
    Future.microtask(loadCurrency);
  }

  Future<void> loadCurrency() async {
    try {
      final s = await ref.read(settingsProvider.future);
      if (!mounted) return;
      setState(() {
        currency = 'YER';
        currencyReady = s.currency == 'YER' && s.currencyRevision > 0;
        price.text = widget.product?.pricedFor('YER') == true
            ? widget.product!.price.decimal
            : '';
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = errorMessage(e));
    }
  }

  @override
  void dispose() {
    for (final c in [name, barcode, price, minimum]) {
      c.dispose();
    }
    super.dispose();
  }

  String? validatePrice(String? value) {
    if (value?.trim().isEmpty == true && widget.product != null) return null;
    try {
      Money.parse(value ?? '', currency: currency ?? 'SAR');
      return null;
    } catch (_) {
      return 'أدخل سعرًا صحيحًا';
    }
  }

  Future<void> save() async {
    if (currency == null || !currencyReady || !form.currentState!.validate()) {
      return;
    }
    final m = ref.read(memberProvider).value;
    if (m == null ||
        !m.can(widget.product == null ? 'products.add' : 'products.edit')) {
      setState(() => error = 'تغيّرت جلسة الحساب أو الصلاحية. أعد فتح المنتج.');
      return;
    }
    final ok = await runAction(context, ref, () async {
      final repo = ref.read(catalogRepositoryProvider);
      final selling = price.text.trim().isEmpty
          ? widget.product!.price
          : Money.parse(price.text, currency: currency!);
      await repo.save(
        m.storeId,
        ProductDraft(
          barcode: barcode.text,
          name: name.text,
          price: selling,
          cost: widget.product?.cost,
          minimumStock: parseWholeQuantity(minimum.text)!,
          category: widget.product?.category ?? '',
          description: widget.product?.description ?? '',
          status: widget.product?.status ?? 'active',
          imagePath: widget.product?.imagePath,
          confirmPrice:
              price.text.trim().isNotEmpty ||
              widget.product?.priceConfirmed == true,
          details: widget.product?.details,
        ),
        product: widget.product?.id,
      );
    }, success: 'تم حفظ المنتج');
    if (ok && mounted) {
      invalidateStore(ref);
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: StockAppBar(
      title: widget.product == null ? 'إضافة منتج' : 'تعديل المنتج',
      onBack: () {
        if (Navigator.canPop(context)) {
          Navigator.pop(context);
        } else {
          context.go('/products');
        }
      },
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton.icon(
          onPressed:
              currency == null ||
                  !currencyReady ||
                  ref.watch(actionProvider).isLoading ||
                  ref
                          .watch(memberProvider)
                          .value
                          ?.can(
                            widget.product == null
                                ? 'products.add'
                                : 'products.edit',
                          ) !=
                      true
              ? null
              : save,
          icon: const Icon(Icons.check),
          label: Text(
            ref.watch(actionProvider).isLoading ? 'جارٍ الحفظ' : 'حفظ المنتج',
          ),
        ),
      ),
    ),
    body: PageBody(
      children: [
        if (currency != null && !currencyReady)
          const InfoBanner(
            'يلزم تفعيل عملة المتجر اليمنية من مالك النظام قبل حفظ الأسعار الجديدة.',
          ),
        if (currency == null && error == null) const LinearProgressIndicator(),
        if (error != null) ...[
          Text(error!),
          TextButton(
            onPressed: loadCurrency,
            child: const Text('إعادة جلب عملة المتجر'),
          ),
        ],
        Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'البيانات الأساسية',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: name,
                maxLength: 160,
                decoration: const InputDecoration(labelText: 'اسم المنتج'),
                textInputAction: TextInputAction.next,
                validator: (v) =>
                    (v?.trim().length ?? 0) < 2 ? 'أدخل اسم المنتج' : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: barcode,
                maxLength: 100,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: 'الباركود',
                  suffixIcon: IconButton(
                    tooltip: 'مسح الباركود',
                    icon: const Icon(Icons.qr_code_scanner),
                    onPressed: () async {
                      final code = await scanBarcode(context);
                      if (code != null && mounted) barcode.text = code;
                    },
                  ),
                ),
                validator: (v) =>
                    v?.trim().isEmpty != false ? 'أدخل الباركود' : null,
              ),
              const SizedBox(height: 10),
              if (widget.product != null &&
                  widget.product!.price.currency != currency)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'السعر اليمني لم يُحدد بعد. إدخال السعر الجديد لا يغيّر العمليات السابقة.',
                  ),
                ),
              TextFormField(
                controller: price,
                enabled: currency != null,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'سعر البيع بالريال اليمني',
                  suffixText: 'ر.ي',
                  helperText: widget.product != null
                      ? 'تركه فارغًا يحتفظ بالسعر السابق دون تحويل'
                      : null,
                ),
                validator: validatePrice,
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: minimum,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'التنبيه عند انخفاض المخزون إلى',
                  helperText: 'يصلك تنبيه عند بلوغ هذا العدد أو أقل، وتنبيه آخر عند نفاد المخزون.',
                  helperMaxLines: 3,
                ),
                validator: (v) => (parseWholeQuantity(v ?? '') ?? -1) < 0
                    ? 'أدخل عددًا صحيحًا'
                    : null,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
