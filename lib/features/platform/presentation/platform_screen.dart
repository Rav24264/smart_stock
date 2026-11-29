import '../../auth/presentation/confirm_sign_out.dart';
import '../../../core/widgets/stock_app_bar.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../core/providers.dart';
import '../../../core/theme/stock_theme.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../auth/domain/registration.dart';
import 'store_management_screen.dart';

class PlatformScreen extends ConsumerStatefulWidget {
  const PlatformScreen({super.key, this.onOpenStore});
  final VoidCallback? onOpenStore;
  @override
  ConsumerState<PlatformScreen> createState() => _PlatformScreenState();
}

class _PlatformScreenState extends ConsumerState<PlatformScreen> {
  ApplicationStatus? filter;
  String query = '';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: StockAppBar(
      title: 'إدارة النظام',
      subtitle: 'Smart Stock',
      actions: [
        IconButton(
          tooltip: 'تحديث',
          onPressed: () => ref.invalidate(applicationsProvider),
          icon: const Icon(Icons.refresh_rounded),
        ),
        PopupMenuButton<String>(
          tooltip: 'حساب مالك النظام',
          icon: const Icon(Icons.manage_accounts_outlined),
          onSelected: (_) => confirmSignOut(context, ref),
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'logout', child: Text('تسجيل الخروج')),
          ],
        ),
        const SizedBox(width: 6),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(applicationsProvider);
        await ref.read(applicationsProvider.future);
      },
      child: PageBody(
        children: [
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const StoreManagementScreen(),
              ),
            ),
            icon: const Icon(Icons.storefront_outlined),
            label: const Text('إدارة المتاجر المشتركة'),
          ),
          if (widget.onOpenStore != null) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: widget.onOpenStore,
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('فتح متجري'),
            ),
          ],
          const SizedBox(height: 20),
          AsyncPanel(
            value: ref.watch(applicationsProvider),
            retry: () => ref.invalidate(applicationsProvider),
            builder: (applications) {
              final pending = applications
                  .where((a) => a.status == ApplicationStatus.pending)
                  .length;
              final approved = applications
                  .where((a) => a.status == ApplicationStatus.approved)
                  .length;
              final filtered = applications
                  .where(
                    (a) =>
                        (filter == null || a.status == filter) &&
                        '${a.storeName} ${a.name} ${a.email}'
                            .toLowerCase()
                            .contains(query.toLowerCase()),
                  )
                  .toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  HeroPanel(
                    eyebrow: 'إدارة المتاجر',
                    title: 'طلبات تسجيل المتاجر',
                    icon: Icons.storefront_outlined,
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$pending',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const Text(
                                'طلبات بانتظارك',
                                style: TextStyle(
                                  color: Color(0xffc6f2df),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$approved',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const Text(
                                'متاجر معتمدة',
                                style: TextStyle(
                                  color: Color(0xffc6f2df),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  TextField(
                    onChanged: (v) => setState(() => query = v.trim()),
                    decoration: const InputDecoration(
                      hintText: 'ابحث عن متجر أو صاحب حساب',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final entry in <ApplicationStatus?, String>{
                          null: 'الكل',
                          ApplicationStatus.pending: 'بانتظار الموافقة',
                          ApplicationStatus.approved: 'المعتمدة',
                          ApplicationStatus.rejected: 'مرفوضة',
                        }.entries)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 8),
                            child: ChoiceChip(
                              label: Text(entry.value),
                              selected: filter == entry.key,
                              onSelected: (_) =>
                                  setState(() => filter = entry.key),
                              showCheckmark: false,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (filtered.isEmpty)
                    EmptyState(
                      applications.isEmpty
                          ? 'لا توجد طلبات تسجيل حتى الآن'
                          : 'لا توجد طلبات مطابقة',
                      icon: Icons.storefront_outlined,
                      subtitle: applications.isEmpty
                          ? 'عند تسجيل متجر جديد ستجد طلبه هنا للمراجعة.'
                          : 'جرّب تغيير البحث أو حالة الطلب.',
                    ),
                  for (final a in filtered)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: SurfaceCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const IconTile(
                                  Icons.storefront_outlined,
                                  size: 50,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        a.storeName,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge,
                                      ),
                                      Text(
                                        DateFormat('yyyy/MM/dd').format(
                                          a.createdAt.toUtc().add(
                                            const Duration(hours: 3),
                                          ),
                                        ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Icon(
                                  Icons.person_outline,
                                  size: 17,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                                const SizedBox(width: 8),
                                Expanded(child: Text(a.name)),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Icon(
                                  Icons.alternate_email_rounded,
                                  size: 17,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    a.email,
                                    textDirection: TextDirection.ltr,
                                    textAlign: TextAlign.right,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: StatusBadge(
                                switch (a.status) {
                                  ApplicationStatus.pending =>
                                    'بانتظار الموافقة',
                                  ApplicationStatus.approved => 'تمت الموافقة',
                                  ApplicationStatus.rejected => 'مرفوض',
                                },
                                color: switch (a.status) {
                                  ApplicationStatus.pending =>
                                    StockColors.amber,
                                  ApplicationStatus.approved =>
                                    StockColors.emerald,
                                  ApplicationStatus.rejected => StockColors.red,
                                },
                                icon: a.status == ApplicationStatus.approved
                                    ? Icons.check_circle_outline
                                    : Icons.schedule_rounded,
                              ),
                            ),
                            if (a.rejectionReason != null) ...[
                              const SizedBox(height: 10),
                              Text(a.rejectionReason!),
                            ],
                            if (a.status == ApplicationStatus.pending) ...[
                              const SizedBox(height: 18),
                              const Divider(height: 1),
                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.icon(
                                      onPressed:
                                          ref.watch(actionProvider).isLoading
                                          ? null
                                          : () =>
                                                _review(context, ref, a, true),
                                      icon: const Icon(
                                        Icons.check_rounded,
                                        size: 20,
                                      ),
                                      label: const Text('موافقة'),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  OutlinedButton(
                                    onPressed:
                                        ref.watch(actionProvider).isLoading
                                        ? null
                                        : () => _review(context, ref, a, false),
                                    child: const Text('رفض'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
  Future<void> _review(
    BuildContext context,
    WidgetRef ref,
    StoreApplication application,
    bool approve,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          approve
              ? 'الموافقة على ${application.storeName}؟'
              : 'رفض طلب ${application.storeName}؟',
        ),
        content: Text(
          approve
              ? 'سيتمكن صاحب المتجر من الدخول وإنشاء حسابات موظفيه.'
              : 'سيبقى الحساب دون صلاحية دخول المتجر.',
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
    );
    if (confirmed != true || !context.mounted) return;
    final ok = await runAction(
      context,
      ref,
      () => ref
          .read(platformRepositoryProvider)
          .review(application.id, approve: approve),
      success: approve ? 'تمت الموافقة على المتجر' : 'تم رفض الطلب',
    );
    if (ok) ref.invalidate(applicationsProvider);
  }
}
