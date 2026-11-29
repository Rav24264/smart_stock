تحديث **1.10.0**: SQL `supabase/UPGRADE_TO_1_10.sql` مرة واحدة، ثم إعادة نشر `send-expiration-alerts` مع Verify JWT معطل، ثم APK فوق الموجود. يضيف SQL تحديث 1.9 تلقائيًا إن كان ناقصًا بعد 1.8. اتبع [UPDATE_1_10_STOCK_ALERTS_AR.md](UPDATE_1_10_STOCK_ALERTS_AR.md). الأدلة السابقة أدناه تاريخية أو للتأسيس.

تحديث إدارة المتاجر **1.9.0**: نفّذ SQL `supabase/UPGRADE_TO_1_9.sql` مرة واحدة، ثم انشر `purge-store` وأعد نشر `create-employee`، ثم ثبّت APK فوق الموجود دون مسح البيانات. اتبع [UPDATE_1_9_STORE_CONTROL_AR.md](UPDATE_1_9_STORE_CONTROL_AR.md). التعليمات الأقدم أدناه تاريخية أو للتأسيس.

تحديث الواجهات **1.8.4**: APK فوق الموجود دون مسح البيانات. لا SQL أو Edge جديد. اتبع [UPDATE_1_8_4_COMPACT_UI_AR.md](UPDATE_1_8_4_COMPACT_UI_AR.md). التعليمات السابقة أدناه تاريخية أو للتأسيس.

تحديث الاستعادة **1.8.3**: APK فوق الموجود دون مسح البيانات. لا SQL أو Edge جديد. أعد فحص الخطوة 11 وفق [UPDATE_1_8_3_RESTORE_AR.md](UPDATE_1_8_3_RESTORE_AR.md). التعليمات السابقة أدناه تاريخية أو للتأسيس.

تحديث الاستقرار **1.8.2**: تثبيت APK فوق التطبيق الحالي دون مسح بياناته. لا ترقية SQL جديدة لهذا الإصدار. اتبع [UPDATE_1_8_2_STABILITY_AR.md](UPDATE_1_8_2_STABILITY_AR.md)، وراجع قبول الهاتف. التعليمات السابقة أدناه للتاريخ أو التأسيس.

تحديث التسليم **1.8.1**: المستخدم أكد تشغيل 1.8 ووصول الإشعار. اتبع [UPDATE_1_8_1_DETAILED_ALERTS_AR.md](UPDATE_1_8_1_DETAILED_ALERTS_AR.md): ملف SQL للصياغة ثم APK. لا تعِد نشر العامل أو إعداد الجدولة الحالية. التعليمات التالية تاريخية أو للتأسيس.

تحديث **1.8 للإشعارات**: اتبع [UPDATE_1_8_NOTIFICATIONS_AR.md](UPDATE_1_8_NOTIFICATIONS_AR.md): ترقية SQL، ثم نشر send-expiration-alerts المحدثة، ثم تفعيل جدول الدقيقة، ثم APK. لا تعِد الحسابات أو الأسعار. التعليمات التالية تاريخية أو للتأسيس.

تحديث **1.7** للمشروع الحالي بعد 1.6: اتبع [UPDATE_1_7_ACTIONS_AR.md](UPDATE_1_7_ACTIONS_AR.md). نفّذ `supabase/UPGRADE_TO_1_7.sql` كاملًا مرة واحدة ثم ثبّت APK فوق الموجود. لا تعِد الأسعار أو الحسابات أو الإشعارات. التعليمات التالية للنسخ السابقة والتأسيس.

تحديث المشروع الحالي إلى **1.6.0**: اتبع [UPDATE_1_6_UX_YER_AR.md](UPDATE_1_6_UX_YER_AR.md). ملف SQL واحد `supabase/UPGRADE_TO_1_6.sql` ثم APK فوق النسخة الموجودة، ثم تحديد أسعار الأصناف بالريال اليمني من حساب المالك. تحفظ المبالغ السابقة بأصلها دون تحويل، وتعرض الواجهات اليمني فقط. لا تعِد الحسابات أو إعداد الإشعارات. التعليمات التالية تشمل النسخ السابقة والتأسيس.

