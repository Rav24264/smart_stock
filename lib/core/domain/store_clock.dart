/// The current release operates a store in Asia/Riyadh (UTC+3, no DST).
DateTime storeDate({DateTime? utcNow}) {
  final now = (utcNow ?? DateTime.now()).toUtc().add(const Duration(hours: 3));
  return DateTime(now.year, now.month, now.day);
}
