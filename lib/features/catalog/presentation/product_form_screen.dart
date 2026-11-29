import 'package:go_router/go_router.dart';

import '../../../core/widgets/stock_app_bar.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/providers.dart';
import '../../../core/domain/money.dart';
import '../../../core/domain/quantity.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/widgets/barcode_screen.dart';
import '../domain/product.dart';
import '../../expiry/domain/expiry_entry.dart' show productDetailLabels;

class ProductFormScreen extends ConsumerStatefulWidget {
  const ProductFormScreen({super.key, this.product});
  final Product? product;
  @override
  ConsumerState<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends ConsumerState<ProductFormScreen> {
  final form = GlobalKey<FormState>();
  late final TextEditingController name,
      barcode,
      price,
      cost,
      minimum,
      category,
      description;
  late final Map<String, TextEditingController> details;
  XFile? image;
  bool currencyReady = false;
  String? currency, error;
  String costCurrency = 'SAR';
  @override
  void initState() {
    super.initState();
    final p = widget.product;
    name = TextEditingController(text: p?.name);
    barcode = TextEditingController(text: p?.barcode);
    price = TextEditingController();
    cost = TextEditingController(text: p?.cost?.decimal);
    minimum = TextEditingController(text: '${p?.minimumStock ?? 5}');
    category = TextEditingController(text: p?.category);
    description = TextEditingController(text: p?.description);
    details = {
      for (final k in productDetailLabels.keys)
        k: TextEditingController(text: p?.details[k]),
    };
    Future.microtask(loadCurrency);
  }

  Future<void> loadCurrency() async {
    try {
      final s = await ref.read(settingsProvider.future);
      if (!mounted) return;
      setState(() {
        currency = 'YER';
        currencyReady = s.currency == 'YER' && s.currencyRevision > 0;
        costCurrency = 'YER';
        if (widget.product?.cost?.currency != 'YER') cost.clear();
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
    for (final c in [
      name,
      barcode,
      price,
      cost,
      minimum,
      category,
      description,
      ...details.values,
    ]) {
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
    final m = ref.read(memberProvider).requireValue!;
    final ok = await runAction(context, ref, () async {
      final repo = ref.read(catalogRepositoryProvider);
      var path = widget.product?.imagePath;
      if (image != null) {
        path = await repo.uploadImage(
          m.storeId,
          await image!.readAsBytes(),
          image!.name.split('.').last,
        );
      }
      final selling = price.text.trim().isEmpty
          ? widget.product!.price
          : Money.parse(price.text, currency: currency!);
      await repo.save(
        m.storeId,
        ProductDraft(
          barcode: barcode.text,
          name: name.text,
          price: selling,
          cost: cost.text.trim().isEmpty
              ? widget.product?.cost
              : Money.parse(cost.text, currency: 'YER'),
          minimumStock: parseWholeQuantity(minimum.text)!,
          category: category.text,
          description: description.text,
          status: widget.product?.status ?? 'active',
          imagePath: path,
          confirmPrice:
              price.text.trim().isNotEmpty ||
              widget.product?.priceConfirmed == true,
          details: {
            for (final d in details.entries)
              if (d.value.text.trim().isNotEmpty) d.key: d.value.text.trim(),
          },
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
                  ref.watch(actionProvider).isLoading
              ? null
              : save,
          icon: const Icon(Icons.check),
          label: Text(
            ref.watch(actionProvider).isLoading ? 'جارٍ الحفم' : 'حفظ المنتج',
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
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('تفاصيل إضافية'),
                subtitle: const Text(
                  'صورة، تكلفة شراء، تصنيف، ومعلومات العبوة',
                ),
                childrenPadding: const EdgeInsets.only(top: 12),
                children: [
                  Row(
                    children: [
                      ProductThumb(url: widget.product?.imageUrl, size: 56),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await ImagePicker().pickImage(
                              source: ImageSource.gallery,
                              maxWidth: 1400,
                              imageQuality: 85,
                            );
                            if (picked != null && mounted) {
                              setState(() => image = picked);
                            }
                          },
                          icon: const Icon(Icons.image_outlined),
                          label: Text(
                            image == null ? 'اختيار صورة' : 'تم اختيار صورة',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: cost,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'تكلفة الشراء (اختياري)',
                      suffixText: 'ر.ي',
                    ),
                    validator: (v) {
                      if (v?.trim().isEmpty != false) return null;
                      try {
                        Money.parse(v!, currency: costCurrency);
                        return null;
                      } catch (_) {
                        return 'أدخل تكلفة صحيحة';
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: minimum,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'التنبيه عند انخفاض الكمية إلى',
                    ),
                    validator: (v) => (parseWholeQuantity(v ?? '') ?? -1) < 0
                        ? 'أدخل عددًا صحيحًا'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: category,
                    decoration: const InputDecoration(
                      labelText: 'التصنيف (اختياري)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: description,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'وصف المنتج (اختياري)',
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (final d in details.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextFormField(
                        controller: d.value,
                        maxLength: 4000,
                        maxLines: d.key == 'ingredients' || d.key == 'nutrition'
                            ? 3
                            : 1,
                        decoration: InputDecoration(
                          labelText: productDetailLabels[d.key],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
