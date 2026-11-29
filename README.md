# Smart Stock

تتتطبيق Android عربي لإدارة منتجات السوبرماركت ودفعات المخزون والصلاحية والمبيعات بالباركود، مع صلاحيات موظفين وتقارير وتنبيهات. مبني باستخدام Flutter وMaterial 3 وRiverpod وGoRouter وSupabase وFirebase وSQLite. البيانات فعلية من المستخدم والخدمات؛ لا يوجد وضع تجريبي ببيانات مختلقة.

ابدأ بـ[دليل النشر العربي](deployment/START_HERE_AR.md)، ثم [قائمة الإعدادات](deployment/CONFIGURATION_CHECKLIST_AR.md) و[ترتيب النشر](deployment/DEPLOYMENT_ORDER_AR.md). اقرأ [القيود والتحقق غير المكتمل](docs/KNOWN_LIMITATIONS.md) قبل تشغيل متجر حقيقي.

الإصدار الحالي **1.10.0+16**: بيانات منتج أساسية دون إضافة صورة، وإشعارات انخفاض ونفاد المخزون مع فصلها عن الصلاحية داخل التطبيق وAndroid. يحفظ البيانات القديمة ويمنع التكرار الدوري ويعيد التهيئة بعد التعبئة. اجتاز التحليل و156 Flutter وتكاملًا و29 Edge و308 PostgreSQL محليًا. [دليل النشر والاختبار](deployment/UPDATE_1_10_STOCK_ALERTS_AR.md).

حل التحميل والكاش وشعار البداية في [دليل الأداء](docs/PERFORMANCE_CACHE_AR.md).

## التشغيل

الأداة التي اختبر بها المشروع: Flutter 3.50.0 Stable وDart 3.14.0. Android compileSdk 37 مطلوب للإشعارات المحلية؛ Gradle ينزل المنصة عند توفر الرخص والاتصال. استخدم JDK الذي توصي به نسخة Flutter/Android Studio وراجع flutter doctor.

```powershell
Copy-Item config/app.example.json config/app.json
# أدخل Publishable key في الملف. لا تدخل Secret key.
flutter pub get
flutter run --dart-define-from-file=config/app.json
```

بدون المفتاح تظهر شاشة الإعداد. Firebase اختياري عند البناء الأول: أضف ملفك android/app/google-services.json ثم FIREBASE_ENABLED=true حسب الدليل، ولا تدّعِ نجاح push قبل الاختبار على الهاتف.

## المكونات

- التسجيل بانتظار الموافقة، ومراجعة مالك النظام، والدخول واستعادة/تعيين كلمة المرور وإنشاء الموظفين بالبريد وكلمة المرور، وتعطيل العضويات وصلاحيات مفصلة.
- منتجات وتصنيفات وصور خاصة وأرشفة، ودفعات متعددة للباركود نفسه.
- بيع متعدد المنتجات مع FEFO أو اختيار الدفعة، معاملة SQL ذرية وقفل مخزون ومفتاح منع تكرار محفوظ محليًا.
- تالف وفاقد وتصحيحات مع سبب وفاعل وسجل حركات وتدقيق.
- لوحة تحكم ورسوم بيانية وتقارير قابلة للبحث والتصفية وتنبيهات صلاحية.
- FCM أمامي/خلفي وتسجيل جهاز وتوجيه من الإشعار، وعامل مجدول مستقل عن فتح التطبيق.
- واجهة RTL وخط Cairo مضمن ووضع فاتح/داكن وتخطيط متجاوب.
- تسجيل ومتابعة دفعات الصلاحية ضمن المنتجات، مع SQLite للعمل محليًا، وتنبيهات Android ومزامنة تكشف التعارض ونسخ واستعادة وتصدير.

## الاختبار والبناء

```powershell
dart format .
flutter analyze
flutter test
flutter test integration_test/stock_flow_test.dart -d flutter-tester
flutter build apk --debug
python tools/sync_deployment.py
python tools/verify_package.py
```

ملف APK التجريبي، عند نجاح البناء، في build/app/outputs/flutter-apk/app-debug.apk. بناء Release يتطلب توقيعك الخاص وconfig/app.json. راجع [الاختبارات الفعلية](docs/TESTING.md) ولا تعتبر Mock دليل اتصال حقيقي.

## النشر اليدوي

SQL المجمع في deployment/supabase/INSTALL_ALL.sql، والأجزاء في sql/، وmigration مكافئة في supabase/migrations/. هذا **تأسيس لقاعدة فارغة فقط**. لا تجمع تنفيذ المثبت مع تنفيذ migration أو الملفات المنفصلة. الدوال في supabase/functions/ ونسخة مستقلة جاهزة للوحة التحكم في deployment/supabase/edge-functions/.

التسجيل: صاحب السوبرماركت يرسل بياناته من صفحة الدخول وتظهر «بانتظار الموافقة». مالك النظام يعتمد الطلب من التطبيق، وبعدها يستطيع صاحب المتجر الدخول وإنشاء موظفيه ببريد وكلمة مرور. إنشاء مالك النظام الأول فقط من Auth Dashboard ثم bootstrap_platform_admin. لقاعدة super التي أنشأتها سابقًا طبق UPGRADE_EXISTING_20261122.sql، وليس المثبت الأول مرة ثانية. التفاصيل في [دليل التسجيل والموافقة](deployment/REGISTRATION_APPROVAL_AR.md).

لم يُستخدم MCP ولم يُغيّر إعداد Supabase إداريًا تلقائيًا. المستخدم أكد نجاح حساب مالك النظام وتسجيل متجر وإنشاء موظفين بعد النشر اليدوي. إعداد Android الحقيقي والتوقيع موجودان محليًا ومستبعدان من Git؛ نجح تسجيل جهاز الإشعارات من التطبيق. إرسال الإشعارات يحتاج إعداد حساب الخدمة واختبار التسليم كما في [الخطوة التالية](deployment/firebase/NEXT_STEP_AFTER_ANDROID_AR.md). تحديث العميل 1.2.1 يكتفي بتحديث APK دون تعديل SQL.

تفاصيل التصميم: [المعمارية](docs/ARCHITECTURE.md)، [أنماط التصميم](docs/DESIGN_PATTERNS.md)، [الحالة](docs/STATE_MANAGEMENT.md)، [القاعدة](docs/DATABASE.md)، [الأمان](docs/SECURITY.md). ترخيص خط Cairo ضمن assets/fonts/OFL.txt؛ ترخيص المكتبات من حزمها الأصلية.
