import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/theme/stock_theme.dart';
import '../../auth/presentation/login_screen.dart';
import '../../auth/presentation/confirm_sign_out.dart';
import '../../notifications/presentation/push_providers.dart';
import '../../expiry/domain/expiry_entry.dart';
import '../../expiry/presentation/catalog_sync.dart';
import '../domain/settings_repository.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(memberProvider).requireValue!;
    final colors = Theme.of(context).colorScheme;
    final scope = ExpiryScope(
      project: ref.watch(configProvider).supabaseUrl,
      user: member.userId,
      store: member.storeId,
      name: ref.watch(settingsProvider).value?.name ?? 'متجري',
    );
    Widget group(String title, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 10),
          SurfaceCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    );
    return PageBody(
      children: [
        Row(
          children: [
            const IconTile(Icons.person_outline, size: 48),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    member.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    member.email,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(
                    member.owner ? 'مالك المتجر' : 'موظف المتجر',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        AsyncPanel(
          value: ref.watch(settingsProvider),
          retry: () => ref.invalidate(settingsProvider),
          builder: (settings) => group('المتجر والتنبيهات', [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.storefront_outlined),
              title: Text(settings.name),
              subtitle: const Text('الريال اليمني · ر.ي'),
              trailing: member.owner
                  ? IconButton(
                      tooltip: 'تعديل بيانات المتجر',
                      onPressed: () => showDialog(
                        context: context,
                        builder: (_) => StoreSettingsDialog(settings: settings),
                      ),
                      icon: const Icon(Icons.edit_outlined),
                    )
                  : null,
            ),
            const Divider(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('تنبيهات على الهاتف'),
              subtitle: const Text('إشعارات الصلاحية وانخفاض المخزون'),
              value: settings.pushEnabled,
              onChanged: ref.watch(actionProvider).isLoading
                  ? null
                  : (v) async {
                      final ok = await runAction(
                        context,
                        ref,
                        () => ref.read(settingsRepositoryProvider).setPush(v),
                        success: 'تم تحديث تفضيل التنبيهات',
                      );
                      if (ok) {
                        ref.invalidate(settingsProvider);
                        await ref
                            .read(catalogSyncProvider(scope).notifier)
                            .sync();
                      }
                    },
            ),
            AsyncPanel(
              value: ref.watch(pushStatusProvider),
              retry: () => ref.invalidate(pushStatusProvider),
              builder: (status) => InfoBanner(
                status.message,
                icon: status.enabled
                    ? Icons.notifications_active_outlined
                    : Icons.notifications_off_outlined,
                color: status.enabled ? null : StockColors.amber,
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => ref.invalidate(pushStatusProvider),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('فحص اتصال الإشعارات'),
              ),
            ),
          ]),
        ),
        group('مظهر التطبيق', [
          SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: ThemeMode.system,
                label: Text('الهاتف'),
                icon: Icon(Icons.phone_android, size: 18),
              ),
              ButtonSegment(
                value: ThemeMode.light,
                label: Text('فاتح'),
                icon: Icon(Icons.light_mode_outlined, size: 18),
              ),
              ButtonSegment(
                value: ThemeMode.dark,
                label: Text('داكن'),
                icon: Icon(Icons.dark_mode_outlined, size: 18),
              ),
            ],
            selected: {ref.watch(themeProvider)},
            onSelectionChanged: (v) =>
                ref.read(themeProvider.notifier).set(v.first),
          ),
        ]),
        group('الحساب والأمان', [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.lock_outline),
            title: const Text('تغيير كلمة المرور'),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute(
                builder: (ctx) =>
                    PasswordScreen(onDone: () => Navigator.pop(ctx)),
              ),
            ),
          ),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.logout, color: colors.error),
            title: Text('تسجيل الخروج', style: TextStyle(color: colors.error)),
            onTap: ref.watch(actionProvider).isLoading
                ? null
                : () => confirmSignOut(
                    context,
                    ref,
                    beforeSignOut: () async {
                      if (ref.read(configProvider).firebaseEnabled) {
                        await ref.read(pushRepositoryProvider).unregister();
                      }
                    },
                  ),
          ),
        ]),
      ],
    );
  }
}

class StoreSettingsDialog extends ConsumerStatefulWidget {
  const StoreSettingsDialog({super.key, required this.settings});
  final StoreSettings settings;
  @override
  ConsumerState<StoreSettingsDialog> createState() =>
      _StoreSettingsDialogState();
}

class _StoreSettingsDialogState extends ConsumerState<StoreSettingsDialog> {
  late final TextEditingController name, days;
  final form = GlobalKey<FormState>();
  @override
  void initState() {
    super.initState();
    name = TextEditingController(text: widget.settings.name);
    days = TextEditingController(text: widget.settings.days.join(','));
  }

  @override
  void dispose() {
    name.dispose();
    days.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EditorDialog(
    title: 'إعدادات المتجر',
    icon: Icons.storefront_outlined,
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
                final values = days.text
                    .replaceAll('،', ',')
                    .split(',')
                    .map((s) => int.parse(s.trim()))
                    .toList();
                final ok = await runAction(
                  context,
                  ref,
                  () => ref
                      .read(settingsRepositoryProvider)
                      .save(
                        ref.read(memberProvider).requireValue!.storeId,
                        name.text,
                        values,
                      ),
                  success: 'تم حفظ الإعدادات',
                );
                if (ok && context.mounted) {
                  ref.invalidate(settingsProvider);
                  Navigator.pop(context);
                }
              },
        child: const Text('حفظ'),
      ),
    ],
    child: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: name,
            decoration: const InputDecoration(labelText: 'اسم المتجر'),
            validator: (v) =>
                (v?.trim().length ?? 0) >= 2 ? null : 'أدخل اسم المتجر',
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: days,
            decoration: const InputDecoration(
              labelText: 'أيام التنبيه قبل الانتهاء',
              helperText: 'أرقام مفصولة بفاصلة، مثل 30,15,7,0',
            ),
            validator: (v) {
              final values = (v ?? '')
                  .replaceAll('،', ',')
                  .split(',')
                  .map((s) => int.tryParse(s.trim()))
                  .toList();
              return values.length > 10 ||
                      values.any((n) => n == null || n < 0 || n > 365)
                  ? 'أدخل من 1 إلى 10 مدد بين 0 و365'
                  : null;
            },
          ),
        ],
      ),
    ),
  );
}
