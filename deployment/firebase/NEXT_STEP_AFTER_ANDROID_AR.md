تحديث 1.8 بتاريخ 2026/11/26: اتبع [دليل إصلاح الإشعارات](../UPDATE_1_8_NOTIFICATIONS_AR.md) من مجلد deployment. تحتاج ترقية SQL وإعادة نشر العامل ثم تفعيل ACTIVATE_TIMELY_ALERTS.sql. نتيجة إرسال قديمة لا تثبت الجدولة أو التسليم الحالي.

# بعد ربط Android — إعداد إرسال الإشعارات

ملف Android المقدم يخص مشروع Firebase smart-stock-e6a7c والحزمة com.smartstock.smart_stock. الملف المحلي مستبعد من Git. إعداد العميل لا يحتوي بيانات اعتماد الخادم؛ تفعيل الإرسال يحتاج إعدادًا يدويًا مستقلًا.

حالة 2026/11/24: ثُبّت Release 1.2.1+4، ونجح تسجيل الجهاز. أكمل المستخدم إعداد الخادم يدويًا، وأكد وصول رسالة Firebase المباشرة ثم تنبيه مخزون من عامل Supabase. أظهرت صور الطلب رقم 2 HTTP 200 وsent=1 وfailed=0 وclaimed=1 بعد إضافة مرحلة 35 يومًا. الخطوة التالية هي تفعيل Cron كل نصف ساعة وفق دليل Supabase، ثم التحقق من أول تشغيل تلقائي. لا يلزم إعادة البناء أو migrations لهذا الإعداد.

1. ثبّت النسخة المبنية بملف Firebase، وافتح حساب متجر نشط واقبل طلب إذن الإشعارات على الهاتف. من إعدادات التطبيق افحص «تم تسجيل الجهاز». حساب مالك النظام غير المرتبط بمتجر لا يسجل جهاز تنبيهات متجر.
2. افحص التسجيل من Supabase SQL Editor دون عرض المعرّف:

```sql
select
  p.email,
  count(d.id) as registered_devices,
  max(d.updated_at) as last_registration
from public.profiles p
left join public.device_tokens d on d.user_id = p.id
where p.id in (
  select user_id from public.store_memberships where active
)
group by p.id, p.email
order by last_registration desc nulls last;
```

3. افتح Google Cloud للمشروع smart-stock-e6a7c > IAM & Admin > Service Accounts. أنشئ حسابًا مخصصًا مثل smart-stock-notifications، وامنحه Firebase Cloud Messaging API Admin، ثم أنشئ مفتاح JSON من Keys. فعّل Firebase Cloud Messaging API للمشروع إن لم تكن مفعّلة.
4. في Supabase > Edge Functions > Secrets أضف FCM_SERVICE_ACCOUNT_JSON، وقيمته محتوى JSON الخاص بحساب الخدمة كاملًا. هذا الملف للخادم ولا يدخل المشروع أو APK أو المحادثة. أضف CRON_SHARED_SECRET عشوائيًا بطول 32 حرفًا على الأقل واحتفظ به لربطه مع Vault. SB_SECRET_KEY مضبوط من مرحلة دوال الحسابات؛ راجعه دون إظهاره.
5. انشر send-expiration-alerts يدويًا من deployment/supabase/edge-functions/send-expiration-alerts/index.ts، مع Verify JWT OFF لأن الدالة تتحقق من x-cron-secret داخليًا. راجع إعداد Vault والجدولة في [دليل Supabase](../supabase/SETUP_GUIDE_AR.md) قبل تشغيل cron.
6. اختبر إرسالًا حقيقيًا من الدالة بعد إكمال الإعداد. لا تفعّل الجدولة قبل التأكد من استجابة العامل ومن ظهور الإشعار على الهاتف. لا يُعد sent إثبات تسليم؛ اختبر المفتوح والخلفية والإغلاق الطبيعي حسب VERIFICATION_AR.md.

لا تحتاج لإعادة migrations أو INSTALL_ALL لربط ملف Android. دليل SECRETS_GUIDE_AR.md يحدد موضع كل سر. لم يُنفّذ أي إعداد إنتاجي تلقائيًا.
