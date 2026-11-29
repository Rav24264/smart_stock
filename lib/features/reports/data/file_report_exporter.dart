import 'dart:ui' as ui;
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:xml/xml.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../domain/report_export.dart';

class FileReportExporter implements ReportExporter {
  @override
  Future<ExportFile> export(ReportData report, ExportFormat format) async {
    report.validate();
    return switch (format) {
      ExportFormat.excel => _excel(report),
      ExportFormat.pdf => await _pdf(report),
      ExportFormat.image => await _images(report),
    };
  }

  ExportFile _excel(ReportData report) {
    final excel = Excel.createExcel();
    final sheet = excel['التقرير'];
    excel.setDefaultSheet('التقرير');
    excel.delete('Sheet1');
    sheet.appendRow([TextCellValue(report.title)]);
    sheet.appendRow([TextCellValue(report.subtitle)]);
    sheet.appendRow(report.headers.map(TextCellValue.new).toList());
    for (final row in report.rows) {
      sheet.appendRow(row.map(TextCellValue.new).toList());
    }
    for (var c = 0; c < report.headers.length; c++) {
      sheet.setColumnWidth(c, 26);
    }
    sheet.isRTL = true;
    return ExportFile(
      _rtlWorkbook(excel.encode()!),
      'xlsx',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  Uint8List _rtlWorkbook(List<int> bytes) {
    // Set the OOXML flag after Excel 4 has materialized its lazy worksheets.
    final input = ZipDecoder().decodeBytes(bytes), output = Archive();
    for (final file in input.files) {
      if (file.isFile &&
          file.name.startsWith('xl/worksheets/sheet') &&
          file.name.endsWith('.xml')) {
        final document = XmlDocument.parse(utf8.decode(file.content));
        var views = document.findAllElements('sheetViews').firstOrNull;
        if (views == null) {
          views = XmlElement(XmlName('sheetViews'));
          document.rootElement.children.insert(0, views);
        }
        var view = views.findElements('sheetView').firstOrNull;
        if (view == null) {
          view = XmlElement(XmlName('sheetView'), [
            XmlAttribute(XmlName('workbookViewId'), '0'),
          ]);
          views.children.add(view);
        }
        view.setAttribute('rightToLeft', '1');
        final content = utf8.encode(document.toXmlString());
        output.addFile(ArchiveFile(file.name, content.length, content));
      } else {
        output.addFile(file);
      }
    }
    return Uint8List.fromList(ZipEncoder().encode(output)!);
  }

  Future<ExportFile> _pdf(ReportData report) async {
    final font = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo.ttf'));
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        theme: pw.ThemeData.withFont(base: font, bold: font),
        textDirection: pw.TextDirection.rtl,
        maxPages: 5000,
        header: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(report.title, style: pw.TextStyle(fontSize: 18)),
            pw.Text(report.subtitle, style: const pw.TextStyle(fontSize: 9)),
            pw.SizedBox(height: 12),
          ],
        ),
        footer: (c) => pw.Text(
          '${c.pageNumber} / ${c.pagesCount}',
          style: const pw.TextStyle(fontSize: 8),
        ),
        build: (_) => report.rows.any((r) => r.any((v) => v.length > 200))
            ? _longPdfRows(report)
            : [
                pw.TableHelper.fromTextArray(
                  headers: report.headers.reversed.toList(),
                  data: report.rows.map((r) => r.reversed.toList()).toList(),
                  cellStyle: const pw.TextStyle(fontSize: 8),
                  headerStyle: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                  ),
                  headerDecoration: const pw.BoxDecoration(
                    color: PdfColors.grey200,
                  ),
                  cellAlignment: pw.Alignment.centerRight,
                ),
              ],
      ),
    );
    return ExportFile(await doc.save(), 'pdf', 'application/pdf');
  }

  List<pw.Widget> _longPdfRows(ReportData report) {
    final output = <pw.Widget>[];
    for (var r = 0; r < report.rows.length; r++) {
      output.add(
        pw.Text(
          'السجل ${r + 1}',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
      );
      for (var c = 0; c < report.headers.length; c++) {
        final points = '${report.headers[c]}: ${report.rows[r][c]}'.runes
            .toList();
        for (var offset = 0; offset < points.length; offset += 600) {
          output.add(
            pw.Paragraph(
              text: String.fromCharCodes(points.skip(offset).take(600)),
              style: const pw.TextStyle(fontSize: 9),
            ),
          );
        }
      }
      output.add(pw.SizedBox(height: 12));
    }
    return output;
  }

  Future<ExportFile> _images(ReportData report) async {
    final archive = Archive();
    Uint8List? single;
    var page = 0;
    late ui.PictureRecorder recorder;
    late ui.Canvas canvas;
    double y = 140;
    const width = 1600, height = 2400;
    ui.Paragraph paragraph(String value, double size) =>
        (ui.ParagraphBuilder(
                ui.ParagraphStyle(
                  textDirection: ui.TextDirection.rtl,
                  fontFamily: 'Cairo',
                  fontSize: size,
                ),
              )
              ..pushStyle(ui.TextStyle(color: const ui.Color(0xff16343c)))
              ..addText(value))
            .build()
          ..layout(const ui.ParagraphConstraints(width: 1520));
    void start() {
      recorder = ui.PictureRecorder();
      canvas = ui.Canvas(recorder);
      canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
      final heading = paragraph('${report.title} • ${page + 1}', 30);
      canvas.drawParagraph(heading, const ui.Offset(40, 20));
      heading.dispose();
      final subtitle = paragraph(report.subtitle, 18);
      canvas.drawParagraph(subtitle, const ui.Offset(40, 80));
      subtitle.dispose();
      y = 140;
    }

    Future<void> finish() async {
      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!
          .buffer
          .asUint8List();
      image.dispose();
      picture.dispose();
      single = bytes;
      page++;
      archive.addFile(
        ArchiveFile(
          'SmartStock-${page.toString().padLeft(4, '0')}.png',
          bytes.length,
          bytes,
        ),
      );
    }

    Future<void> paint(String value, double size) async {
      final text = paragraph(value, size);
      double offset = 0;
      while (offset < text.height) {
        final available = height - 50 - y;
        if (available < 40) {
          await finish();
          if (page >= 500) {
            throw const FormatException(
              'التقرير يتجاوز 500 صورة. قسّمه باستخدام التصفية أو استخدم Excel.',
            );
          }
          start();
          continue;
        }
        final amount = (text.height - offset).clamp(0.0, available);
        canvas.save();
        canvas.clipRect(ui.Rect.fromLTWH(40, y, 1520, amount));
        canvas.drawParagraph(text, ui.Offset(40, y - offset));
        canvas.restore();
        offset += amount;
        y += amount;
      }
      y += 12;
      text.dispose();
    }

    start();
    for (var index = 0; index < report.rows.length; index++) {
      await paint('السجل ${index + 1}', 25);
      for (var c = 0; c < report.headers.length; c++) {
        await paint('${report.headers[c]}: ${report.rows[index][c]}', 22);
      }
      y += 20;
    }
    await finish();
    return page == 1
        ? ExportFile(single!, 'png', 'image/png')
        : ExportFile(
            Uint8List.fromList(ZipEncoder().encode(archive)!),
            'zip',
            'application/zip',
          );
  }
}
