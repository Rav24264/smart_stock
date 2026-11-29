import 'package:flutter_test/flutter_test.dart';
import 'package:smart_stock/core/domain/store_clock.dart';

void main() {
  test('store day crosses at Riyadh midnight regardless of phone zone', () {
    expect(
      storeDate(utcNow: DateTime.utc(2026, 12, 10, 20, 59)),
      DateTime(2026, 12, 10),
    );
    expect(
      storeDate(utcNow: DateTime.utc(2026, 12, 10, 21)),
      DateTime(2026, 12, 11),
    );
  });
}
