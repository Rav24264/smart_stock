# Release 1.9.0 — 2026/11/29

الملف: build/releases/SmartStock-1.9.0-release.apk؛ 1.9.0+15؛ com.smartstock.smart_stock؛ Android ARM64؛ 41,103,232 بايت.

SHA-256: ff7eb4c810ff6f3748a595524b71d3e12536bab684aa579eb4aa1fc65d4dc6c9

توقيع v2 بالشهادة السابقة نفسها: c8f2472070fb6c6c1ca4e4c64ce2a93f1d49d430de4ba2e3a114892908b6e600

قبل APK طبّق UPGRADE_TO_1_9.sql، وانشر purge-store وأعد نشر create-employee، حسب deployment/UPDATE_1_9_STORE_CONTROL_AR.md. ثبّت فوق الموجود دون إزالة التطبيق أو مسح بياناته. لا إعادة إعداد Firebase أو Vault أو Cron. يحافظ التحديث على الأسعار والبيانات الحالية؛ الحذف لا يبدأ إلا من مالك النظام بعد كتابة اسم المتجر وتأكيده.

نجح التحليل بلا ملاحظات و153 اختبار Flutter وتكامل محلي واحد و28 Edge و283 PostgreSQL. فُحصت هوية APK ورقمه والشهادة والإعدادات العامة وFirebase وCairo واستبعاد الأسرار وصور الاختبارات، وتأكد تضمين شاشة الإدارة وعقود RPC الجديدة. JVM لم يتغير؛ آخر 16 اختبارًا من 1.8.3.

لم ينفذ الوكيل تحديثًا أو حذفًا على Supabase الإنتاج ولا تثبيت 1.9 على الهاتف. اختبارات SQL بخدمات بديلة وEdge بطلبات وهمية. راجع قبول متجر اختبار مخصص بعد النشر، دون محو بيانات العميل. السجل السابق محفوظ في previous_release داخل release_install_verification.json.
