import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/domain/store_clock.dart';
import '../../../core/errors/app_error.dart';
import '../../expiry/presentation/expiry_providers.dart';
import '../domain/report_export.dart';

class ReportExportButton extends ConsumerStatefulWidget {
  const ReportExportButton({super.key, required this.report});
  final ReportData report;
  @override
  ConsumerState<ReportExportButton> createState() => _ReportExportButtonState();
}

class _ReportExportButtonState extends ConsumerState<ReportExportButton> {
  bool busy = false;
  @override
  Widget build(BuildContext context) => PopupMenuButton<ExportFormat>(
    enabled: !busy,
    tooltip: 'تصدير النتائج الحالية',
    onSelected: (format) async {
      setState(() => busy = true);
      try {
        final file = await ref
            .read(reportExporterProvider)
            .export(widget.report, format);
        final saved = await ref
            .read(documentsProvider)
            .save(
              file.bytes,
              'SmartStock-${storeDate().toIso8601String().substring(0, 10)}.${file.extension}',
              file.mime,
            );
        if (saved != null && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('تم حفظ التقرير في المكان الذي اخترته'),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(errorMessage(e))));
        }
      } finally {
        if (mounted) setState(() => busy = false);
      }
    },
    itemBuilder: (_) => const [
      PopupMenuItem(value: ExportFormat.excel, child: Text('Excel')),
      PopupMenuItem(value: ExportFormat.pdf, child: Text('PDF')),
      PopupMenuItem(
        value: ExportFormat.image,
        child: Text('صور PNG • ملف ZIP للتقرير المتعدد الصفحات'),
      ),
    ],
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(busy ? Icons.hourglass_top : Icons.file_download_outlined),
          const SizedBox(width: 8),
          const Text('تصدير'),
        ],
      ),
    ),
  );
}

ReportData exportMapReport(String title, List<Map<String, dynamic>> rows) {
  const labels = {
    'id': 'المعرف',
    'name': 'المنتج',
    'quantity': 'الكمية',
    'received': 'المستلم',
    'expiration': 'الانتهاء',
    'production': 'الإنتاج',
    'supplier': 'الدفعة',
    'notes': 'الملاحظات',
    'created_at': 'التاريخ',
    'total': 'الإجمالي',
    'currency_code': 'العملة',
    'voided_at': 'وقت الإلغاء',
    'void_reason': 'سبب الإلغاء',
    'voided_by': 'من ألغى العملية',
    'sale_items': 'تفاصيل البيع',
    'kind': 'نوع الحركة',
    'reason': 'السبب',
    'action': 'الإجراء',
    'details': 'التفاصيل',
    'product_name': 'اسم المنتج',
    'barcode': 'الباركود',
    'products': 'المنتج',
    'actor_id': 'الفاعل',
    'created_by': 'المستخدم',
    'store_id': 'المتجر',
  };
  final keys = <String>{for (final row in rows) ...row.keys}.toList();
  return ReportData(
    title: title,
    subtitle:
        'Smart Stock • ${storeDate().toIso8601String().substring(0, 10)} • ${rows.length} سجل',
    headers: keys.map((k) => labels[k] ?? k).toList(),
    rows: rows
        .map(
          (r) => keys.map((k) {
            final value = r[k];
            return value == null
                ? ''
                : value is Map || value is List
                ? jsonEncode(value)
                : value.toString();
          }).toList(),
        )
        .toList(),
  );
}
