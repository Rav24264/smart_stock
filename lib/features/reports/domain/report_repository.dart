class DashboardData {
  const DashboardData(this.values);
  final Map<String, dynamic> values;
  String get currency => values['currency'] ?? 'SAR';
  num value(String key) => num.tryParse('${values[key] ?? 0}') ?? 0;
  List<Map<String, dynamic>> get daily =>
      List<Map<String, dynamic>>.from(values['daily_sales'] ?? []);
}

enum ReportKind { sales, inventory, nearExpiry, expired, waste, activity }

class ReportFilter {
  const ReportFilter({
    required this.kind,
    required this.from,
    required this.to,
    this.search = '',
    this.currency = 'SAR',
    this.includeDeleted = false,
  });
  final ReportKind kind;
  final DateTime from, to;
  final String search;
  final String currency;
  final bool includeDeleted;
}

abstract interface class ReportRepository {
  Future<DashboardData> dashboard(String store);
  Future<List<Map<String, dynamic>>> sales(
    String store,
    DateTime from,
    DateTime to,
  );
  Future<List<Map<String, dynamic>>> movements(
    String store,
    DateTime from,
    DateTime to, {
    bool wasteOnly = false,
  });
  Future<List<Map<String, dynamic>>> audit(
    String store,
    DateTime from,
    DateTime to,
  );
  Future<List<Map<String, dynamic>>> alerts(String store);
}
