تحديث 1.8 بتاريخ 2026/11/26: اتبع [دليل إصلاح الإشعارات](../UPDATE_1_8_NOTIFICATIONS_AR.md) من مجلد deployment. تحتاج ترقية SQL وإعادة نشر العامل ثم تفعيل ACTIVATE_TIMELY_ALERTS.sql. نتيجة إرسال قديمة لا تثبت الجدولة أو التسليم الحالي.

تحديث المشروع القائم إلى 1.5: اتبع UPDATE_1_5_SALES_AR.md، ونفّذ supabase/UPGRADE_TO_1_5.sql مرة واحدة ثم حدّث APK. لا تعِد التأسيس أو الحسابات أو الدوال. الخطوات أدناه تشمل مسار التأسيس والنسخ السابقة.

# دليل Supabase اليدوي — التسجيل بالموافقة

الإصدار 1.4 يجمع المنتجات والصلاحية. دليل تحديث المشروع القائم: [UPDATE_1_5_SALES_AR.md](../UPDATE_1_5_SALES_AR.md). المثبت المجمع للقاعدة الفارغة يتضمن 11 و12 و13 و14؛ لا تستخدمه لترقية قاعدة موجودة.

## ملفات SQL

التثبيت الأول 01..09 محفوظ دون تغيير في migration 20261121000000_initial.sql. التحديث الجديد 11_registration_approval.sql محفوظ في migration 20261122000000_registration_approval.sql. ملف 10_verification.sql للفحص فقط.

قاعدة موجودة نفذت عليها التثبيت الأول: نفذ UPGRADE_EXISTING_20261122.sql مرة واحدة فقط. قاعدة فارغة: نفذ INSTALL_ALL.sql الجديد الذي يجمع التثبيت والتحديث في معاملة واحدة. لا تنفذ النسختين، ولا تعِد تطبيق migration سبق تطبيقها. لا توجد أوامر psql مثل \i ولا حذف جداول.

python tools/sync_deployment.py يجدد المثبت والتحديث ونسخ الدوال، ويرفض تعديل migration الأولى المطبقة. python tools/verify_package.py يفحص التطابق وعقود RPC. التنفيذ اليدوي من SQL Editor لا يسجل migrations تلقائيًا في سجل CLI. قبل استخدام CLI لاحقًا افحص التطابق وسجل النسخ المطبقة فقط؛ لا db push على تاريخ غير مطابق.

## حساب مالك النظام وحساب المتجر

اتبع REGISTRATION_APPROVAL_AR.md من مجلد deployment. أنشئ مستخدم مالك النظام من Auth Dashboard ثم bootstrap_platform_admin مع UID واسمه من SQL Editor مرة واحدة. لا يستطيع صاحب متجر أو موظف تنفيذ bootstrap أو تعديل platform_admins.

صاحب المتجر يكتب بياناته من شاشة الدخول عبر «تسجيل متجر جديد». التسجيل ينشئ Auth user وprofile وطلب pending فقط، دون store أو membership. تظهر «بانتظار الموافقة». عند موافقة مالك النظام من التطبيق، review_store_application يتحقق من صلاحية مالك النظام ويقفل صف الطلب وينشئ المتجر وعضوية owner والإعدادات والتدقيق في معاملة واحدة. الموافقة المكررة تعيد المتجر نفسه؛ لا تكرار. الطلب المرفوض لا يمنح أي وصول.

قد يحصل صاحب الطلب على جلسة Auth لعرض حالة طلبه، لكن RLS ودوال المخزون لا تمنحانه بيانات المتجر قبل الموافقة. الدور والصلاحيات ليست مأخوذة من user_metadata. العضويات الموجودة قبل التحديث محفوظة ولا تحتاج إعادة اعتماد.

## register-store

- الملف المستقل edge-functions/register-store/index.ts، والاسم register-store.
- Edge Functions > Deploy a new function > Via Editor؛ استبدل index.ts وانشره.
- Verify JWT=OFF لأنه قبل تسجيل الدخول، وليس إلغاءً للتحقق من الحسابات المحمية. المدخلات مقيدة، وكلمة المرور من 12 إلى 128 حرفًا، والتسجيل ينشئ pending فقط.
- السر المطلوب SB_SECRET_KEY في Edge Secrets؛ SUPABASE_URL توفره البيئة. يدعم الكود المفاتيح التلقائية المتاحة كبديل. لا أسرار في Flutter.
- حد إجمالي 100 محاولة/ساعة، وعنوان مصدر 10/ساعة، وبريد 3/نصف ساعة؛ العناوين/البريد في مفتاح الحد مجزأة مع مفتاح خادم. allow_store_registration خدمة فقط. عند 429 انتظر المدة؛ لا تحذف الحدود لتجاوز عطل دون تشخيص.
- إنشاء Auth بمعاملة خارج SQL يليه create_store_application؛ عند فشل SQL يحاول حذف الحساب الجديد. إذا فشل التعويض راجع الحساب اليتيم في Auth/Logs. الحساب الموجود سابقًا لا يعاد ربطه أو تغيير كلمة مروره.
- لا تأكيد بريد إضافي حسب التدفق الحالي؛ email_confirm من الخادم يهيئ الدخول لكنه لا يثبت ملكية البريد. الاعتماد من مالك النظام هو قرار السماح.

## create-employee

