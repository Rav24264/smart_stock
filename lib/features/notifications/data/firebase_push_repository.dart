import 'dart:async';

import 'package:flutter/services.dart';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/push_repository.dart';

NotificationDetails expiryNotificationDetails(
  String? title,
  String body, {
  bool stock = false,
}) => NotificationDetails(
  android: AndroidNotificationDetails(
    stock ? 'stock' : 'expiry',
    stock ? 'تنبيهات نفاذ المخزون' : 'تنبيهات الصلاحية',
    importance: Importance.high,
    priority: Priority.high,
    styleInformation: BigTextStyleInformation(body, contentTitle: title),
  ),
);

String notificationRoute(String? route) =>
    route == '/alerts?type=stock' ? '/alerts?type=stock' : '/alerts';

@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  // Android displays the notification payload while the app is backgrounded.
  // Inventory is never mutated from push handlers.
}

class FirebasePushRepository implements PushRepository {
  FirebasePushRepository(this.client);
  final SupabaseClient client;
  final local = FlutterLocalNotificationsPlugin();
  final subscriptions = <StreamSubscription>[];
  final _errors = StreamController<String>.broadcast();
  @override
  Stream<String> get errors => _errors.stream;
  String? token;
  int _generation = 0;
  @override
  Future<PushStatus> start(void Function(String) onOpen) async {
    final generation = ++_generation;
    final user = client.auth.currentUser?.id;
    final previous = List<StreamSubscription>.of(subscriptions);
    subscriptions.clear();
    await Future.wait(previous.map((subscription) => subscription.cancel()));
    bool current() =>
        generation == _generation && user == client.auth.currentUser?.id;
    void ensureCurrent() {
      if (!current() || user == null) {
        throw StateError('تغيّرت جلسة الحساب. أعد فحص الإشعارات بعد الدخول.');
      }
    }

    void open(String route) {
      if (current()) onOpen(route);
    }

    ensureCurrent();
    if (Firebase.apps.isEmpty) {
      return const PushStatus(
        enabled: false,
        message:
            'الإشعارات غير مهيأة. أضف إعدادات Firebase ثم أعد بناء التطبيق.',
      );
    }
    await local.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_stock'),
      ),
      onDidReceiveNotificationResponse: (response) =>
          open(notificationRoute(response.payload)),
    );
    ensureCurrent();
    const channel = AndroidNotificationChannel(
      'expiry',
      'تنبيهات الصلاحية',
      description: 'متابعة دفعات المنتجات',
      importance: Importance.high,
    );
    await local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(channel);
    await local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            'stock',
            'تنبيهات نفاذ المخزون',
            description: 'انخفاض الكمية المتاحة للبيع أو نفادها',
            importance: Importance.high,
          ),
        );
    ensureCurrent();
    final permission = await FirebaseMessaging.instance.requestPermission();
    ensureCurrent();
    if (permission.authorizationStatus == AuthorizationStatus.denied) {
      return const PushStatus(
        enabled: false,
        message: 'إذن الإشعارات مرفوض. يمكنك السماح به من إعدادات الهاتف.',
      );
    }
    final allowed = await const MethodChannel('smart_stock/documents')
        .invokeMethod<bool>('pushChannelAllowed');
    final stockAllowed = await const MethodChannel('smart_stock/documents')
        .invokeMethod<bool>('pushChannelAllowed', {'channel': 'stock'});
    ensureCurrent();
    if (allowed != true && stockAllowed != true) {
      return const PushStatus(
        enabled: false,
        message: 'قنوات التنبيهات متوقفة في إعدادات Android. فعّل تنبيهات الصلاحية أو نفاذ المخزون ثم أعد الفحص.',
      );
    }
    Future<void> save(String value) async {
      ensureCurrent();
      token = value;
      await client
          .rpc('register_device', params: {'p_token': value})
          .timeout(const Duration(seconds: 12));
      ensureCurrent();
    }

    final registered = Completer<String>();
    Object? registrationError;
    StackTrace? registrationStack;
    void failed(Object error, StackTrace stack) {
      if (!current()) return;
      _errors.add(
        'تعذر تحديث تسجيل جهاز الإشعارات. افتح الإعدادات وأعد الفحص.',
      );
      if (!registered.isCompleted) {
        registrationError = error;
        registrationStack = stack;
        // Awaited below after the platform registration call; never emit an
        // unobserved completer error while that call is still in progress.
        registered.complete('');
      }
    }

    subscriptions.add(
      FirebaseMessaging.instance.onRegistered.listen((value) {
        if (!current()) return;
        unawaited(
          save(value)
              .then((_) {
                if (!registered.isCompleted) registered.complete(value);
              })
              .catchError(failed),
        );
      }, onError: failed),
    );
    await FirebaseMessaging.instance.register().timeout(
      const Duration(seconds: 20),
    );
    ensureCurrent();
    final registeredToken = await registered.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () => '',
    );
    ensureCurrent();
    if (registrationError != null) {
      Error.throwWithStackTrace(registrationError!, registrationStack!);
    }
    subscriptions.add(
      FirebaseMessaging.onMessage.listen((message) {
        if (!current()) return;
        final n = message.notification;
        if (n != null) {
          unawaited(
            local
                .show(
                  id:
                      (message.data['alert_id'] ??
                              message.messageId ??
                              'expiry')
                          .hashCode &
                      0x7fffffff,
                  title: n.title,
                  body: n.body,
                  notificationDetails: expiryNotificationDetails(
                    n.title,
                    n.body ?? '',
                    stock:
                        message.data['kind'] == 'low_stock' ||
                        message.data['kind'] == 'out_of_stock',
                  ),
                  payload: notificationRoute(message.data['route']),
                )
                .catchError((Object _, StackTrace _) {
                  if (current()) {
                    _errors.add(
                      'تعذر عرض الإشعار على الهاتف. تحقق من إذن الإشعارات وقناة تنبيهات الصلاحية.',
                    );
                  }
                }),
          );
        }
      }, onError: failed),
    );
    subscriptions.add(
      FirebaseMessaging.onMessageOpenedApp.listen(
        (message) => open(notificationRoute(message.data['route'])),
        onError: failed,
      ),
    );
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    ensureCurrent();
    if (initial != null) open(notificationRoute(initial.data['route']));
    final launched = await local.getNotificationAppLaunchDetails();
    ensureCurrent();
    if (launched?.didNotificationLaunchApp == true) {
      open(notificationRoute(launched?.notificationResponse?.payload));
    }
    return PushStatus(
      enabled: registeredToken.isNotEmpty,
      message: registeredToken.isEmpty
          ? 'لم يصدر رمز الجهاز. أعد المحاولة.'
          : allowed != true
          ? 'تم تسجيل الجهاز. قناة الصلاحية متوقفة؛ تنبيهات المخزون مفعّلة.'
          : stockAllowed != true
          ? 'تم تسجيل الجهاز. قناة المخزون متوقفة؛ تنبيهات الصلاحية مفعّلة.'
          : 'تم تسجيل الجهاز. اختبر إشعارًا حقيقيًا للتحقق من وصوله.',
    );
  }

  @override
  Future<void> unregister() async {
    if (token != null && client.auth.currentUser != null) {
      await client.rpc('remove_device', params: {'p_token': token});
    }
    if (Firebase.apps.isNotEmpty) await FirebaseMessaging.instance.unregister();
  }

  @override
  Future<void> dispose() async {
    _generation++;
    final previous = List<StreamSubscription>.of(subscriptions);
    subscriptions.clear();
    await Future.wait(previous.map((subscription) => subscription.cancel()));
  }
}
