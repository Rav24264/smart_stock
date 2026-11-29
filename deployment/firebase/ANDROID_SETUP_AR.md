# إعداد Android وبناء APK

تحديث 2026/11/23: أُضيف Publishable key الحقيقي إلى config/app.json المحلي، وأُنشئ توقيع Release خاص بالمشروع في .local/signing/smart-stock-release.jks مع إعداداته في android/key.properties. بُني APK Release لـARM64 وثُبت على هاتف Android 14 وظهرت شاشة الدخول. احفظ نسخة آمنة من ملف التوقيع وkey.properties معًا لاستخدام التوقيع نفسه في التحديثات. كلاهما مستبعد من Git. Firebase ما زال غير مفعّل لغياب ملف إعداد المستخدم.

الحزمة com.smartstock.smart_stock. المنصة الأساسية Android، والحد الأدنى يتبع Flutter Stable ومتطلبات المكتبات؛ ملف Gradle يستخدم flutter.minSdkVersion بعد تكييف أداة Flutter. راجع build.gradle.kts الفعلي عند تحديث SDK.

الحزمة التي بُنيت وفُحصت في هذه البيئة: minSdk 24 (Android 7.0)، targetSdk 36، compileSdk 37. فحص apksigner نجح بتوقيع Debug من نوع APK Signature Scheme v2؛ هذا لا يساوي توقيع Release الخاص بك.

- AndroidManifest يتضمن INTERNET وCAMERA وPOST_NOTIFICATIONS، مع camera غير إلزامية للتثبيت ودعم الإدخال اليدوي.
- رابط التفعيل والاستعادة: smartstock://auth-callback. يتولاه Supabase/app_links، وFlutter deep linking الافتراضي معطل لتجنب اعتراض GoRouter للرابط قبل Auth.
- Google Services plugin محضر، لكنه يطبق فقط عند وجود android/app/google-services.json. ملف ناقص أو حزمة غير مطابقة سيمنع تكامل Firebase.
- التسجيل باستخدام register/onRegistered في Firebase Messaging الحالي يتطلب meta-data باسم firebase_messaging_installation_id_enabled وقيمة true داخل application في AndroidManifest.xml. الإعداد موجود في المشروع؛ حذفه يسبب API disabled عند تسجيل الجهاز. [إعداد FID الرسمي](https://firebase.google.com/docs/cloud-messaging/flutter/get-started#enable-registration-using-firebase-installation-id).
- coreLibraryDesugaring مفعّل للإشعارات المحلية. لا تزل متطلبات Gradle لإخفاء أخطاء البناء.

## البناء التجريبي

```powershell
flutter doctor -v
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --dart-define-from-file=config/app.json
```

APK في build/app/outputs/flutter-apk/app-debug.apk. البناء دون ملف إعداد يظهر شاشة «يلزم إكمال إعداد المتجر»؛ ليس نسخة متصلة بحسابك. ثبته على جهازك ثم ابنِ نسخة إعدادك الحقيقي بعد إكمال الخدمات.

## توقيع Release الخاص بك

1. أنشئ keystore خاصًا بك باستخدام keytool أو Android Studio؛ اختر كلمة مرور قوية واحفظ نسخة احتياطية خارج Git. لا توجد مفاتيح نشر مرفقة.
2. أنشئ android/key.properties (مستبعد من Git) وأدخل:

```properties
storeFile=C:/private/path/smart-stock-upload.jks
storePassword=YOUR_PRIVATE_PASSWORD
keyAlias=YOUR_ALIAS
keyPassword=YOUR_PRIVATE_PASSWORD
```

القيم أعلاه أماكن إدخال، وليست كلمات مرور فعلية. استخدم / في مسارات Windows أو escape صحيحًا، ولا تحفظ الملف ضمن مرفقات عامة.

3. شغّل `flutter build apk --release --dart-define-from-file=config/app.json`، أو appbundle عند النشر في المتجر.
4. المشروع يرفض Release إذا لم يوجد key.properties؛ لا يستخدم مفتاح debug لتوقيع إصدار تجاري.
5. اختبر APK Release نفسه: التسجيل والموافقة والاستعادة والكاميرا والتنبيهات في الأمام والخلفية والواجهة العربية، قبل توزيعه.

التوقيع المحلي الجديد يحتوي كلمة مرور عشوائية محفوظة في key.properties فقط، ولا يستخدم مفتاح Debug. عند نقل المشروع إلى جهاز آخر استعد مفتاح Release وإعداداته من نسختك الآمنة؛ لا تنشئ توقيعًا جديدًا لتحديث تثبيت قائم.

## البناء بعد اختبارات التكامل — Flutter 3.50

إذا ظهر أن GeneratedPluginRegistrant.java يحاول تسجيل IntegrationTestPlugin داخل Release بينما وحدة الاختبار غير موجودة، أعد توليد الإضافات بأوامر Flutter الكاملة: flutter pub get ثم flutter build apk --release --target-platform android-arm64 --dart-define-from-file=config/app.json. لا تستخدم --no-pub مع ملفات تسجيل قديمة من تشغيل الاختبارات، ولا تعدّل ملف GeneratedPluginRegistrant يدويًا أو تضف integration_test إلى تبعيات الإنتاج.