- الملف المستقل edge-functions/create-employee/index.ts، والاسم create-employee. أعد نشره إن كانت لديك نسخة الدعوات القديمة.
- Verify JWT=ON. الكود يتحقق من Bearer JWT عبر Auth ومن عضوية owner النشطة، ثم attach_employee يعيد فحص المالك داخل معاملة الربط.
- يستقبل store_id وfull_name وemail وpassword وpermissions. يستخدم Auth Admin createUser مع email_confirm=true. لا إرسال دعوة ولا كلمة مرور ثابتة أو تخزين كلمة مرور في جداول التطبيق.
- لا يمكن إنشاء owner أو platform_admin بواسطة هذا المسار؛ الموظف employee فقط. الصلاحيات تمر على القائمة المسموحة وقيد FK.
- SB_SECRET_KEY مطلوب على الخادم. INVITE_REDIRECT_URL لم يعد مستخدمًا لإنشاء الحسابات. SMTP يبقى للاستعادة إذا استُخدمت.
- الاختبار: مالك متجر مقبول ينشئ موظفًا ثم يدخل الموظف بالبريد وكلمة المرور المحددين. موظف أو صاحب طلب pending يجب أن يُرفض. تحقق من حقل active والصلاحيات والتعطيل.

## send-expiration-alerts وCron

- الكود في edge-functions/send-expiration-alerts/index.ts. Verify JWT=OFF لأنه استدعاء خادم بلا جلسة مستخدم؛ التحقق من x-cron-secret إلزامي في الكود.
- Secrets: SB_SECRET_KEY وCRON_SHARED_SECRET عشوائي ≥32 حرفًا وFCM_SERVICE_ACCOUNT_JSON حقيقي من Google.
- العامل يولد التنبيهات ثم يحصل على OAuth ويطالب بمهام تسليم SKIP LOCKED بمهلة 5 دقائق. يسجل sent/failed ويعيد المحاولة حتى 5 مرات، ويحذف UNREGISTERED فقط. لا ضمان exactly-once خارجي؛ قد تتكرر رسالة إذا توقف العامل بعد قبول FCM وقبل تسجيل النتيجة. tag/collapse_key يحدان من تكرار العرض.
- لا رسائل لدفعة صفرية أو مستخدم معطل أو بلا alerts.view أو أوقف push. الحدث المسجل فريد batch/stage، والتسليم فريد alert/device.

Vault: أضف smart_stock_cron_secret بالقيمة نفسها لـCRON_SHARED_SECRET، وsmart_stock_worker_url بعنوان العامل الكامل. لا تضع القيمة السرية في SQL المحفوظ أو Git. للتحقق دون القيم:

```sql
select name from vault.decrypted_secrets
where name in ('smart_stock_cron_secret','smart_stock_worker_url');
```

اختبر select public.invoke_expiration_worker(); في تشغيل مستقل، ثم بعد ثوانٍ افحص net._http_response وLogs الدالة. يبدأ pg_net بعد commit؛ نجاح الاستدعاء SQL لا يعني نجاح HTTP. بعد نجاح إشعار فعلي، شغل مرة واحدة:

```sql
select cron.schedule('smart-stock-expiration','* * * * *','select public.invoke_expiration_worker();');
```

الجدولة كل دقيقة، ويوم الصلاحية Asia/Riyadh. راجع cron.job_run_details وnet._http_response وسجلات الدالة. الإيقاف: select cron.unschedule('smart-stock-expiration');.

## Auth وStorage وRealtime

فعّل Email/password وأغلق التسجيل المباشر؛ واجهة التسجيل المخصصة تستخدم register-store. اضبط SMTP ورابط smartstock://auth-callback للاستعادة. لا تستخدم bootstrap_owner القديمة؛ أصبحت ترفض تأسيس متاجر خارج مسار الموافقة.

product-images خاص، حد 5MiB وJPEG/PNG/WebP فقط، ومسارات store-uuid/random-uuid.ext. الروابط موقعة ساعة. القراءة لمن يملك products.view، والرفع لمن يملك الإضافة/التعديل. فشل حفظ المنتج بعد رفع الصورة قد يترك ملفًا يتيمًا يراجعه المالك. لا تجعل الوعاء عامًا.

Realtime لجداول المخزون/المبيعات/العضويات كما في 08. حالة طلب التسجيل وصلاحية مالك النظام تُراجع دوريًا مع زر تحديث؛ المعاملات تتحقق دائمًا من الصلاحيات الحالية مهما تأخر تحديث الواجهة.

لا تحذف مستخدم Auth مرتبطًا بسجل مخزون أو مبيعات؛ العلاقات تحفظ التاريخ. تعطيل الموظف يوقف عضوية المتجر، وليس حسابه في خدمات أخرى. إعادة طلب بيع مؤكد بالمفتاح نفسه والمستخدم نفسه تعيد رقمه دون خصم جديد؛ بيع جديد يتطلب صلاحية حالية.

## الأعطال

خطأ جدول/دالة غير موجودة: طبق التحديث المناسب أولًا. 401 في create-employee: جلسة المستخدم أو إعداد JWT. 403: ليس مالك المتجر. 409: بريد مسجل أو كلمة مرور مرفوضة. SMTP ليس مطلوبًا لإنشاء الموظف الحالي. OAuth/FCM 401/403: إعداد حساب الخدمة/صلاحياته/المشروع. راجع Logs دون كلمات مرور أو أسرار، ثم أعد الاختبار على مشروع تجريبي.

المراجع: [Auth Admin createUser](https://supabase.com/docs/reference/javascript/auth-admin-createuser)، [حماية الدوال](https://supabase.com/docs/guides/functions/auth-headers)، [Vault](https://supabase.com/docs/guides/database/vault)، [Cron](https://supabase.com/docs/guides/cron).
