import '../../../core/widgets/stock_app_bar.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/domain/store_clock.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/barcode_screen.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../catalog/domain/product.dart';
import '../domain/expiry_entry.dart';
import '../domain/expiry_repository.dart';
import 'expiry_providers.dart';
import 'catalog_sync.dart';

class ExpiryEntryForm extends StatefulWidget {
  const ExpiryEntryForm({
    super.key,
    this.entry,
    this.catalogProduct,
    this.products = const [],
    this.knownEntries = const [],
  });
  final ExpiryEntry? entry;
  final CatalogProduct? catalogProduct;
  final List<Product> products;
  final List<ExpiryEntry> knownEntries;
  @override
  State<ExpiryEntryForm> createState() => _ExpiryEntryFormState();
}

class _ExpiryEntryFormState extends State<ExpiryEntryForm> {
  final form = GlobalKey<FormState>();
  late final TextEditingController name, barcode, batch, notes;
  late final Map<String, TextEditingController> details;
  DateTime? production, expiration;
  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    name = TextEditingController(text: e?.name ?? widget.catalogProduct?.name);
    barcode = TextEditingController(
      text: e?.barcode ?? widget.catalogProduct?.barcode,
    );
    batch = TextEditingController(text: e?.batchNumber);
    notes = TextEditingController(text: e?.notes);
    details = {
      for (final k in productDetailLabels.keys)
        k: TextEditingController(
          text: e?.details[k] ?? widget.catalogProduct?.details[k],
        ),
    };
    production = e?.production;
    expiration = e?.expiration;
  }

  @override
  void dispose() {
    for (final c in [name, barcode, batch, notes, ...details.values]) {
      c.dispose();
    }
    super.dispose();
  }

  void _lookup() {
    final product = widget.products
        .where((p) => p.barcode == barcode.text.trim())
        .firstOrNull;
    if (product != null) {
      name.text = product.name;
      notes.text = product.description;
      for (final k in details.keys) {
        details[k]!.text = product.details[k] ?? '';
      }
    } else {
      final local = widget.knownEntries
          .where((e) => e.barcode == barcode.text.trim())
          .firstOrNull;
      if (local != null) {
        name.text = local.name;
        for (final k in details.keys) {
          details[k]!.text = local.details[k] ?? '';
        }
      }
    }
  }

  Future<void> _date(bool isProduction) async {
    final today = storeDate();
    final picked = await showDatePicker(
      context: context,
      initialDate: (isProduction ? production : expiration) ?? today,
      firstDate: DateTime(1990),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        if (isProduction) {
          production = picked;
        } else {
          expiration = picked;
        }
      });
    }
  }

  void _save() {
    if (!form.currentState!.validate()) return;
    if (expiration == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('اختر تاريخ الانتهاء')));
      return;
    }
    final e = ExpiryEntry(
      id: widget.entry?.id ?? const Uuid().v4(),
      barcode: barcode.text.trim(),
      name: name.text.trim(),
      expiration: expiration!,
      production: production,
      batchNumber: batch.text,
      notes: notes.text,
      details: {
        for (final d in details.entries)
          if (d.value.text.trim().isNotEmpty) d.key: d.value.text.trim(),
      },
      version: widget.entry?.version ?? 0,
      origin: widget.entry?.origin ?? 'expiry',
      productId: widget.entry?.productId ?? widget.catalogProduct?.id,
      quantity: widget.entry?.quantity,
    );
    try {
      e.validate();
      Navigator.pop(context, e);
    } catch (err) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errorMessage(err))));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: StockAppBar(
      title: widget.entry != null
          ? 'تعديل الدفعة'
          : widget.catalogProduct == null
          ? 'إضافة منتج ودفعة'
          : 'إضافة دفعة',
      onBack: () => Navigator.pop(context),
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.save_outlined),
          label: const Text('حفظ'),
        ),
      ),
    ),
    body: PageBody(
      children: [
        Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const InfoBanner(
                'أدخل بيانات المنتج مرة واحدة، ثم أضف لكل دفعة تاريخ انتهائها.',
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: barcode,
                readOnly: widget.entry != null || widget.catalogProduct != null,
                maxLength: 100,
                decoration: InputDecoration(
                  labelText: 'الباركود',
                  suffixIcon:
                      widget.entry != null || widget.catalogProduct != null
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.qr_code_scanner),
                          onPressed: () async {
                            final value = await Navigator.push<String>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const BarcodeScreen(),
                              ),
                            );
                            if (value != null) {
                              barcode.text = value;
                              _lookup();
                            }
                          },
                        ),
                ),
                onFieldSubmitted: (_) => _lookup(),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'أدخل الباركود' : null,
              ),
              if (widget.products.isNotEmpty || widget.knownEntries.isNotEmpty)
                TextButton(
                  onPressed: _lookup,
                  child: const Text('تعبئة بيانات الصنف المحفوظة'),
                ),
              TextFormField(
                controller: name,
                maxLength: 160,
                decoration: const InputDecoration(labelText: 'اسم المنتج'),
                validator: (v) =>
                    (v?.trim().length ?? 0) < 2 ? 'أدخل اسم المنتج' : null,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => _date(true),
                icon: const Icon(Icons.factory_outlined),
                label: Text(
                  production == null
                      ? 'تاريخ الإنتاج (اختياري)'
                      : 'الإنتاج: ${isoDay(production!)}',
                ),
              ),
              if (production != null)
                TextButton(
                  onPressed: () => setState(() => production = null),
                  child: const Text('مسح تاريخ الإنتاج'),
                ),
              OutlinedButton.icon(
                onPressed: () => _date(false),
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  expiration == null
                      ? 'اختيار تاريخ الانتهاء'
                      : 'الانتهاء: ${isoDay(expiration!)}',
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: batch,
                maxLength: 160,
                decoration: const InputDecoration(
                  labelText: 'رقم الدفعة (اختياري)',
                ),
              ),
              TextFormField(
                controller: notes,
                maxLines: 3,
                maxLength: 4000,
                decoration: const InputDecoration(labelText: 'ملاحظات الدفعة'),
              ),
              ExpansionTile(
                title: const Text('معلومات الصنف ومحتوياته'),
                subtitle: const Text(
                  'تُسجّل من العبوة؛ قراءة الباركود لا تستنتج المكونات',
                ),
                children: [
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

class ExpiryBackupScreen extends ConsumerStatefulWidget {
  const ExpiryBackupScreen({super.key, required this.scope});
  final ExpiryScope scope;
  @override
  ConsumerState<ExpiryBackupScreen> createState() => _ExpiryBackupScreenState();
}

class _ExpiryBackupScreenState extends ConsumerState<ExpiryBackupScreen> {
  bool busy = false;
  String result = '';
  String progress = '';
  bool failed = false;
  RestorePreview? preview;
  final statusKey = GlobalKey();
  List<String> files = [];
  @override
  void initState() {
    super.initState();
    Future.microtask(_list);
  }

  Future<void> _list() async {
    try {
      final values = await ref.read(documentsProvider).localBackups();
      if (mounted) setState(() => files = values);
    } catch (e) {
      if (mounted) _report(errorMessage(e), error: true);
    }
  }

  void _report(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      result = message;
      failed = error;
    });
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: SnackBarAction(
            label: 'إغلاق',
            onPressed: () => messenger.hideCurrentSnackBar(),
          ),
        ),
      );
    _revealStatus();
  }

  void _revealStatus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = statusKey.currentContext;
      if (mounted && target != null) {
        unawaited(
          Scrollable.ensureVisible(
            target,
            alignment: 0,
            duration: const Duration(milliseconds: 250),
          ),
        );
      }
    });
  }

  Future<void> _run(
    Future<void> Function() action, {
    String message = 'جارٍ تنفيذ العملية…',
  }) async {
    if (busy) return;
    setState(() {
      busy = true;
      progress = message;
      result = '';
      failed = false;
    });
    _revealStatus();
    try {
      await action();
    } catch (e) {
      if (mounted) _report(errorMessage(e), error: true);
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await _list();
      }
    }
  }

  String _name() =>
      'SmartStock-${DateTime.now().toUtc().toIso8601String().replaceAll(RegExp('[:.]'), '-')}.json';
  Future<void> _backup(bool drive) => _run(() async {
    final data = await ref.read(expiryRepositoryProvider).backup(widget.scope);
    final docs = ref.read(documentsProvider);
    final location = drive
        ? await docs.save(data, _name(), 'application/json', drive: true)
        : await docs.saveLocal(data, _name());
    if (location != null && mounted) {
      _report(
        drive
            ? 'حُفظت النسخة في Google Drive؛ يحدد Drive اكتمال رفعها حسب الاتصال.'
            : location.startsWith('content://media/')
            ? 'حُفظت النسخة في Downloads/Expire/Backup ونسخة داخل ملفات التطبيق.'
            : 'حُفظت النسخة في المكان الذي اخترته ونسخة داخل ملفات التطبيق.',
      );
    }
  });
  Future<void> _restore({bool drive = false, String? local}) => _run(
    () async {
      setState(() => preview = null);
      final docs = ref.read(documentsProvider);
      final bytes = local == null
          ? await docs.open(drive: drive)
          : await docs
                .readLocal(local)
                .timeout(
                  const Duration(seconds: 15),
                  onTimeout: () => throw StateError(
                    'تأخرت قراءة النسخة المحفوظة على الهاتف. أعد المحاولة.',
                  ),
                );
      if (!mounted) return;
      if (bytes == null) {
        _report(
          'لم يتم اختيار ملف للاستعادة. اختر ملف نسخة Smart Stock بصيغة JSON.',
        );
        return;
      }
      if (bytes.isEmpty) {
        throw const FormatException(
          'ملف النسخة فارغ. تحقق من اكتمال حفظه أو رفعه إلى Drive.',
        );
      }
      final repo = ref.read(expiryRepositoryProvider);
      final selected = repo.preview(bytes);
      if (selected.sourceStore != widget.scope.store ||
          selected.sourceProject != widget.scope.project) {
        throw const FormatException('النسخة تخص متجرًا أو مشروعًا آخر');
      }
      setState(() => preview = selected);
      _report('تم فحص النسخة. راجع تفاصيلها قبل اختيار طريقة الاستعادة.');
    },
    message: local == null
        ? 'اختر ملف النسخة من نافذة الملفات، ثم انتظر قراءته…'
        : 'جارٍ قراءة النسخة المحفوظة وفحصها…',
  );

  Future<void> _applyRestore(RestoreMode mode) async {
    final selected = preview;
    if (busy || selected == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          mode == RestoreMode.merge
              ? 'دمج بيانات النسخة؟'
              : 'استبدال بيانات الصلاحية؟',
        ),
        content: Text(
          mode == RestoreMode.merge
              ? 'يضيف الدمج الدفعات الجديدة ويحتفظ بالسجلات الموجودة. لا تتغير المبيعات أو كميات المخزون أو الحسابات.'
              : 'ستُنشأ نسخة أمان أولًا، ثم تُستبدل بيانات متابعة الصلاحية المحلية بالنسخة المختارة. لا تُستعاد المبيعات أو الأسعار أو كميات المخزون أو الحسابات.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              mode == RestoreMode.merge ? 'تأكيد الدمج' : 'تأكيد الاستبدال',
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !identical(preview, selected)) return;
    await _run(() async {
      final docs = ref.read(documentsProvider);
      final repo = ref.read(expiryRepositoryProvider);
      if (mode == RestoreMode.replace) {
        await docs.saveLocal(
          await repo.backup(widget.scope),
          'BeforeRestore-${_name()}',
        );
      }
      await RestoreExpiryNotebook(repo)(widget.scope, selected, mode);
      if (!mounted) return;
      ref.read(catalogSyncProvider(widget.scope).notifier).localChanged();
      if (mounted) {
        setState(() => preview = null);
        _report(
          'اكتملت الاستعادة المحلية. افتح المنتجات لمراجعة البيانات والمزامنة.',
        );
      }
    }, message: 'جارٍ استعادة بيانات الصلاحية…');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: StockAppBar(
      title: 'النسخ الاحتياطي والاستعادة',
      onBack: () => Navigator.pop(context),
    ),
    body: PageBody(
      children: [
        Container(
          key: statusKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (busy) ...[
                Text(progress, key: const ValueKey('backup-progress')),
                const SizedBox(height: 10),
                const LinearProgressIndicator(),
                const SizedBox(height: 18),
              ],
              if (result.isNotEmpty) ...[
                InfoBanner(
                  result,
                  icon: failed ? Icons.error_outline : Icons.info_outline,
                  color: failed ? Theme.of(context).colorScheme.error : null,
                ),
                const SizedBox(height: 18),
              ],
              if (preview case final selected?) ...[
                SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SectionHeading('مراجعة النسخة قبل الاستعادة'),
                      Text('المتجر: ${widget.scope.name}'),
                      Text(
                        '${selected.entries.length} دفعات • ${selected.products.length} أصناف',
                      ),
                      Text('تاريخ النسخة: ${selected.createdAt}'),
                      const SizedBox(height: 12),
                      const Text(
                        'المعاينة لا تغيّر بياناتك. اختر الطريقة ثم أكّدها لتنفيذ الاستعادة.',
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: busy
                            ? null
                            : () => _applyRestore(RestoreMode.merge),
                        child: const Text('دمج البيانات'),
                      ),
                      OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => _applyRestore(RestoreMode.replace),
                        child: const Text('استبدال بيانات الصلاحية'),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() => preview = null),
                        child: const Text('إغلاق المعاينة'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ],
          ),
        ),
        const SectionHeading(
          'النسخ الاحتياطي',
          subtitle:
              'احفظ نسخة من المنتجات ودفعات الصلاحية أو استعد ملفًا سابقًا.',
        ),
        const InfoBanner(
          'النسخة تشمل بيانات الصلاحية المحلية. السجل المالي والحسابات محفوظة على الخادم.',
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: busy ? null : () => _backup(false),
          icon: const Icon(Icons.save_alt),
          label: const Text('نسخة على الهاتف • Expire/Backup'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: busy ? null : () => _backup(true),
          icon: const Icon(Icons.cloud_upload_outlined),
          label: const Text('نسخة إلى Google Drive'),
        ),
        const Text(
          'اختر Google Drive من قائمة الأماكن في نافذة الملفات. يلزم تطبيق Drive وحساب مسجّل.',
        ),
        const SizedBox(height: 24),
        const SectionHeading('استعادة نسخة سابقة'),
        OutlinedButton.icon(
          onPressed: busy ? null : () => _restore(),
          icon: const Icon(Icons.folder_open),
          label: const Text('استعادة ملف من الهاتف'),
        ),
        OutlinedButton.icon(
          onPressed: busy ? null : () => _restore(drive: true),
          icon: const Icon(Icons.cloud_download_outlined),
          label: const Text('استعادة من Google Drive'),
        ),
        const SizedBox(height: 18),
        const SectionHeading('النسخ المحفوظة على هذا الجهاز'),
        for (final file in files)
          ListTile(
            leading: const Icon(Icons.backup_outlined),
            title: Text(file.split(RegExp(r'[/\\]')).last),
            trailing: ref.read(documentsProvider) is LocalBackupDeletion
                ? IconButton(
                    tooltip: 'حذف النسخة',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: busy
                        ? null
                        : () async {
                            final yes = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('حذف النسخة المحفوظة؟'),
                                content: const Text(
                                  'يُحذف ملف النسخة من مجلد التطبيق على هذا الهاتف. لا تتغير بيانات المتجر أو النسخ المصدّرة إلى Drive.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('رجوع'),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('حذف'),
                                  ),
                                ],
                              ),
                            );
                            if (yes == true && context.mounted) {
                              await _run(() async {
                                await (ref.read(
                                  documentsProvider,
                                ) as LocalBackupDeletion).deleteLocal(file);
                                files = await ref
                                    .read(documentsProvider)
                                    .localBackups();
                                result = 'حُذفت نسخة الجهاز';
                              });
                            }
                          },
                  )
                : null,
            onTap: busy ? null : () => _restore(local: file),
          ),
      ],
    ),
  );
}
