تحديث **1.7** للمشروع الحالي بعد 1.6: اتبع [UPDATE_1_7_ACTIONS_AR.md](UPDATE_1_7_ACTIONS_AR.md). نفّذ `supabase/UPGRADE_TO_1_7.sql` كاملًا مرة واحدة ثم ثبّت APK فوق الموجود. لا تعِد الأسعار أو الحسابات أو الإشعارات. التعليمات التالية للنسخ السابقة والتأسيس.

تحديث 1.6 الحالي: نفّذ UPGRADE_TO_1_6.sql كاملًا مرة واحدة بدل مسارات الترقية القديمة أدناه؛ ثم حدّث APK واضبط الأسعار اليمنية. لا مفاتيح أو أسرار جديدة مطلوبة. راجع UPDATE_1_6_UX_YER_AR.md.

# قائمة القيم المطلوبة

- [ ] SUPABASE_URL: من Project Settings > API، موجود للمشروع super في المثال؛ قيمة عامة داخل config/app.json.
- [ ] SUPABASE_PUBLISHABLE_KEY: من API Keys > Publishable key؛ يضاف إلى config/app.json ويُمرر مع dart-define. ليس مفتاح إدارة ولا يتجاوز RLS.
- [ ] FIREBASE_ENABLED: false حتى إضافة إعداد Firebase، ثم true داخل ملف إعداد Flutter.
- [ ] Firebase Project ID: تختاره من Firebase Console؛ يجب أن يطابق ملف Android وحساب الخدمة.
- [ ] Android package: com.smartstock.smart_stock؛ يجب مطابقته عند تسجيل Firebase.
- [ ] google-services.json: تنزيل من Firebase > General > Android app؛ المسار android/app/google-services.json؛ غير مضمن في Git.
- [ ] firebase_options.dart: ينتجه FlutterFire CLI اختياريًا لإعداد منصات إضافية؛ Android في هذا المشروع يستخدم الموارد الأصلية من google-services.json. راجع دليل Firebase.
- [ ] SB_SECRET_KEY: Secret key من Supabase؛ في Edge Function Secrets فقط. تستخدم الدوال المفاتيح التلقائية المتاحة كبديل أيضًا.
- [ ] دالة register-store: عامة مع Verify JWT=OFF، حدود تسجيل داخل الكود، تنشئ pending فقط. أعِد نشر create-employee المحدثة مع JWT=ON لإنشاء موظف بكلمة مرور.
- [ ] SMTP: مطلوب لاستعادة كلمة المرور إذا استُخدمت. إنشاء أصحاب الطلبات والموظفين الحالي لا يحتاج دعوة بريدية.
- [ ] حساب مالك النظام: مستخدم من Auth ثم UID واسمك مرة واحدة في bootstrap_platform_admin. أصحاب المتاجر يسجلون من التطبيق ويحتاجون موافقته.
- [ ] تحديث قاعدة موجودة: UPGRADE_EXISTING_20261122.sql مرة واحدة؛ لا إعادة migration الأولى أو INSTALL_ALL.sql على قاعدة سبق إنشاؤها.
- [ ] FCM_SERVICE_ACCOUNT_JSON: JSON خادم خاص من Google Cloud/Firebase، في Edge Secrets فقط، بصلاحية إرسال FCM. لا يدخل التطبيق أو Git.
- [ ] CRON_SHARED_SECRET: سر عشوائي قوي ≥32 حرفًا في Edge Secrets.
- [ ] smart_stock_cron_secret: القيمة نفسها في Vault.
- [ ] smart_stock_worker_url: عنوان Edge Function الكامل في Vault؛ لا تستخدم عنوان مشروع تجريبي داخل الإنتاج.
- [ ] Android signing: keystore خاص وandroid/key.properties خارج Git، للنشر Release فقط.
- [ ] هاتف Android فعلي: إذن الكاميرا والإشعارات وخدمات Google Play والاتصال، لاختبار تكامل الباركود وFCM.

`.env.example` مرجع أسماء، ولا يقرأه التطبيق تلقائيًا. الصيغة الموصى بها للتشغيل هي JSON مع `--dart-define-from-file`. القيم العامة المضمنة في APK قابلة للاستخراج؛ الأمان الحقيقي من RLS والعمليات الآمنة، ولا يجوز تضمين أسرار الخادم.
