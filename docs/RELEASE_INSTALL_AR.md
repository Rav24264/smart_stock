# Release 1.10.0 — 2026/11/29

build/releases/SmartStock-1.10.0-release.apk؛ 1.10.0+16؛ com.smartstock.smart_stock؛ Android ARM64؛ 41,037,700 بايت.

SHA-256: e85ef6b3e543f62cc71471d4fdb83c034d3e95c7211f1bc0fcfdf3337e032f44

توقيع v2 بالشهادة السابقة نفسها: c8f2472070fb6c6c1ca4e4c64ce2a93f1d49d430de4ba2e3a114892908b6e600

طبّق UPGRADE_TO_1_10.sql مرة واحدة ثم أعد نشر send-expiration-alerts وفق deployment/UPDATE_1_10_STOCK_ALERTS_AR.md، ثم ثبّت APK فوق الموجود دون حذف التطبيق أو مسح بياناته. الترقية تضيف 1.9 إذا لم يكن موجودًا. لا إعداد جديد لـFirebase أو Vault أو Cron.

156 Flutter وتكامل محلي و29 Edge و308 PostgreSQL والتحليل نجحت. تحقق رقم الحزمة والتوقيع وCairo والإعدادات وFirebase واستبعاد الأسرار وملفات الاختبار وإضافة integration_test. تحقق MainActivity الجديد بالبناء، ولم تُعَد آخر 16 اختبار JVM للسياسات والقارئ غير المتغيرين.

لم ينشر الوكيل على Supabase أو يختبر عرض إشعار فعلي لهذه النسخة أو يثبتها على الهاتف. القبول الحقيقي يدوي. السجل السابق في previous_release داخل release_install_verification.json.
