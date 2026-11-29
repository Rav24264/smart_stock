import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/stock_widgets.dart';
import '../domain/product.dart';

class CompactProductCard extends StatelessWidget {
  const CompactProductCard({
    super.key,
    required this.name,
    required this.onTap,
    this.product,
    this.available,
    this.pending = false,
    this.action,
  });

  final String name;
  final Product? product;
  final int? available;
  final bool pending;
  final VoidCallback onTap;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final archived = product?.status == 'archived';
    final quantity = archived
        ? 'مؤرشف'
        : available == null
        ? 'الكمية قيد التحديث'
        : available == 0
        ? 'غير متوفر للبيع'
        : 'متوفر: $available';
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 4, 10),
          child: Row(
            children: [
              ProductThumb(url: product?.imageUrl, size: 40),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontSize: 14, height: 1.4),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 10,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (product case final item?)
                          Text(
                            item.pricedFor('YER')
                                ? item.price.display
                                : 'حدّد السعر اليمني',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              fontWeight: FontWeight.w700,
                              color: colors.primary,
                            ),
                          ),
                        Text(
                          quantity,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.4,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    if (pending) ...[
                      const SizedBox(height: 3),
                      Text(
                        'بانتظار المزامنة',
                        style: TextStyle(
                          fontSize: 10,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 48,
                height: 48,
                child:
                    action ??
                    Icon(
                      Icons.chevron_left_rounded,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
