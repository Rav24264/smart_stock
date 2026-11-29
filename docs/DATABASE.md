تحديث SQL21 / 1.10: expiration_alerts تدعم kind=expiry/low_stock/out_of_stock مع product_id محمي بمفتاح مركب للمتجر وresolved_at لحالة المخزون. current_stock_levels يحسب الكمية القابلة للبيع عبر الدفعات غير المحذوفة وغير المنتهية، ويتجاهل الصنف الذي لم يُستلم له مخزون. refresh_stock_alert يزامن حالة لكل منتج بقفل معاملات وفهرس فريد للحالات المفتوحة. مشغلات البيع/الاستلام/التصحيح/تعديل الحد تحدث الحالة داخل المعاملة، وطلب العامل الحالي مع جدول الدقيقة يرسلها. المسح الدوري يحدّث المنتجات المنخفضة أو ذات تنبيه مفتوح بدل تكرار معالجة المنتجات السليمة.

current_notification_alerts يجمع الصلاحية والمخزون للخدمة فقط. claim_notification_deliveries يعيد النوع والنص الحالي، مع استمرار توقيع claim_deliveries القديم للتوافق. الطابور يحترم alerts.view والتفضيلات والإخفاء وحالة المتجر. لا إعادة إشعار مرسل للحالة والجهاز نفسيهما كل دقيقة؛ الصفر حالة مستقلة والتعبئة تغلقها. لا جداول جديدة، ويظل purge_store_database يحذف التنبيهات قبل المنتجات. UPGRADE_TO_1_10.sql يضيف 1.9 إن كان ناقصًا بعد 1.8 دون تغيير الأسعار أو المبيعات.

السجل السابق تاريخي:

تحديث SQL19–20 / 1.9: lifecycle للمتجر، وdisplay_name للعضوية، وget_my_store_membership لحالة الوصول الحالية. التفويض يعيد فحص العضوية والدور والحالة، ويستخدم قفل متجر مشتركًا مقابل قفل حصري للإيقاف والحذف. يحمي مشغل Storage الكتابة النهائية حتى لرفع سبق توقيعه. lookup_sale يحتاج صلاحية حالية أيضًا عند إعادة الطلب.

platform_stores يعرض ملخصات لمالك النظام دون منحه تجاوز RLS لبيانات كل متجر. set_store_active يحفظ الحالات الفردية للموظفين. begin_store_purge يتطلب اسمًا مطابقًا ويجمّد المتجر. store_purge_jobs وstore_purge_accounts محميان؛ كل مراحل التنفيذ للخدمة فقط، وتتحقق من مالك النظام وحجز العمل. حذف الجداول بمعاملة صريحة، والملفات عبر Storage API، والهويات الخاصة عبر Auth Admin API بعد حماية الحسابات المشتركة والمراجع الخارجية. يبقى سجل إداري صغير بلا اسم المتجر أو قائمة حساباته بعد الاكتمال. UPGRADE_TO_1_9.sql آمن من حذف بيانات موجودة أثناء التثبيت، ويرفض التكرار.

السجل السابق تاريخي:

تحديث SQL18 / 1.8.1: expiry_notification_message دالة خاصة تنتج عنوانًا ونصًا ومدة فعلية من تواريخ صريحة. enqueue_expiration_alerts يحدّث النص الحالي دون تغيير هوية الحدث أو حالات تسليم سابقة، وclaim_deliveries يحسب النص عند حجز المحاولة بدل تمرير نص قديم. الترقية المجمعة تقبل 1.8، وتضيف 1.8 فقط إن كانت ناقصة بعد 1.7. لا تغيير لقيم المبيعات أو المخزون أو صلاحياتها.

تحديث SQL17 / 1.8: expiration_date_snapshot في التنبيهات وقيود uniqueness للمصدر/المرحلة/التاريخ، وqueued_at في الطابور. current_expiration_alerts عرض security_invoker للخدمة يختار المرحلة الحالية والتاريخ الحالي والدفعات غير المحذوفة. لا يسقط تنبيه جهاز جديد بسبب عمر alert.created_at، وتلغى محاولات التواريخ القديمة والمخفية أو المنزوعة الصلاحية. notification_dispatch_state محمي بـRLS للمالك؛ دوال الطلب والمشغلات خاصة بالخادم، ولا يفشل حفظ المخزون إذا نقص Vault.

