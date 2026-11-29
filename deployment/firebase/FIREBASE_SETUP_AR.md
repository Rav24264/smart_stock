حالة 2026/11/23: استُلم ملف Android الحقيقي لمشروع smart-stock-e6a7c، وتمت مطابقة com.smartstock.smart_stock ونسخه إلى android/app/google-services.json المستبعد من Git، وتفعيل FIREBASE_ENABLED محليًا. نتيجة البناء والتثبيت والتحقق الحقيقي في docs/RELEASE_INSTALL_AR.md ضمن المشروع الكامل. هذا الربط لا يثبت إرسال إشعار قبل إعداد أسرار الخادم واختبار التسليم.

# إنشاء مشروع Firebase وإعداد Flutter

1. افتح [Firebase Console](https://console.firebase.google.com/) واختر مشروعك أو Add project. احفظ Project ID الحقيقي. المشروع المقدم لهذا التثبيت هو smart-stock-e6a7c.
2. Project settings > General > Add app > Android. أدخل `com.smartstock.smart_stock` كما هو. الاسم الظاهر Smart Stock. لا حاجة SHA-1 لدخول Supabase بالبريد، وقد يلزم لخدمات Firebase إضافية مستقبلًا.
3. نزّل google-services.json وضعه في `android/app/google-services.json`. يحتوي إعداد العميل ولا يحتوي مفتاح إدارة؛ هذه النسخة تبقي الملف خارج Git.
4. المشروع يطبق Google Services Gradle plugin عند وجود الملف فقط. يمكن بناء APK بدون Firebase، لكن لن يعمل push حتى الإعداد الحقيقي.
5. إذا أردت التوليد الرسمي بFlutterFire، ثبّت Firebase CLI وسجّل دخولك لحسابك، ثم:

```powershell
dart pub global activate flutterfire_cli
flutterfire configure --project=YOUR_REAL_PROJECT_ID --platforms=android --android-package-name=com.smartstock.smart_stock
```

استبدل YOUR_REAL_PROJECT_ID بالقيمة الصحيحة. راجع الملفات التي يولدها الأمر. ينتج lib/firebase_options.dart، وهو مستبعد من Git في هذه النسخة.

6. تهيئة Android الحالية تستخدم `Firebase.initializeApp()`، أي موارد Android الناتجة من ملف google-services.json الحقيقي؛ لا تحتاج firebase_options.dart لهذا المسار. إذا اخترت استخدام الملف المولد صراحة، استورد `firebase_options.dart` في main.dart ومرر `options: DefaultFirebaseOptions.currentPlatform`، وطبق التغيير نفسه على firebaseBackgroundHandler. لا تنشئ ملفًا وهميًا بقيم مؤقتة.
7. في config/app.json اجعل FIREBASE_ENABLED=true ثم أعد التشغيل الكامل باستخدام `flutter run --dart-define-from-file=config/app.json`.
8. سجّل الدخول وافتح إعدادات التطبيق؛ يجب ظهور تسجيل الجهاز بعد قبول الإذن. افحص سجل الجهاز من لوحة Supabase واختبر الهاتف كما في VERIFICATION_AR.md.

Firebase Core/FCM معزولان في data adapter. تشغيل التطبيق بدون إعداد Firebase يعرض حالة «غير مفعّل»؛ لا يدّعي نجاح إرسال.

المصدر الرسمي: [إضافة Firebase إلى Flutter](https://firebase.google.com/docs/flutter/setup).
