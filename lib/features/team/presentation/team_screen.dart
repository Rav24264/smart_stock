import '../../records/presentation/delete_record.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/theme/stock_theme.dart';
import '../../auth/domain/member.dart';
import '../../reports/domain/report_repository.dart';
import '../../reports/presentation/reports_screen.dart';

class TeamScreen extends ConsumerStatefulWidget {
  const TeamScreen({super.key});
  @override
  ConsumerState<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends ConsumerState<TeamScreen> {
  String query = '';
  bool activeOnly = false;
  bool showDeleted = false;
  @override
  Widget build(BuildContext context) => PageBody(
    children: [
      SectionHeading(
        'الموظفون والصلاحيات',
        subtitle: 'الحسابات والصلاحيات وإيقاف الموظفين من مكان واحد.',
      ),
      FilledButton.icon(
        onPressed: () => showDialog(
          context: context,
          builder: (_) => const EmployeeDialog(),
        ),
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: const Text('إضافة موظف'),
      ),
      const SizedBox(height: 22),
      AsyncPanel(
        value: ref.watch(employeesProvider),
        retry: () => ref.invalidate(employeesProvider),
        builder: (members) {
          final filtered = members
              .where(
                (m) =>
                    (showDeleted ? m.deleted : !m.deleted) &&
                    (!activeOnly || m.active) &&
                    '${m.name} ${m.email}'.toLowerCase().contains(
                      query.toLowerCase(),
                    ),
              )
              .toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ResponsiveGrid(
                children: [
                  MetricCard(
                    label: 'أعضاء الفريق',
                    value: '${members.where((m) => !m.deleted).length}',
                    icon: Icons.groups_outlined,
                    color: StockColors.blue,
                  ),
                  MetricCard(
                    label: 'موظفون نشطون',
                    value:
                        '${members.where((m) => !m.owner && m.active).length}',
                    icon: Icons.badge_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 22),
              TextField(
                onChanged: (v) => setState(() => query = v.trim()),
                decoration: const InputDecoration(
                  hintText: 'ابحث عن موظف',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  FilterChip(
                    label: const Text('المحذوفون'),
                    selected: showDeleted,
                    onSelected: (v) => setState(() {
                      showDeleted = v;
                      activeOnly = false;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('كل الفريق'),
                    selected: !activeOnly && !showDeleted,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      activeOnly = false;
                      showDeleted = false;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('النشطون فقط'),
                    selected: activeOnly && !showDeleted,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      activeOnly = true;
                      showDeleted = false;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (filtered.isEmpty)
                const EmptyState(
                  'لا يوجد موظفون مطابقون',
                  subtitle: 'أضف موظفًا جديدًا أو غيّر البحث.',
                  icon: Icons.people_outline_rounded,
                ),
              for (final m in filtered)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SurfaceCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 25,
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: .1),
                              foregroundColor: Theme.of(context)
                                  .colorScheme
                                  .primary,
                              child: Text(
                                m.name.isEmpty ? '؟' : m.name.characters.first,
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    m.name,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    m.email,
                                    textDirection: TextDirection.ltr,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            if (!m.owner)
                              PopupMenuButton<String>(
                                tooltip: 'إدارة الموظف',
                                onSelected: (value) {
                                  if (value == 'delete' || value == 'restore') {
                                    deleteRecord(
                                      context,
                                      ref,
                                      kind: 'employee',
                                      id: m.id,
                                      title: m.name,
                                      restore: value == 'restore',
                                    );
                                    return;
                                  }
                                  if (value == 'edit') {
                                    showDialog(
                                      context: context,
                                      builder: (_) => EmployeeDialog(member: m),
                                    );
                                  } else {
                                    ref
                                        .read(reportFilterProvider.notifier)
                                        .change(
                                          kind: ReportKind.activity,
                                          search: m.userId,
                                        );
                                    context.go('/reports');
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: m.deleted ? 'restore' : 'delete',
                                    child: ListTile(
                                      leading: Icon(
                                        m.deleted
                                            ? Icons.restore
                                            : Icons.delete_outline,
                                      ),
                                      title: Text(
                                        m.deleted
                                            ? 'استعادة الموظف'
                                            : 'حذف الموظف',
                                      ),
                                    ),
                                  ),
                                  if (!m.deleted)
                                    const PopupMenuItem(
                                      value: 'edit',
                                      child: Text('البيانات والصلاحيات'),
                                    ),
                                  const PopupMenuItem(
                                    value: 'activity',
                                    child: Text('سجل النشاط'),
                                  ),
                                ],
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        const Divider(height: 1),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            StatusBadge(
                              m.owner
                                  ? 'مالك المتجر'
                                  : m.deleted
                                  ? 'حساب محذوف'
                                  : m.active
                                  ? 'حساب نشط'
                                  : 'حساب معطّل',
                              color: m.owner
                                  ? StockColors.blue
                                  : m.active
                                  ? StockColors.emerald
                                  : StockColors.red,
                              icon: m.owner
                                  ? Icons.workspace_premium_outlined
                                  : m.active
                                  ? Icons.check_circle_outline
                                  : Icons.block_outlined,
                            ),
                            if (!m.owner)
                              StatusBadge(
                                '${m.permissions.length} صلاحيات',
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                                icon: Icons.tune_rounded,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      const SizedBox(height: 8),
    ],
  );
}

class EmployeeDialog extends ConsumerStatefulWidget {
  const EmployeeDialog({super.key, this.member});
  final Member? member;
  @override
  ConsumerState<EmployeeDialog> createState() => _EmployeeDialogState();
}

class _EmployeeDialogState extends ConsumerState<EmployeeDialog> {
  final form = GlobalKey<FormState>();
  late final TextEditingController name, email;
  final password = TextEditingController();
  bool obscure = true;
  late Set<String> permissions;
  late bool active;
  @override
  void initState() {
    super.initState();
    name = TextEditingController(text: widget.member?.name);
    email = TextEditingController(text: widget.member?.email);
    permissions = {...?widget.member?.permissions};
    active = widget.member?.active ?? true;
  }

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EditorDialog(
    title: widget.member == null ? 'إنشاء حساب موظف' : 'تعديل الموظف',
    subtitle: 'بيانات الدخول ونطاق العمل',
    icon: Icons.person_add_alt_1_outlined,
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
                final store = ref.read(memberProvider).requireValue!.storeId;
                final ok = await runAction(
                  context,
                  ref,
                  () async {
                    final repo = ref.read(teamRepositoryProvider);
                    if (widget.member == null) {
                      await repo.create(
                        store,
                        name.text.trim(),
                        email.text.trim(),
                        password.text,
                        permissions,
                      );
                    } else {
                      await repo.update(
                        store,
                        widget.member!,
                        name.text.trim(),
                        active,
                        permissions,
                      );
                    }
                  },
                  success: widget.member == null
                      ? 'تم إنشاء حساب الموظف'
                      : 'تم حفظ الموظف',
                );
                if (ok && context.mounted) {
                  ref.invalidate(employeesProvider);
                  Navigator.pop(context);
                }
              },
        child: Text(widget.member == null ? 'إنشاء الحساب' : 'حفظ'),
      ),
    ],
    child: Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeading('بيانات الموظف', bottom: 18),
          TextFormField(
            controller: name,
            decoration: const InputDecoration(
              labelText: 'الاسم',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
            validator: (v) =>
                (v?.trim().length ?? 0) >= 2 ? null : 'أدخل اسمًا صحيحًا',
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: email,
            enabled: widget.member == null,
            keyboardType: TextInputType.emailAddress,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(
              labelText: 'البريد الإلكتروني',
              prefixIcon: Icon(Icons.alternate_email_rounded),
            ),
            validator: (v) =>
                v != null && RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v)
                ? null
                : 'أدخل بريدًا صحيحًا',
          ),
          const SizedBox(height: 16),
          if (widget.member != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('الحساب نشط'),
              subtitle: const Text('يمكن للموظف الوصول إلى المتجر'),
              value: active,
              onChanged: (v) => setState(() => active = v),
            ),
          if (widget.member == null) ...[
            TextFormField(
              controller: password,
              obscureText: obscure,
              textDirection: TextDirection.ltr,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'كلمة مرور الموظف',
                prefixIcon: const Icon(Icons.lock_outline_rounded),
                suffixIcon: IconButton(
                  tooltip: 'إظهار أو إخفاء كلمة المرور',
                  onPressed: () => setState(() => obscure = !obscure),
                  icon: Icon(
                    obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
              validator: (v) => v != null && v.length >= 12 && v.length <= 128
                  ? null
                  : 'استخدم من 12 إلى 128 حرفًا',
            ),
            const SizedBox(height: 14),
            const InfoBanner(
              'يستطيع الموظف الدخول مباشرة بهذه البيانات وتغيير كلمة مروره من الإعدادات.',
              icon: Icons.login_rounded,
            ),
          ],
          const SizedBox(height: 26),
          const SectionHeading(
            'صلاحيات تناسب دوره',
            subtitle: 'اختر دورًا جاهزًا أو حدّد الصلاحيات بنفسك.',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final preset in <String, Set<String>>{
                'كاشير': {'products.view', 'sales.create', 'sales.view'},
                'أمين مخزون': {
                  'products.view',
                  'products.add',
                  'products.edit',
                  'batches.add',
                  'inventory.adjust',
                  'waste.manage',
                  'alerts.view',
                },
                'مدير متجر': permissionLabels.keys.toSet(),
              }.entries)
                ChoiceChip(
                  label: Text(preset.key),
                  selected:
                      permissions.length == preset.value.length &&
                      permissions.containsAll(preset.value),
                  showCheckmark: false,
                  onSelected: (_) =>
                      setState(() => permissions = {...preset.value}),
                ),
            ],
          ),
          const SizedBox(height: 14),
          ...permissionLabels.entries.map(
            (e) => CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(e.value),
              value: permissions.contains(e.key),
              onChanged: (enabled) => setState(() {
                if (enabled == true) {
                  permissions.add(e.key);
                  if ([
                    'products.add',
                    'products.edit',
                    'batches.add',
                    'sales.create',
                    'inventory.adjust',
                    'waste.manage',
                    'reports.view',
                  ].contains(e.key)) {
                    permissions.add('products.view');
                  }
                } else {
                  permissions.remove(e.key);
                  if (e.key == 'products.view') {
                    permissions.removeAll([
                      'products.add',
                      'products.edit',
                      'batches.add',
                      'sales.create',
                      'inventory.adjust',
                      'waste.manage',
                      'reports.view',
                    ]);
                  }
                }
              }),
            ),
          ),
        ],
      ),
    ),
  );
}