# ابدأ هنا — Smart Stock

تحديث **1.5.0**: إعادة البيع والمخزون ومسح عدة منتجات بالكاميرا وتحديد كميات كل صنف. لمشروع super الحالي اتبع [UPDATE_1_5_SALES_AR.md](UPDATE_1_5_SALES_AR.md): ملف **supabase/UPGRADE_TO_1_5.sql** واحد ثم تحديث APK، سواء طُبّق 1.4 أم لم يُطبّق بعد تحديث التسجيل 11. الحسابات وFirebase والدوال الحالية تستمر.

إذا وصلت إلى نشر الدوال وظهر خطأ import.meta / TS1343، استخدم الملفات المصححة واتبع EDGE_FUNCTIONS_FROM_HERE_AR.md. هذا تصحيح كود الدوال فقط؛ لا تعِد SQL أو migrations بسببه.

التدفق الحالي: تسجيل صاحب المتجر من صفحة الدخول → «بانتظار الموافقة» → موافقة مالك النظام من التطبيق → الدخول وإدارة المتجر → إنشاء الموظفين بالبريد وكلمة المرور مباشرة.

## إذا كنت نفذت التثبيت السابق بالفعل

هذه حالتك إذا ظهرت 18 جدولًا في super. اتبع **REGISTRATION_APPROVAL_AR.md** بالترتيب:

1. SQL Editor: نفذ UPGRADE_EXISTING_20261122.sql مرة واحدة فقط.
2. أنشئ حساب مالك النظام من Auth أو استخدم حسابك السابق، ثم bootstrap_platform_admin من SQL Editor مع UID.
3. انشر register-store وإعداد Verify JWT=OFF، وأعد نشر create-employee وإعداد Verify JWT=ON؛ أضف SB_SECRET_KEY للخادم.
4. حدّث التطبيق وشغله بإعدادك الحقيقي، ثم جرب تسجيل متجر جديد وموافقته وإنشاء موظف.

لا تعيد INSTALL_ALL.sql ولا migration الأولى. بياناتك وعضوياتك القديمة تبقى محفوظة.

## إذا كنت تبدأ في مشروع فارغ جديد

1. Supabase Dashboard: اختر مشروعك الصحيح. المشروع المقصود super ومعرفه vlfempihesgiotjmjxlm. افحص الجداول قبل التنفيذ؛ المثبت ليس ترقية لقاعدة موجودة.
2. SQL Editor: انسخ INSTALL_ALL.sql كاملًا ونفذه مرة واحدة. يتضمن الملفات 01..09 ثم 11 و12 و13 و14؛ ملف 10 للفحص فقط. لا تنفذ معه migration أو الأجزاء المنفصلة.
3. SQL Editor: نفذ sql/10_verification.sql. توقع 23 جدول تطبيق مع RLS، وصلاحيات bootstrap مقفلة أمام العملاء. راجع الأخطاء قبل المتابعة.
4. Authentication: فعّل الدخول بالبريد وكلمة المرور، وأبقِ التسجيل العام المباشر مغلقًا. التسجيل الجديد عبر register-store فقط.
5. أنشئ حساب مالك النظام من Authentication > Users ثم استخدم bootstrap_platform_admin مرة واحدة كما في REGISTRATION_APPROVAL_AR.md.
6. Edge Secrets: ضع Secret key في SB_SECRET_KEY. انشر register-store وcreate-employee حسب الدليل. لا كلمات مرور ثابتة أو أسرار داخل Flutter.
7. انسخ config/app.example.json إلى config/app.json، وأضف Publishable key فقط. العنوان https://vlfempihesgiotjmjxlm.supabase.co موجود في المثال.
8. شغّل flutter pub get ثم flutter run --dart-define-from-file=config/app.json. غياب الإعداد يعرض شاشة إعداد واضحة. لا بيانات تجريبية.
9. جرب تسجيل متجر وانتظاره واعتماده والدخول وإنشاء موظف وصلاحياته. جرب منتجًا ودفعتين وبيعًا وتالفًا وتقريرًا في متجر اختبار قبل استخدام بيانات حقيقية.

