import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_stock/features/reports/data/file_report_exporter.dart';
import 'package:smart_stock/features/reports/domain/report_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FileReportExporter exporter;
  const report = ReportData(
    title: 'تقرير الصلاحية',
    subtitle: 'متجر الاختبار',
    headers: ['المنتج', 'الباركود', 'الانتهاء'],
    rows: [
      ['حليب طبيعي', '=1+1', '2026/12/29'],
      ['تمر المدينة', '6280002', '2027/01/15'],
    ],
  );
  setUpAll(() async {
    final loader = FontLoader('Cairo')
      ..addFont(rootBundle.load('assets/fonts/Cairo.ttf'));
    await loader.load();
    await Directory('.local/design/exports').create(recursive: true);
  });
  setUp(() => exporter = FileReportExporter());
  test(
    'Excel keeps Arabic and treats formula-looking barcodes as text',
    () async {
      final file = await exporter.export(report, ExportFormat.excel);
      final book = Excel.decodeBytes(file.bytes);
      final sheet = book.tables['التقرير']!;
      expect(sheet.isRTL, true);
      expect(sheet.rows[3][1]!.value, isA<TextCellValue>());
      expect(sheet.rows[3][1]!.value.toString(), '=1+1');
      expect(sheet.rows.length, 5);
      final archive = ZipDecoder().decodeBytes(file.bytes);
      final xml = archive.files
          .where((f) => f.name.contains('worksheets/sheet'))
          .map((f) => utf8.decode(f.content))
          .join();
      expect(xml.contains('<f>'), false);
      await File('.local/design/exports/expiry.xlsx').writeAsBytes(file.bytes);
    },
  );
  test('PDF with bundled Arabic font is a real document', () async {
    final file = await exporter.export(report, ExportFormat.pdf);
    expect(ascii.decode(file.bytes.take(5).toList()), '%PDF-');
    expect(file.bytes.length, greaterThan(1000));
    await File('.local/design/exports/expiry.pdf').writeAsBytes(file.bytes);
  });
  test('image export retains all rows across numbered pages', () async {
    final data = ReportData(
      title: report.title,
      headers: report.headers,
      rows: List.generate(40, (i) => ['منتج $i', '628$i', '2027/01/01']),
    );
    final file = await exporter.export(data, ExportFormat.image);
    expect(file.extension, 'zip');
    final images = ZipDecoder().decodeBytes(file.bytes).files;
    expect(images.length, greaterThan(1));
    expect(images.every((f) => f.name.endsWith('.png')), true);
    await File('.local/design/exports/expiry.png')
        .writeAsBytes(images.first.content);
  });
  test('mismatched report columns are rejected', () async {
    await expectLater(
      exporter.export(
        const ReportData(
          title: 'invalid',
          headers: ['a'],
          rows: [
            ['a', 'b'],
          ],
        ),
        ExportFormat.excel,
      ),
      throwsFormatException,
    );
  });
}
