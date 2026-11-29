تحديث 1.8.1: صياغة الإشعار على الخادم من دالة SQL خاصة، وعلى Android من سياسة JVM قابلة للاختبار؛ كلاهما يستخدم تاريخ اليوم الفعلي وتاريخ الانتهاء واسم المنتج. تنسيق foreground في مهايئ Firebase عبر BigTextStyleInformation ليحافظ على النص الكامل. بقي عقد RPC للعامل كما هو، فلا يحتاج تحديث الدالة المنشورة بعد نجاح 1.8.

تحديث 1.8: أحداث PostgreSQL تطلب عامل التنبيهات بعد commit للحفظ المستحق، عبر pg_net وVault وتقييد 15 ثانية للمتجر. Cron دقيقة احتياطية بتفعيل يدوي. العامل ذو حد 100 محاولة و5 اتصالات متوازية وأولوية FCM HIGH. مفاتيح الحدث تتضمن تاريخ انتهاء الدفعة. Android يحتفظ بفحص محلي عند انقطاع الإنترنت مع سياسة زمنية مستقلة قابلة لاختبار JVM.

تحديث 1.7: features/records يجمع عقود إجراءات السجلات ومهايئ Supabase وموفري Riverpod ونوافذ التأكيد. المنطق المالي في void_sale وset_record_deleted، وتعرض الواجهة الأثر والسبب. actions_revision capability يحافظ على القراءة قبل تنفيذ الترقية اليدوية، بينما الكتابة الجديدة تحتاج RPC الفعلي. العقد لا يدعي نجاحًا عند غياب الدالة.

تحديث 1.6: شاشات العمل اليومية تستخدم عقود المستودعات عبر Riverpod، وأُضيف PriceRepository لتحديد السعر اليمني. Money يحمل رمز العملة، والكاش والطلب المعلق يحفظانه. تحقق العملة يتم في submit_sale_v2 الذري وsave_product_v3، مع منع استدعاء الكاتب الداخلي مباشرة. التقارير اليمنية لا تخلط أرشيف العملة السابقة.

# Architecture

Feature-first Clean Architecture under lib/features: auth, catalog, sales, dashboard, reports, team, notifications and settings. Each capability with external persistence has a domain contract and a data implementation. Dashboard is a presentation of the reporting domain rather than a duplicate repository. No empty layers or generated boilerplate are added.

Presentation owns screens, form input, navigation and Riverpod state. Domain owns entities/value objects, repository interfaces and use cases (Login, AddBatch, SubmitSale). Data owns Supabase queries/mappers, durable pending sale storage, Firebase and image upload adapters. core/providers.dart is the composition root. Supabase is never imported by a screen.

PostgreSQL is the authority for permissions, tenant boundaries, FEFO, price snapshots, quantity conservation, idempotency and stock mutation. Edge Functions handle pending store registration, password-based employee account creation and FCM, without another backend service. Read snapshots contain only actual prior server responses and revalidate in the background; authentication roles are not persisted for offline authorization. Sales still require the server and never report local-only success.

Money uses integer halalas in Dart and numeric(...,2) in SQL. A sale request contains product IDs/quantities and an optional actual batch. The server snapshots current product name/barcode/price. Cart totals are estimates until server confirmation.

App boot without public configuration renders a setup screen. AuthGate distinguishes unauthenticated, unlinked/inactive, recovery, pending/rejected applications, system-owner approval dashboard and active store membership. GoRouter routes are protected for usability, while RLS and secure RPCs enforce access independently. Arabic is the default locale; Cairo is bundled under OFL, Material 3 and system/light/dark themes are supported.

This SDK's installed Flutter 3.50 stable uses the official material_ui package for Material components; flutter/material.dart was reported deprecated by the analyzer. Dependencies and the lock file pin the actual compatible resolution. Flutter SDK itself is not vendored.

The 1.2.0 read path uses bounded HTTP, a scoped snapshot cache and CachedQuery AsyncNotifiers. See PERFORMANCE_CACHE_AR.md for TTL, size limits, session generation, explicit stale status and the initial online account check. No backend schema change is required.


## كتالوج موحّد 1.4

products هوية الصنف الوحيدة لكل متجر وباركود. رُبطت expiry_entries القديمة عبر product_id مع حفظ legacy_snapshot دون إتلاف الأصل. تعرض catalog_expiry_entries الدفعات الفعلية من inventory_batches ودفعات متابعة الصلاحية في إسقاط واحد، وتوفر catalog_product_index الأصناف التي لا دفعات لها بعد. كلا العرضين security_invoker ويعتمدان RLS للجداول الأصلية.

تقرأ الواجهة SQLite أولًا، مع فهرس منتجات ودفعات معزولين بالمشروع والمستخدم والمتجر. sync_catalog_entry يتحقق من الصلاحية والإصدار ومفتاح العملية، ويقفل الصنف ثم الدفعة ويكتب التدقيق ذريًا. تعديلات الصنف المشترك ترفع إصدارات دفعاته؛ تعديل الدفعة لا يغيّر كمية أو سعرًا. RPC القديمة تتجه إلى الكاتب نفسه. الواجهة لا تتصل بـSupabase مباشرة.

catalog_sync يحدّث خلفيًا مع مهلة ويعرض حالات الحفظ المحلي والتعارض والفشل. مصدر مراحل التنبيه الوحيد store_settings؛ تخزن نسخة منها للجهاز. يشمل عامل التنبيهات السحابي كلا نوعي الدفعات، ويعمل JobScheduler كاحتياط حين لا يوجد اتصال إنترنت صالح. قد يتداخل تنبيه عند تبدّل الشبكة.

## البيع متعدد الأصناف 1.5

أُلغي الاعتماد على تفضيل إخفاء أدوات البيع: الأصل إظهارها والتحكم بالصلاحية. الكتالوج نفسه يستقبل دفعات بكمية، وتُتاح تفاصيل المخزون والتالف والأرشفة الأصلية، ويبقى الصنف النافد ظاهرًا لإعادة الاستلام.

BarcodeBasket يجمع باركودات فريدة حتى 100 صنف ويمنع تضاعف العدد عبر إطارات الفيديو. MultiBarcodeScreen يكيّف mobile_scanner وقراءة صور camera/gallery على الجهاز. resolveScannedProducts يطابق الباركود بالصنف وحالة المخزون؛ لا يستنتج شكل المنتج أو عدد العبوات من الصورة. ScanReviewScreen يجمع الكمية لكل صنف قبل إضافة ذرية إلى CartController. تبقى صلاحية المخزون وأسعار البيع النهائية وFEFO والتحقق من التكرار من مسؤولية submit_sale في PostgreSQL. يُحفظ الطلب قبل الشبكة ويُعاد بمفتاحه نفسه عند نتيجة مجهولة.

receive_tracked_batch يحوّل دفعة متابعة موجودة إلى استلام مخزون مرة واحدة بقفل المنتج ثم الدفعة وبالصلاحيات الحالية. يحفظ كمية الاستلام ومرجع الدفعة الجديدة على السجل القديم، ويؤرشف سجل المتابعة ويحافظ على تاريخ الانتهاء والإنتاج والملاحظات. نقل مرجع alert يحافظ على معرف التسليم وحالته. يمنع trigger إحياء السجل القديم من نسخة قديمة بعد تحويله.
