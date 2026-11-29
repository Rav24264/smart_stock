import 'dart:typed_data';

enum ExportFormat { excel, pdf, image }

class ReportData {
  const ReportData({
    required this.title,
    required this.headers,
    required this.rows,
    this.subtitle = '',
  });
  final String title, subtitle;
  final List<String> headers;
  final List<List<String>> rows;
  void validate() {
    if (headers.isEmpty || rows.any((r) => r.length != headers.length)) {
      throw const FormatException('أعمدة التقرير غير متطابقة');
    }
    if (rows.length > 50000) {
      throw const FormatException('صفّ التقرير إلى أقل من 50000 سجل للتصدير');
    }
  }
}

class ExportFile {
  const ExportFile(this.bytes, this.extension, this.mime);
  final Uint8List bytes;
  final String extension, mime;
}

abstract interface class ReportExporter {
  Future<ExportFile> export(ReportData report, ExportFormat format);
}
