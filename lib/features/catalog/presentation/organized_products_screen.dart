import '../../records/presentation/delete_record.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/domain/store_clock.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/barcode_screen.dart';
import '../domain/product.dart';
import '../../expiry/domain/expiry_entry.dart';
import '../../expiry/presentation/expiry_providers.dart';
import '../../expiry/presentation/catalog_sync.dart';
import 'product_form_screen.dart';
import 'organized_product_page.dart';
import 'compact_product_card.dart';

enum StockListFilter { all, available, empty }

class OrganizedProductsScreen extends ConsumerStatefulWidget {
  const OrganizedProductsScreen({super.key});
  @override
  ConsumerState<OrganizedProductsScreen> createState() =>
      _OrganizedProductsScreenState();
}

class _OrganizedProductsScreenState
    extends ConsumerState<OrganizedProductsScreen> {
  final search = TextEditingController();
  String query = '';
  StockListFilter stock = StockListFilter.all;
  ExpiryFilter expiration = ExpiryFilter.all;
  bool initialized = false;
  bool showDeleted = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!initialized) {
      initialized = true;
      if (GoRouterState.of(context).uri.queryParameters['stock'] == 'empty') {
        stock = StockListFilter.empty;
      }
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> chooseExpiration() async {
    final selected = await showModalBottomSheet<ExpiryFilter>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('تصفية حسب الصلاحية')),
              for (final e in expiryFilterLabels.entries)
                ListTile(
                  title: Text(e.value),
                  trailing: expiration == e.key
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(ctx, e.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) setState(() => expiration = selected);
  }

  @override
  Widget build(BuildContext context) {
    final member = ref.watch(memberProvider).requireValue!;
    final settings = ref.watch(settingsProvider).value;
    final scope = ExpiryScope(
      project: ref.watch(configProvider).supabaseUrl,
      user: member.userId,
      store: member.storeId,
      name: settings?.name ?? 'متجري',
    );
    final products = ref.watch(productsProvider);
    final batches = ref.watch(batchesProvider).value;
    final groups =
        ref.watch(catalogGroupsProvider(scope)).value ?? <CatalogGroup>[];
    final data = products.value;
    final map = <String, (String, Product?, CatalogGroup?)>{
      for (final p in data ?? <Product>[])
        if (showDeleted ? p.status == 'archived' : p.status == 'active')
          p.barcode: (
            p.name,
            p,
            groups.where((g) => g.barcode == p.barcode).firstOrNull,
          ),
    };
    final archived = (data ?? <Product>[])
        .where((p) => p.status == 'archived')
        .map((p) => p.barcode)
        .toSet();
    for (final g in showDeleted ? <CatalogGroup>[] : groups) {
      if (archived.contains(g.barcode)) continue;
      map.putIfAbsent(g.barcode, () => (g.name, null, g));
    }
    final rows = map.entries.where((item) {
      final p = item.value.$2;
      final g = item.value.$3;
      final lots = batches?.where((b) => b.productId == p?.id).toList();
      final available =
          lots
              ?.where((b) => b.sellableAt(storeDate()))
              .fold(0, (sum, b) => sum + b.remaining) ??
          g?.batches
              .where(
                (e) =>
                    e.quantity != null &&
                    !e.deleted &&
                    e.daysLeft(storeDate()) >= 0,
              )
              .fold<int>(0, (sum, e) => sum + e.quantity!) ??
          0;
      final q = query.toLowerCase();
      if (q.isNotEmpty &&
          !('${item.key} ${item.value.$1}'.toLowerCase().contains(q))) {
        return false;
      }
      if (stock == StockListFilter.available && available == 0) return false;
      if (stock == StockListFilter.empty && available > 0) return false;
      return expiration == ExpiryFilter.all ||
          (g?.batches.any((e) => e.matches(expiration, storeDate(), '')) ??
              false);
    }).toList()..sort((a, b) => a.value.$1.compareTo(b.value.$1));
    return Scaffold(
      floatingActionButton: member.can('products.add')
          ? FloatingActionButton.extended(
              onPressed: () async {
                await Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute(builder: (_) => const ProductFormScreen()),
                );
                if (mounted) {
                  ref.read(catalogSyncProvider(scope).notifier).localChanged();
                }
              },
              icon: const Icon(Icons.add),
              label: const Text('إضافة منتج'),
            )
          : null,
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            sliver: SliverList.list(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: search,
                        onChanged: (v) => setState(() => query = v.trim()),
                        decoration: InputDecoration(
                          hintText: 'اسم المنتج أو الباركود',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: IconButton(
                            tooltip: 'مسح الباركود',
                            icon: const Icon(Icons.qr_code_scanner),
                            onPressed: () async {
                              final code =
                                  await Navigator.of(
                                    context,
                                    rootNavigator: true,
                                  ).push<String>(
                                    MaterialPageRoute(
                                      builder: (_) => const BarcodeScreen(),
                                    ),
                                  );
                              if (code != null && mounted) {
                                search.text = code;
                                setState(() => query = code);
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'تصفية الصلاحية',
                      onPressed: chooseExpiration,
                      icon: const Icon(Icons.tune),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SegmentedButton<StockListFilter>(
                  segments: const [
                    ButtonSegment(
                      value: StockListFilter.all,
                      label: Text('الكل'),
                    ),
                    ButtonSegment(
                      value: StockListFilter.available,
                      label: Text('متوفر'),
                    ),
                    ButtonSegment(
                      value: StockListFilter.empty,
                      label: Text('نفد'),
                    ),
                  ],
                  selected: {stock},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() => stock = v.first),
                ),
                if (member.can('products.edit'))
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FilterChip(
                      label: const Text('المنتجات المحذوفة'),
                      selected: showDeleted,
                      onSelected: (v) => setState(() => showDeleted = v),
                    ),
                  ),
                if (expiration != ExpiryFilter.all)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: InputChip(
                      label: Text(expiryFilterLabels[expiration]!),
                      onDeleted: () =>
                          setState(() => expiration = ExpiryFilter.all),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 14, bottom: 4),
                  child: Text(
                    '${rows.length} منتج',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (products.isLoading && rows.isEmpty)
                  const LinearProgressIndicator(),
                if (products.hasError)
                  TextButton(
                    onPressed: () => ref.invalidate(productsProvider),
                    child: const Text('تعذّر تحديث المنتجات · إعادة المحاولة'),
                  ),
                if (!products.isLoading && rows.isEmpty)
                  const EmptyState(
                    'لا توجد منتجات مطابقة',
                    subtitle: 'غيّر البحث أو التصفية، أو أضف منتجًا جديدًا.',
                  ),
              ],
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
            sliver: SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (ctx, index) {
                final item = rows[index];
                final p = item.value.$2;
                final group = item.value.$3;
                final qty = batches
                    ?.where(
                      (b) => b.productId == p?.id && b.sellableAt(storeDate()),
                    )
                    .fold(0, (sum, b) => sum + b.remaining);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: CompactProductCard(
                    key: ValueKey('catalog-${p?.id ?? item.key}'),
                    name: item.value.$1,
                    product: p,
                    available: qty,
                    pending: group?.batches.any((e) => e.pending) == true,
                    onTap: () =>
                        Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute(
                            builder: (_) => OrganizedProductPage(
                              scope: scope,
                              barcode: item.key,
                              onOpenSale: () =>
                                  context.go('/sales?stage=review'),
                            ),
                          ),
                        ),
                    action: p != null && member.can('products.edit')
                        ? PopupMenuButton<String>(
                            tooltip: 'خيارات المنتج',
                            onSelected: (v) async {
                              await deleteRecord(
                                context,
                                ref,
                                kind: 'product',
                                id: p.id,
                                title: p.name,
                                restore: showDeleted,
                              );
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 'delete',
                                child: ListTile(
                                  leading: Icon(
                                    showDeleted
                                        ? Icons.restore
                                        : Icons.delete_outline,
                                  ),
                                  title: Text(
                                    showDeleted
                                        ? 'استعادة المنتج'
                                        : 'حذف المنتج',
                                  ),
                                ),
                              ),
                            ],
                          )
                        : null,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
