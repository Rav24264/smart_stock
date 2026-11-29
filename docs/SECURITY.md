تحديث 1.9: الحذف النهائي استثناء مستقل ومقصود لمالك النظام فقط؛ أرشفة المنتج وإلغاء البيع المعتادان يبقيان التاريخ كما سبق. التطبيق لا يحمل مفتاح إدارة. purge-store يحل جلسة المستخدم عبر Auth، ولا يقبل actor من الطلب، وكل RPC خدمة يعيد فحص دور المنفذ وحجزه. لا تنفّذ دوال المراحل من العميل أو SQL المستخدم العادي.

المتجر الموقوف أو قيد الحذف يفقد الوصول في الخادم، مع حاجز معاملات ضد عمليات بدأت قبل الحذف. لا يمكن رفع ملفات جديدة تحته بعد التجميد. الحذف محدود بمعرف المتجر ومسار صوره الدقيق، وتمنع المفاتيح المركبة الربط بين متجرين. تظل هويات مالك النظام والمشتركة أو ذات المراجع الخارجية وتفضيلاتها وأجهزتها محفوظة. تعديل الموظف يغيّر اسم العضوية وصلاحياتها داخل المتجر فقط. لا تظهر تفاصيل تأكيد قديم بعد تغيير الحساب.

لا يمكن سحب نسخ هواتف غير متصلة أو ملفات Google Drive التي سبق تنزيلها. مهلة رابط صورة أو JWT لا تمنح تجاوز دوال التفويض؛ حذف الملفات فعليًا وإلغاء بيانات العضوية يمنع الطلبات الجديدة، وقد يبقى إشعار أُرسل للخدمة الخارجية قبل السحب. فحص العزل محلي؛ تأكيد تكامل Auth/Storage المستضاف بعد النشر اليدوي لم ينفذه الوكيل.

السجل السابق تاريخي:

تحديث 1.8: request_expiration_dispatch ودالة المشغلات غير قابلتين للاستدعاء المباشر من authenticated أو anon أو service_role. حالة الطلب لا تحتوي أسرارًا، وRLS يعرضها لمالك المتجر فقط. استدعاء العامل ما زال يتحقق من x-cron-secret؛ OAuth يسبق حجز العمل. التوازي محدود بخمسة والعدد بمائة، والمحاولات بعشرين مع تراجع زمني. لا تسجيل للرموز أو حساب الخدمة. missing_config/error حالة تشخيص فعلية لا نجاح إرسال وهمي.

تحديث 1.7: إجراءات الحذف تتحقق من صلاحية حالية ومعرّف متجر السجل. void_sale يتطلب sales.void ويثبت أثر إعادة الكميات مرة واحدة حتى مع تزامن الطلبات. حذف دفعة يتطلب inventory.adjust وسببًا، وحذف الموظف للمالك مع منع حذف المالك. إخفاء نشاط/تالف/تنبيه لا يمحو السجل الأصلي؛ RLS يربط التفضيل بالحساب والمتجر. حذف النسخ يقبل JSON في مجلد التطبيق بعد حل المسار الحقيقي ويرفض المسارات الخارجية. lookup_sale يرفض الحمولة null ويكشف الإيصال الملغى برمز P0002 دون إنشاء عملية جديدة.

تحديث 1.6: منع استدعاء core القديم للمنتجات والمبيعات من public/anon/authenticated/service_role. الكتابة عبر RPC يتحقق من العضوية والصلاحية والسعر المؤكد بالعملة المعلنة، ويقفل صفوف المنتجات قبل البيع. lookup_sale يستعيد إيصال الطلب السابق للفاعل والحمولة نفسيهما أو يتحقق من sales.create دون أي بيع جديد. لا FX أو تغيير لإجماليات التاريخ. ملفات الأسرار والتوقيع لا تدخل حزمة النشر.

# Security model

An idempotent replay with the same authenticated actor, key and exact payload may return that actor's already committed receipt even after sales permission is revoked. It performs no stock mutation. Creating any new sale always requires current permission. An uncertain pending request is retained across later validation/permission errors to prevent an unsafe fresh sale after an ambiguous network result.

The client contains only the publishable key; it is not a privileged credential. Access depends on Auth JWT, active store membership, RLS and permission-checked RPCs. All tenant tables have RLS. Direct client writes to ledger, stock, prices, membership and alerts are revoked. No public sign-up can create a store owner.

