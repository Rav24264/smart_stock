import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_error.dart';
import '../../../core/providers.dart';
import '../../../core/theme/stock_theme.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_app_bar.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../domain/admin_store.dart';

class StoreManagementScreen extends ConsumerStatefulWidget {
  const StoreManagementScreen({super.key});
  @override
  ConsumerState<StoreManagementScreen> createState() =>
      _StoreManagementScreenState();
}

class _StoreManagementScreenState extends ConsumerState<StoreManagementScreen> {
  String query = '';
  String? busyStore, message;
  bool failed = false;

  bool _sameAdmin(String? actor) {
    final account = ref.read(accountStatusProvider).value;
    return actor != null &&
        ref.read(authUserIdProvider) == actor &&
        ref.read(authRepositoryProvider).currentUserId == actor &&
        account?.userId == actor &&
        account?.platformAdmin == true;
  }

  void _refresh() {
    ref.invalidate(platformStoresProvider);
    ref.invalidate(applicationsProvider);
    ref.invalidate(memberProvider);
  }

  @override
  Widget build(BuildContext context) {
    final actor = ref.watch(authUserIdProvider);
    final account = ref.watch(accountStatusProvider).value;
    if (account?.platformAdmin != true ||
        account?.userId != actor ||
        ref.watch(authRepositoryProvider).currentUserId != actor) {
      return Scaffold(
        appBar: StockAppBar(
          title: 'إدارة المتاجر',
          onBack: () => Navigator.of(context).maybePop(),
        ),
        body: const Center(child: Text('هذه الصفحة لمالك النظام فقط')),
      );
    }
    return Scaffold(
      appBar: StockAppBar(
        title: 'المتاجر المشتركة',
        subtitle: 'إدارة النظام',
        onBack: () => Navigator.of(context).maybePop(),
        actions: [
          IconButton(
            tooltip: 'تحديث المتاجر',
            onPressed: busyStore == null ? _refresh : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          if (busyStore != null) return;
          _refresh();
          await ref.read(platformStoresProvider.future);
        },
        child: PageBody(
          children: [
            const SizedBox(height: 20),
            const Text(
              'تحكّم في المتجر من مكان واحد',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'الإيقاف مؤقت ويحفظ البيانات. الحذف النهائي يزيل المتجر وبياناته من الخدمة.',
            ),
            const SizedBox(height: 18),
            TextField(
              onChanged: (value) => setState(() => query = value.trim()),
              decoration: const InputDecoration(
                hintText: 'اسم المتجر أو بريد المالك',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: 16),
              SurfaceCard(
                child: Row(
                  children: [
                    if (busyStore != null)
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(
                        failed
                            ? Icons.info_outline
                            : Icons.check_circle_outline,
                        color: failed ? StockColors.red : StockColors.emerald,
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        message!,
                        key: const Key('store-control-status'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            AsyncPanel(
              value: ref.watch(platformStoresProvider),
              keepDataOnRefresh: false,
              retry: () => ref.invalidate(platformStoresProvider),
              builder: (stores) {
                final filtered = stores
                    .where(
                      (s) =>
                          '${s.name} ${s.ownerName ?? ''} ${s.ownerEmail ?? ''}'
                              .toLowerCase()
                              .contains(query.toLowerCase()),
                    )
                    .toList();
                return Column(
                  children: [
                    if (filtered.isEmpty)
                      const EmptyState(
                        'لا توجد متاجر مطابقة',
                        icon: Icons.storefront_outlined,
                      ),
                    for (final store in filtered) _storeCard(store),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _storeCard(AdminStore store) {
    final deleting = store.lifecycle == StoreLifecycle.deleting;
    final active = store.lifecycle == StoreLifecycle.active;
    final enabled = busyStore == null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const IconTile(Icons.storefront_outlined, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    store.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const SizedBox(width: 8),
                StatusBadge(
                  deleting
                      ? 'قيد الحذف'
                      : active
                      ? 'نشط'
                      : 'موقوف',
                  color: deleting
                      ? StockColors.red
                      : active
                      ? StockColors.emerald
                      : StockColors.amber,
                ),
              ],
            ),
            if (store.ownerName != null) ...[
              const SizedBox(height: 12),
              Text(store.ownerName!),
            ],
            if (store.ownerEmail != null)
              Text(
                store.ownerEmail!,
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.right,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 18,
              runSpacing: 6,
              children: [
                Text('${store.employees} موظف'),
                Text('${store.products} منتج'),
                Text('${store.sales} عملية بيع'),
              ],
            ),
            if (deleting) ...[
              const SizedBox(height: 14),
              Text(purgeStageLabel(store.stage ?? PurgeStage.storage)),
              const SizedBox(height: 6),
              Text(
                store.lastError ?? 'المتجر مغلق أثناء الحذف. يمكنك متابعة العملية بعد انقطاع الاتصال أو إغلاق التطبيق.',
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                key: ValueKey('resume-${store.id}'),
                onPressed: enabled && store.jobId != null
                    ? () => _purge(store, resume: true)
                    : null,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('متابعة الحذف'),
              ),
            ] else ...[
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: ValueKey('toggle-${store.id}'),
                    onPressed: enabled ? () => _toggle(store) : null,
                    icon: Icon(
                      active
                          ? Icons.pause_circle_outline
                          : Icons.play_circle_outline,
                    ),
                    label: Text(active ? 'إيقاف المتجر' : 'تفعيل المتجر'),
                  ),
                  TextButton.icon(
                    key: ValueKey('purge-${store.id}'),
                    style: TextButton.styleFrom(
                      foregroundColor: StockColors.red,
                    ),
                    onPressed: enabled ? () => _purge(store) : null,
                    icon: const Icon(Icons.delete_forever_outlined),
                    label: const Text('حذف نهائي'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _toggle(AdminStore store) async {
    final actor = ref.read(authUserIdProvider);
    final active = store.lifecycle != StoreLifecycle.active;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => _AdminDialog(
        actor: actor,
        child: AlertDialog(
          title: Text('${active ? 'تفعيل' : 'إيقاف'} ${store.name}؟'),
          content: Text(
            active
                ? 'سيعود الوصول للمالك والموظفين المفعّلين. يبقى الموظف المعطّل معطّلًا.'
                : 'سيتوقف وصول المالك والموظفين للمتجر، مع حفظ المنتجات والمبيعات والإعدادات.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('رجوع'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تأكيد'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true || !_sameAdmin(actor)) return;
    setState(() {
      busyStore = store.id;
      failed = false;
      message = 'جارٍ تحديث حالة ${store.name}';
    });
    try {
      await ref
          .read(platformRepositoryProvider)
          .setStoreActive(store.id, active: active);
      if (mounted && _sameAdmin(actor)) {
        setState(
          () => message = active
              ? 'تم تفعيل المتجر'
              : 'تم إيقاف المتجر مع حفظ بياناته',
        );
      }
    } catch (error) {
      if (mounted && _sameAdmin(actor)) {
        setState(() {
          failed = true;
          message = errorMessage(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() => busyStore = null);
        _refresh();
      }
    }
  }

  Future<void> _purge(AdminStore store, {bool resume = false}) async {
    final actor = ref.read(authUserIdProvider);
    if (!resume) {
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _AdminDialog(
          actor: actor,
          child: _PurgeConfirmation(store: store),
        ),
      );
      if (!mounted || confirmed != true || !_sameAdmin(actor)) return;
    }
    if (!_sameAdmin(actor)) return;
    final repo = ref.read(platformRepositoryProvider);
    setState(() {
      busyStore = store.id;
      failed = false;
      message = 'جارٍ تجهيز حذف ${store.name}';
    });
    try {
      final job = resume
          ? store.jobId!
          : await repo.beginStorePurge(store.id, store.name);
      for (var step = 0; step < 12; step++) {
        if (!mounted || !_sameAdmin(actor)) return;
        final progress = await repo.continueStorePurge(job);
        if (!mounted || !_sameAdmin(actor)) return;
        setState(
          () => message = '${store.name}: ${purgeStageLabel(progress.stage)}',
        );
        if (progress.complete) {
          setState(
            () => message = 'تم حذف ${store.name} وبياناته نهائيًا من الخدمة',
          );
          return;
        }
        if (progress.busy) {
          setState(
            () => message = 'هناك عملية حذف قيد التنفيذ. حدّث القائمة بعد قليل ثم تابع الحذف إذا لزم.',
          );
          return;
        }
      }
      if (mounted) {
        setState(
          () => message = 'تم إنجاز جزء من الحذف. اضغط متابعة الحذف لإكمال بقية الملفات والحسابات.',
        );
      }
    } catch (error) {
      if (mounted && _sameAdmin(actor)) {
        setState(() {
          failed = true;
          message = errorMessage(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() => busyStore = null);
        _refresh();
      }
    }
  }
}

class _AdminDialog extends ConsumerWidget {
  const _AdminDialog({required this.actor, required this.child});
  final String? actor;
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountStatusProvider).value;
    if (actor != null &&
        ref.watch(authUserIdProvider) == actor &&
        ref.watch(authRepositoryProvider).currentUserId == actor &&
        account?.userId == actor &&
        account?.platformAdmin == true) {
      return child;
    }
    return AlertDialog(
      title: const Text('تغيّرت جلسة الحساب'),
      content: const Text('أُلغيت العملية. افتح حساب مالك النظام مجددًا.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('إغلاق'),
        ),
      ],
    );
  }
}

class _PurgeConfirmation extends StatefulWidget {
  const _PurgeConfirmation({required this.store});
  final AdminStore store;
  @override
  State<_PurgeConfirmation> createState() => _PurgeConfirmationState();
}

class _PurgeConfirmationState extends State<_PurgeConfirmation> {
  final name = TextEditingController();
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('حذف المتجر نهائيًا؟'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.store.name,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          const Text(
            'سيُحذف المتجر ومنتجاته ومخزونه ومبيعاته وصوره وطلب تسجيله نهائيًا، وتُحذف حسابات الدخول الخاصة به. لا يمكن التراجع.',
          ),
          const SizedBox(height: 10),
          const Text(
            'يبقى حساب مالك النظام وأي حساب مرتبط بمتجر آخر محفوظًا. النسخ الموجودة على الهواتف أو Google Drive تبقى لدى أصحابها.',
          ),
          const SizedBox(height: 18),
          const Text('اكتب اسم المتجر كما يظهر أعلاه للتأكيد:'),
          const SizedBox(height: 8),
          TextField(
            key: const Key('purge-confirmation-name'),
            controller: name,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'اسم المتجر'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('رجوع'),
      ),
      FilledButton(
        key: const Key('confirm-permanent-purge'),
        style: FilledButton.styleFrom(backgroundColor: StockColors.red),
        onPressed: name.text == widget.store.name
            ? () => Navigator.pop(context, true)
            : null,
        child: const Text('احذف المتجر نهائيًا'),
      ),
    ],
  );
}
