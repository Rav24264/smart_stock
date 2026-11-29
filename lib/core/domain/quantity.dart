String normalizeDigits(String text) {
  final normalized = StringBuffer();
  for (final code in text.trim().runes) {
    if (code >= 0x0660 && code <= 0x0669) {
      normalized.writeCharCode(code - 0x0660 + 48);
    } else if (code >= 0x06f0 && code <= 0x06f9) {
      normalized.writeCharCode(code - 0x06f0 + 48);
    } else {
      normalized.writeCharCode(code);
    }
  }
  return normalized.toString();
}

int? parseWholeQuantity(String text) => int.tryParse(normalizeDigits(text));
