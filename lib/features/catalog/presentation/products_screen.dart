import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/barcode_screen.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/theme/stock_theme.dart';

final productSearchProvider = NotifierProvider<ProductSearch, String>(
  ProductSearch.new,
);

class ProductSearch extends Notifier<String> {
  @override
  String build() => '';
  void set(String value) => state = value;
}

class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key});
  @override
  ConsumerState<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends ConsumerState<ProductsScreen> {
  late final TextEditingController searchController;
  String filter = 'all';
  @override
  void initState() {
    super.initState();
    searchController = TextEditingController(
      text: ref.read(productSearchProvider),
    );
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final member = ref.watch(memberProvider).requireValue!;
    final search = ref.watch(productSearchProvider).trim().toLowerCase();
    final stock = ref.watch(batchesProvider);
    final colors = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: () async {
        invalidateStore(ref);
        await ref.read(productsProvider.future);
        await ref.read(productsProvider.notifier).revalidated;
      },
      child: PageBody(
        children: [
          SectionHeading(
            'كتالوج المنتجات',
            subtitle: 'أصناف مرتّبة. ومخزون تحت السيطرة.',
            action: member.can('products.add')
                ? IconButton.filled(
                    tooltip: 'منتج جديد',
                    onPressed: () => context.push('/products/new'),
                    icon: const Icon(Icons.add_rounded),
                  )
                : null,
          ),
          TextField(
            controller: searchController,
            decoration: InputDecoration(
              hintText: 'ابحث بالاسم أو الباركود',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(
                tooltip: 'بحث بالمسح',
                onPressed: () async {
                  final code = await scanBarcode(context);
                  if (code != null && mounted) {
                    searchController.text = code;
                    ref.read(productSearchProvider.notifier).set(code);
                  }
                },
                icon: const Icon(Icons.qr_code_scanner_rounded),
              ),
            ),
            onChanged: ref.read(productSearchProvider.notifier).set,
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final e in {
                  'all': 'الكل',
                  'active': 'نشطة',
                  'low': 'مخزون منخفض',
                  'empty': 'نافدة',
                  'archived': 'مؤرشفة',
                }.entries)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ChoiceChip(
                      label: Text(e.value),
                      selected: filter == e.key,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => filter = e.key),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          if (stock.hasError) ...[
            const InfoBanner(
              'تعذّر تحميل كميات المخزون. حدّث الصفحة لإعادة المحاولة.',
              icon: Icons.sync_problem_rounded,
              color: StockColors.amber,
            ),
            const SizedBox(height: 12),
          ],
          AsyncPanel(
            value: ref.watch(productsProvider),
            retry: () => ref.invalidate(productsProvider),
            builder: (products) {
              int? quantity(String id) => stock.value
                  ?.where((b) => b.productId == id)
                  .fold<int>(0, (s, b) => s + b.remaining);
              final filtered = products.where((p) {
                final q = quantity(p.id);
                final matches = switch (filter) {
                  'active' => p.status == 'active',
                  'archived' => p.status == 'archived',
                  'low' =>
                    p.status == 'active' &&
                        q != null &&
                        q > 0 &&
                        q <= p.minimumStock,
                  'empty' => p.status == 'active' && q == 0,
                  _ => true,
                };
                return matches &&
                    (p.name.toLowerCase().contains(search) ||
                        p.barcode.contains(search));
              }).toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(
                      '${filtered.length} منتج',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ),
                  if (filtered.isEmpty)
                    EmptyState(
                      'لا توجد منتجات مطابقة. أضف منتجك الأول.',
                      subtitle: products.isEmpty
                          ? 'أضف بيانات المنتج، ثم استلم دفعاته لتبدأ البيع.'
                          : 'جرّب البحث بكلمة أخرى أو تغيير التصفية.',
                      action: products.isEmpty && member.can('products.add')
                          ? FilledButton.icon(
                              onPressed: () => context.push('/products/new'),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('إضافة أول منتج'),
                            )
                          : null,
                    ),
                  ResponsiveGrid(
                    columns: 1,
                    wideColumns: 2,
                    children: filtered.map((p) {
                      final q = quantity(p.id);
                      final archived = p.status == 'archived';
                      final low = q != null && q <= p.minimumStock;
                      return SurfaceCard(
                        onTap: () => context.push('/products/${p.id}'),
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ProductThumb(
                                  url: p.imageUrl,
                                  unavailable:
                                      p.imagePath != null && p.imageUrl == null,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        p.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        p.category.isEmpty
                                            ? 'دون تصنيف'
                                            : p.category,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                StatusBadge(
                                  archived
                                      ? 'مؤرشف'
                                      : q == null
                                      ? 'الكمية غير متاحة'
                                      : q == 0
                                      ? 'نفد المخزون'
                                      : '$q وحدة',
                                  color: archived
                                      ? colors.onSurfaceVariant
                                      : low
                                      ? StockColors.amber
                                      : null,
                                  icon: archived
                                      ? Icons.archive_outlined
                                      : q == 0
                                      ? Icons.remove_shopping_cart_outlined
                                      : Icons.layers_outlined,
                                ),
                                Text(
                                  p.pricedFor('YER')
                                      ? p.price.display
                                      : 'حدّد السعر اليمني',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        color: colors.primary,
                                        fontWeight: FontWeight.w800,
                                      ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}
