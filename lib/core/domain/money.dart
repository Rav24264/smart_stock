import 'quantity.dart';

/// Money is stored in integer minor units, with an explicit currency.
class Money {
  const Money(this.cents, {this.currency = 'SAR'});
  final int cents;
  final String currency;
  factory Money.parse(String value, {String currency = 'SAR'}) {
    final normalized = normalizeDigits(value).replaceAll('٫', '.');
    if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(normalized)) {
      throw const FormatException(
        'أدخل مبلغًا موجبًا بمنزلتين عشريتين كحد أقصى',
      );
    }
    final parts = normalized.split('.');
    if (currency != 'SAR' && currency != 'YER') {
      throw const FormatException('عملة غير مدعومة');
    }
    final cents =
        BigInt.parse(parts[0]) * BigInt.from(100) +
        BigInt.from(
          parts.length == 2 ? int.parse(parts[1].padRight(2, '0')) : 0,
        );
    // A persisted sale amount is numeric(14,2). Check before converting to a
    // native integer, where multiplication of a huge input could wrap around.
    if (cents > BigInt.from(99999999999999)) {
      throw const FormatException('المبلغ أكبر من الحد المسموح');
    }
    return Money(cents.toInt(), currency: currency);
  }
  factory Money.json(Object value, {String currency = 'SAR'}) =>
      Money.parse(value.toString(), currency: currency);
  Money operator +(Money other) {
    if (currency != other.currency) {
      throw const FormatException('لا يمكن جمع عملتين مختلفتين');
    }
    return Money(cents + other.cents, currency: currency);
  }

  Money operator *(int quantity) => Money(cents * quantity, currency: currency);
  String get decimal =>
      '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
  String get symbol => currency == 'YER' ? 'ر.ي' : 'ر.س';
  String get display {
    if (currency != 'YER') return '$decimal $symbol';
    final amount = cents % 100 == 0 ? '${cents ~/ 100}' : decimal;
    final parts = amount.split('.');
    final whole = parts.first.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (m) => '${m[1]},',
    );
    return '${parts.length == 1 ? whole : '$whole.${parts[1]}'} $symbol';
  }
}