تحديث SQL16 / 1.7: record_hides تفضيلات إخفاء مرتبطة بالمستخدم والمتجر ومحمية بـRLS؛ لا صلاحيات كتابة مباشرة للعميل. deleted_at للعضوية والدفعة، وvoided_at/voided_by/void_reason للبيع، وصلاحية sales.void. إلغاء البيع يقفل الإيصال والمنتجات والدفعات ويعيد التخصيصات الأصلية مرة واحدة. المبلغ والعملة والإيصال تبقى كما كانت؛ لوحة التحكم تستبعد الملغى. حذف الدفعة يصفر المتبقي بحركة فاقد سالبة، وقيد يمنع إحياء كمية في دفعة محذوفة عبر كاتب قديم. حذف الموظف يبقي هويته ويوقف العضوية؛ قيد يمنع تنشيطه قبل الاستعادة.

تحديث 1.6 / SQL15: currency_revision للمتجر، selling_currency وpurchase_currency وprice_confirmed ولقطتان للسعر السعودي السابق للمنتج، وcurrency_code لكل بيع. الترحيل يحدد عملة المبيعات السابقة قبل تغيير عملة المتجر إلى YER. لا يعيد كتابة الإجماليات أو الكميات. save_product_v3 وset_product_price_yer وsubmit_sale_v2 وlookup_sale تحافظ على العزل والتدقيق ومنع التكرار. مسار النشر اليدوي UPGRADE_TO_1_6.sql يجمع التحديثات الناقصة 12–15 بعد 11.

# Database contract

18 initial application tables: stores, profiles, store_memberships, permissions, member_permissions, categories, products, inventory_batches, sales, sale_items, sale_batch_allocations, inventory_movements, store_settings, expiration_alerts, notification_preferences, device_tokens, notification_deliveries, audit_logs.

Tenant tables carry store_id and composite foreign keys prevent cross-store product/batch/sale relationships. Profile identity references Supabase Auth; memberships carry active role and separately granted permissions. There is no public owner registration. Products are archived; financial and inventory history is retained.

Authenticated clients have SELECT under RLS, with no direct stock/product/membership writes. Mutation RPCs: save_product, add_batch, submit_sale, adjust_inventory, update_employee, save_settings, register_device, remove_device, set_push_preference. dashboard exposes report aggregates only with reports.view. Server-only functions handle attaching a new employee and notification queue work. The additional registration migration adds platform_admins, store_applications and registration_rate_limits (21 tables total). bootstrap_platform_admin is SQL-admin-only; bootstrap_owner now rejects the obsolete onboarding path. review_store_application atomically creates a store and owner membership only for a system owner. Pending applicants have no tenant membership.

submit_sale acquires an advisory lock for store/key, compares the existing request/user for idempotency, locks all affected products in UUID order, then eligible batches in expiry/UUID order. The product lock serializes competing inventory RPCs. It creates sale/items/allocations/movements/audit and updates stock in one transaction; any exception rolls everything back. The ordinary barcode does not encode expiry; an explicit batch is optional. All allocations exclude dates before store_today.

Dates use Asia/Riyadh and DATE expiry. Expiry date itself remains sellable; stage zero notification occurs on that date. Stock counts include expired physical units; sellable/low/out-of-stock counts exclude expired units. Near-expiry default summary is 30 days; notification stages are owner-configurable. Today/month sales are store-calendar based; week is the last seven calendar days including today.

Alert rows are unique(batch_id,stage); delivery rows unique(alert_id,device_id). A worker uses SKIP LOCKED, lease ownership by attempt, capped retries and cancellation for zero stock/disabled or unauthorized recipients. Expiry generation is independent of an open app through Cron and the Edge worker. No distributed exactly-once claim is made for FCM.

The compatibility test creates isolated local databases and small Auth/Storage/Vault shims. It executes the unchanged schema/functions/policies files, but does not install or validate hosted pg_net, Vault, pg_cron, Auth, Storage service or Realtime delivery. Those need a genuine Supabase test project.
