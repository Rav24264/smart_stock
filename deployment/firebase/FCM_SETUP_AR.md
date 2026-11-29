# إرسال واستقبال إشعارات الصلاحية

## الخادم

- من Google Cloud Console للمشروع نفسه افتح APIs & Services > Enabled APIs وتأكد من Firebase Cloud Messaging API.
- أنشئ حساب خدمة مخصصًا بصلاحية Firebase Cloud Messaging API Admin أو دور مخصص يحوي cloudmessaging.messages.create حسب سياسة حسابك. امتلاك مفتاح JSON وحده لا يمنح الصلاحية.
- خزّن JSON في Supabase Edge Secrets باسم FCM_SERVICE_ACCOUNT_JSON. الحقول المستعملة project_id وclient_email وprivate_key.
- الدالة send-expiration-alerts توقع JWT بـRS256 ثم تستبدله برمز OAuth قصير العمر بنطاق firebase.messaging، وترسل إلى FCM HTTP v1. لا يوجد FCM Legacy Server Key.
- خزّن CRON_SHARED_SECRET نفسه في Edge Secrets وVault. الدالة مخصصة لاستدعاء الخادم ولا تقبل جلسة Flutter بدل سر الجدولة.

## الهاتف

- يطلب التطبيق إذن الإشعارات ويسجل معرّف التسجيل الصادر من SDK في device_tokens ويراجعه عند تغير التسجيل.
- القناة Android: expiry، والاسم «تنبيهات الصلاحية». أيقونة بيضاء مستقلة موجودة في drawable/ic_stat_stock.xml.
- عند فتح التطبيق: onMessage يعرض إشعارًا محليًا. في الخلفية: Android يعرض notification payload. handler الخلفية معرف في مستوى الملف ومعلم vm:entry-point، ولا يعدل المخزون.
- عند الضغط: onMessageOpenedApp وgetInitialMessage أو الاستجابة للإشعار المحلي توجّه إلى /alerts، مع فحص صلاحيات الصفحة.
- عند تسجيل الخروج يحذف التطبيق تسجيل الجهاز من Supabase ويلغي تسجيل FCM قبل إنهاء الجلسة. إذا فشل حذف التسجيل فلن يعرض نجاح خروج مع بقاء الجهاز مرتبطًا؛ أعد المحاولة بعد الاتصال.
- يمكن للمستخدم إيقاف push داخل الإعدادات. يوقف الخادم إنشاء/حجز رسائل جديدة له، وقد تكون رسالة مقبولة لدى FCM قبل الإيقاف قيد التسليم.

## الفشل وإعادة المحاولة

السجل expiration_alerts فريد للدفعة والمرحلة. notification_deliveries فريد للتنبيه والجهاز. الحجز له مهلة 5 دقائق، ومحاولات حتى 5 مع تأخير متزايد. UNREGISTERED يحذف الجهاز غير الصالح. المهام التي استنفدت المحاولات تحتاج مراجعة السبب إداريًا قبل إعادة فتحها، ولا تمسح المحاولات تلقائيًا بلا تشخيص.

إعادة تشغيل العامل بعد قبول Google وقبل تسجيل sent قد تكرر الإرسال. tag/collapse_key يحدان من تكرار العرض، لكن لا يوجد ضمان exactly-once من HTTP/FCM. التطبيقات المغلقة طبيعيًا مدعومة؛ Force stop من إعدادات الهاتف له قيود Android الخاصة.

راجع [استقبال Flutter](https://firebase.google.com/docs/cloud-messaging/flutter/receive-messages) و[إرسال HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api).

## معرّف التسجيل في الحزمة الحالية

firebase_messaging 17.1.0 يستخدم register/onRegistered، ويرجع FID صالحًا للإرسال المباشر. اسم عمود Supabase ووسيط RPC ما زال token/p_token للتوافق مع المخطط، والحد 10..4096 يقبل FID. عامل الإرسال الحالي يستخدم حقل token الذي تقبل فيه FCM معرّفات FID خلال الانتقال؛ لا تغيّر أسماء RPC أو الجدول بسبب ذلك. قبل انتهاء دعم الانتقال يلزم نقل حقل الإرسال إلى fid مع معالجة أي تسجيل قديم إذا وُجد. [مرجع FCM الرسمي](https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages).