## استعادة كلمة المرور

Authentication > URL Configuration: أضف smartstock://auth-callback إلى Redirect URLs. اضبط Custom SMTP من بيانات مزودك الحقيقي واختبر بريد الاستعادة. التسجيل وإنشاء الموظف الحاليان لا يحتاجان إرسال دعوة، لكن الاستعادة تحتاج SMTP صالحًا. لا تخترع عنوان موقع؛ استخدم نطاقك إن توفر.

## الصور والتحديثات

التثبيت أنشأ product-images خاصًا بحد 5MiB وسياسات بحسب المتجر، وأعد Realtime للجداول المعنية. لا تنشئ الوعاء أو السياسات مرتين. افتح Storage للتحقق أن Public=false، واختبر القراءة والرفع بحساب موظف مرخص وآخر غير مرخص.

## Firebase والتنبيهات المجدولة

1. Firebase Console: أنشئ/اختر مشروعًا وأضف Android باسم الحزمة com.smartstock.smart_stock. نزّل google-services.json إلى android/app/google-services.json؛ لا ملف مختلق مرفق. التفاصيل في firebase/FIREBASE_SETUP_AR.md.
2. أعد بناء التطبيق مع FIREBASE_ENABLED=true بعد الإعداد الحقيقي، واقبل الإذن على الهاتف، وتحقق من تسجيل جهازك في إعدادات التطبيق.
3. فعّل FCM HTTP v1 وأضف بيانات حساب الخدمة الآمنة إلى Edge Secrets باسم FCM_SERVICE_ACCOUNT_JSON. لا تدخلها إلى Flutter أو Git؛ راجع firebase/SECRETS_GUIDE_AR.md.
4. انشر send-expiration-alerts بكوده الموجود في edge-functions، Verify JWT=OFF لهذه الدالة لأن حمايتها x-cron-secret. أنشئ CRON_SHARED_SECRET عشوائيًا ≥32 حرفًا في Edge Secrets.
5. Vault: أضف smart_stock_cron_secret بالقيمة نفسها، وsmart_stock_worker_url بعنوان https://vlfempihesgiotjmjxlm.supabase.co/functions/v1/send-expiration-alerts.
6. SQL Editor: نفذ select public.invoke_expiration_worker(); مرة واحدة. انتظر ثواني ثم افحص net._http_response في استعلام مستقل. يجب 200، ثم راجع Logs وحالات notification_deliveries والهاتف فعليًا.
7. بعد نجاح الإشعار الحقيقي فقط، نفذ أمر cron.schedule المعلق في sql/09_cron.sql. الجدولة كل 30 دقيقة UTC ومقارنة الصلاحية بتوقيت الرياض. نجاح Cron لا يثبت نجاح HTTP أو FCM؛ افحص طبقات السجل الثلاث.
8. الإيقاف: select cron.unschedule('smart-stock-expiration');. التفاصيل في supabase/SETUP_GUIDE_AR.md وfirebase/VERIFICATION_AR.md.

## APK

شغّل flutter analyze وflutter test ثم flutter build apk --debug --dart-define-from-file=config/app.json. المخرج build/app/outputs/flutter-apk/app-debug.apk. لبناء Release أضف توقيعك الخاص وفق firebase/ANDROID_SETUP_AR.md؛ لا يُستخدم توقيع Debug بدل توقيعك.

إذا ظهر خطأ في SQL أو نشر الدوال، لا تتجاوز الخطوة التابعة له. سجل النتيجة دون كلمات مرور أو أسرار وراجع REGISTRATION_APPROVAL_AR.md وsupabase/VERIFICATION_GUIDE_AR.md. لم تُغير الخدمات الحقيقية تلقائيًا، ولا تُعتبر جاهزة قبل الاختبارات اليدوية.