SECURITY DEFINER functions use search_path='' and schema-qualified application references. Default PUBLIC EXECUTE is revoked. Owner bootstrap is not executable by authenticated/service_role clients. Server functions have explicit service_role grants. The employee Edge Function validates the bearer JWT using Auth, validates owner membership, whitelists permissions and calls a transaction that rechecks ownership. The server key is never accepted from request input.

Store registration is a public Edge endpoint (Verify JWT off) with input checks and atomic global/IP/email rate budgets; it creates only a pending application, never a membership or system role. Passwords go to Auth Admin createUser and are not stored in application tables or logs. Email is administratively confirmed to support the requested password-based flow; that does not prove mailbox ownership. Only platform_admins can approve, in a locked SQL transaction. Bootstrap of the first system owner is SQL-admin-only. Client-supplied role/status/metadata cannot approve a request. Existing store owners are preserved during upgrade.

The scheduler has no user JWT. Its worker also has Verify JWT off and requires a dedicated secret via header. create-employee keeps Verify JWT on and verifies the caller and store ownership; it creates password-based employee accounts without email invitations. Vault stores the outbound secret and endpoint; Git SQL contains names only. FCM uses a private server service account and short-lived OAuth tokens. Cloud-side secret rotation and key management remain operator duties.

Storage images are private, store-prefixed and MIME/size constrained. Signed links are short-lived bearer URLs and should not be shared publicly. Financial fields are NUMERIC, quantities constrained and audited, and history is preserved. No inventory mutation occurs from push notifications or from a device cache.

Device registration is associated with the logged-in user and removed on logout; each queued send rechecks active membership and alerts permission. Registration errors are visible. There is still a narrow race between authorization checks/queue claiming and an in-flight send during revocation, as with any external service call.

Use production SMTP for password recovery, strong passwords, least-privilege Google IAM and backups. Test restore and permissions on a staging project before real sales. Auth account creation and database attachment are not a distributed transaction; compensation is attempted and orphaned Auth users must be reviewed if cleanup fails. Custom URL schemes should be replaced by verified HTTPS App Links for a broad production rollout. Client role snapshots are scoped to their user identity so a stale system-owner screen cannot be displayed to the next signed-in user.


## SQLite ونسخ بيانات الصلاحية

قاعدة الكتالوج المحلية في مساحة التطبيق الخاصة، وكل استعلام ومهمة رفع مقيدان بنطاق المشروع والمستخدم والمتجر. الخروج أو تغير المستخدم يوقف تنبيهات الجهاز ويقفل واجهته للحساب السابق؛ تبقى السجلات محفوظة للاستعادة عند عودة الحساب نفسه. صلاحية الخادم لا تستنتج من النطاق المحلي؛ RLS والدالة تعيدان التحقق عند المزامنة. لا يمكن محو نسخة جهاز غير متصل عن بعد بمجرد سحب الصلاحية.

نسخ JSON تحتوي بيانات المنتجات ودفعات الصلاحية المحفوظة محليًا فقط. تحقق البصمة لكشف التلف وليس لتشفير البيانات أو إثبات صاحبها. بيانات الاستعادة تفحص قبل كتابة معاملة SQLite، ويُرفض متجر أو مشروع مختلف. ملفات الهاتف وDrive اختيار صريح للمستخدم، ومزود Drive يتحقق من ملكية حزمة تطبيقه. لا تتضمن النسخ رموز الجلسات أو مفاتيح الإدارة أو بيانات الحسابات أو سجلات البيع.

تحديث 1.4: العرضان الموحّدان security_invoker، وكتابة sync_catalog_entry لا تقبل إنشاء كمية مخزون من نسخة الصلاحية. قفل معرف الدفعة يسبق تحديد الهوية لمنع سباق إنشاء معرف واحد، ويُرفض نقل دفعة لباركود مختلف. يرفع تعديل بيانات الصنف إصدارات دفعاته لتجنب الكتابة فوق تعديل أحدث. legacy_snapshot يحتفظ بنسخة بيانات 1.3 خلال الترحيل.

تحديث 1.5: receive_tracked_batch يتطلب products.view وbatches.add ويقفل المنتج ثم سجل المتابعة، ويتحقق من الإصدار والكمية والمتجر. إعادة الطلب بالكمية نفسها لا تنشئ استلامًا ثانيًا، والكمية المختلفة تُرفض. السجلات المحوّلة لا تُبعث من استعادة قديمة. scan/review لا يكتب مخزونًا ولا يعتبر الصورة إثبات كمية أو صلاحية؛ submit_sale يظل صاحب القرار الذري مع idempotency وRLS والتدقيق.
