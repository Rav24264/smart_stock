import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/domain/money.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../domain/product.dart';

class YemeniPriceDialog extends ConsumerStatefulWidget {
  const YemeniPriceDialog({super.key, required this.product});
  final Product product;
  @override
  ConsumerState<YemeniPriceDialog> createState() => _YemeniPriceDialogState();
}

class _YemeniPriceDialogState extends ConsumerState<YemeniPriceDialog> {
  final form = GlobalKey<FormState>();
  final price = TextEditingController();
  @override
  void dispose() {
    price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EditorDialog(
    title: widget.product.name,
    icon: Icons.payments_outlined,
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
                  () => ref
                      .read(priceRepositoryProvider)
                      .setYemeniPrice(
                        ref.read(memberProvider).requireValue!.storeId,
                        widget.product.id,
                        Money.parse(price.text, currency: 'YER'),
                      ),
                  success: 'حُفظ سعر البيع بالريال اليمني',
                );
                if (ok && context.mounted) {
                  invalidateStore(ref);
                  Navigator.pop(context, true);
                }
              },
        child: const Text('حفظ السعر'),
      ),
    ],
    child: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('أدخل السعر الحالي بالريال اليمني'),
          const SizedBox(height: 14),
          TextFormField(
            controller: price,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'سعر البيع الجديد',
              suffixText: 'ر.ي',
            ),
            validator: (v) {
              try {
                Money.parse(v ?? '', currency: 'YER');
                return null;
              } catch (_) {
                return 'أدخل سعرًا صحيحًا بالريال اليمني';
              }
            },
          ),
          const SizedBox(height: 8),
          const Text(
            'السعر الذي تدخله هو سعر البيع الجديد؛ لا تتغير العمليات السابقة.',
          ),
        ],
      ),
    ),
  );
}
