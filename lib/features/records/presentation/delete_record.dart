import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../expiry/domain/expiry_entry.dart';
import '../../expiry/presentation/catalog_sync.dart';
import '../../reports/presentation/reports_screen.dart';
import '../../dashboard/presentation/dashboard_screen.dart';
import 'record_providers.dart';

Future<bool> deleteRecord(
  BuildContext context,
  WidgetRef ref, {
  required String kind,
  required String id,
  required String title,
  String? detail,
  bool restore = false,
}) async {
  final needsReason = kind == 'sale' || kind == 'batch';
  final defaults = <String, String>{
    'product': 'يُزال المنتج من القوائم والبيع، وتبقى دفعاته وسجلاته محفوظة. يمكنك استعادته من المنتجات المحذوفة.',
    'employee': 'يتوقف دخول الموظف ويُزال من الفريق. تبقى العمليات التي سجلها محفوظة، ويمكن استعادة حسابه.',
    'batch': 'تُزال الكمية المتبقية من المخزون بحركة فاقد مسجلة. تبقى المبيعات وحركات الدفعة محفوظة.',
    'sale': 'تُلغى العملية وتُعاد كمياتها إلى الدفعات الأصلية مرة واحدة. يبقى الإيصال محفوظًا كعملية ملغاة.',
    'alert': 'يُحذف التنبيه من قائمتك فقط. تبقى بيانات الصلاحية محفوظة.',
    'movement': 'يُحذف السجل من قائمتك فقط. لا تتغير الكميات أو سجلات المتجر.',
    'audit': 'يُحذف السجل من قائمتك فقط، ويبقى سجل التدقيق محفوظًا.',
  };
  final reason = await showDialog<String>(
    context: context,
    builder: (_) => _RemovalDialog(
      title: restore
          ? 'استعادة $title؟'
          : kind == 'sale'
          ? 'إلغاء هذا البيع؟'
          : 'حذف $title؟',
      description: restore
          ? 'يعود العنصر للقائمة. الموظف المستعاد يبقى موقوفًا حتى تعيد تفعيله.'
          : detail ?? defaults[kind] ?? 'تأكيد حذف هذا العنصر.',
      confirmLabel: restore
          ? 'استعادة'
          : kind == 'sale'
          ? 'إلغاء البيع وإرجاع الكميات'
          : 'تأكيد الحذف',
      restore: restore,
      needsReason: needsReason,
    ),
  );
  if (reason == null || !context.mounted) return false;
  final m = ref.read(memberProvider).requireValue!;
  final ok = await runAction(
    context,
    ref,
    () async {
      final repo = ref.read(recordActionsProvider);
      if (kind == 'sale') {
        await repo.voidSale(m.storeId, id, reason);
      } else {
        await repo.setDeleted(
          m.storeId,
          kind,
          id,
          deleted: !restore,
          reason: reason,
        );
      }
    },
    success: restore
        ? 'تمت الاستعادة'
        : kind == 'sale'
        ? 'أُلغي البيع وأُعيدت الكميات'
        : 'تم الحذف',
  );
  if (ok && context.mounted) {
    invalidateStore(ref);
    ref.invalidate(hiddenRecordsProvider);
    ref.invalidate(reportRowsProvider);
    ref.invalidate(recentActivityProvider);
    if (m.can('products.view')) {
      final scope = ExpiryScope(
        project: ref.read(configProvider).supabaseUrl,
        user: m.userId,
        store: m.storeId,
        name: ref.read(settingsProvider).value?.name ?? 'متجري',
      );
      await ref.read(catalogSyncProvider(scope).notifier).sync();
    }
  }
  return ok;
}

class _RemovalDialog extends StatefulWidget {
  const _RemovalDialog({
    required this.title,
    required this.description,
    required this.confirmLabel,
    required this.restore,
    required this.needsReason,
  });
  final String title, description, confirmLabel;
  final bool restore, needsReason;
  @override
  State<_RemovalDialog> createState() => _RemovalDialogState();
}

class _RemovalDialogState extends State<_RemovalDialog> {
  final controller = TextEditingController();
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EditorDialog(
    title: widget.title,
    icon: widget.restore ? Icons.restore_outlined : Icons.delete_outline,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('رجوع'),
      ),
      FilledButton(
        style: widget.restore
            ? null
            : FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
        onPressed: () {
          if (form.currentState!.validate()) {
            Navigator.pop(context, controller.text.trim());
          }
        },
        child: Text(widget.confirmLabel),
      ),
    ],
    child: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.description),
          if (widget.needsReason) ...[
            const SizedBox(height: 16),
            TextFormField(
              controller: controller,
              maxLength: 300,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'السبب'),
              validator: (v) =>
                  (v ?? '').trim().length < 3 ? 'اكتب سببًا واضحًا' : null,
            ),
          ],
        ],
      ),
    ),
  );
}
