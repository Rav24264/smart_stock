import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:smart_stock/features/notifications/data/firebase_push_repository.dart';

void main() {
  test(
    'stock notification has its own Android channel and safe navigation',
    () {
      final details = expiryNotificationDetails(
        'انخفاض المخزون: عصير',
        'متبقي 4 وحدات',
        stock: true,
      ).android!;
      expect(details.channelId, 'stock');
      expect(details.channelName, 'تنبيهات نفاذ المخزون');
      expect(details.importance, Importance.high);
      expect(notificationRoute('/alerts?type=stock'), '/alerts?type=stock');
      expect(notificationRoute('https://untrusted.test'), '/alerts');
    },
  );
  test('foreground notification keeps full Arabic product countdown and date in expandable text', () {
    const title = 'تنبيه صلاحية: حليب';
    const body =
        'متبقٍ 5 أيام على انتهاء الصلاحية.\nالمنتج: حليب\nتاريخ الانتهاء: 2026/12/01';
    final details = expiryNotificationDetails(title, body).android!;
    expect(details.channelId, 'expiry');
    expect(details.importance, Importance.high);
    expect(details.priority, Priority.high);
    final style = details.styleInformation! as BigTextStyleInformation;
    expect(style.bigText, body);
    expect(style.contentTitle, title);
  });
}
