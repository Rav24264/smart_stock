import 'dart:async';

import 'package:flutter/services.dart';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/push_repository.dart';

NotificationDetails expiryNotificationDetails(String? title, String body) =>
    NotificationDetails(
      android: AndroidNotificationDetails(
        'expiry',
        'تنبيهات الصلاحية',
        importance: Importance.high,
        priority: Priority.high,
        styleInformation: BigTextStyleInformation(body, contentTitle: title),
      ),
    );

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
      onDidReceiveNotificationResponse: (_) => open('/alerts'),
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
    ensureCurrent();
    if (allowed != true) {
      return const PushStatus(
        enabled: false,
        message: 'قناة تنبيهات الصلاحية متوقفة في إعدادات Android. افتح إشعارات التطبيق وفعّل قناة تنبيهات الصلاحية ثم أعد الفحص.',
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
                  ),
                  payload: '/alerts',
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
        (_) => open('/alerts'),
        onError: failed,
      ),
    );
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    ensureCurrent();
    if (initial != null) open('/alerts');
    final launched = await local.getNotificationAppLaunchDetails();
    ensureCurrent();
    if (launched?.didNotificationLaunchApp == true) open('/alerts');
    return PushStatus(
      enabled: registeredToken.isNotEmpty,
      message: registeredToken.isEmpty
          ? 'لم يصدر رمز الجهاز. أعد المحاولة.'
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
