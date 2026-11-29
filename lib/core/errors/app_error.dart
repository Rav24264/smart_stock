import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/services.dart';

String errorMessage(Object error) {
  if (error is PlatformException) {
    const messages = {
      'SELECT_DRIVE': 'اختر Google Drive من قائمة الأماكن، وتأكد من تثبيته وتسجيل الدخول إليه.',
      'PERMISSION_REQUIRED': 'اسمح بإشعارات التطبيق من إعدادات Android، ثم أعد تفعيل التنبيهات المحلية.',
      'SAVE_FAILED': 'تعذر حفظ النسخة على الهاتف. تحقق من مساحة التخزين.',
      'DOCUMENT_FAILED': 'تعذرت قراءة الملف أو كتابته. تحقق من الصلاحيات والمساحة واتصال مزود الملفات.',
      'DOCUMENT_TIMEOUT': 'تأخرت قراءة ملف النسخة. تحقق من اكتمال رفعه واتصال Drive، أو نزّله إلى الهاتف ثم اختر «استعادة ملف من الهاتف».',
      'DOCUMENT_EMPTY':
          'ملف النسخة فارغ. تحقق من اكتمال حفظه أو رفعه إلى Drive.',
      'DOCUMENT_TOO_LARGE': 'النسخة أكبر من الحد المسموح 20 ميغابايت.',
      'DOCUMENT_NO_URI': 'لم تُرجع نافذة الملفات ملفًا قابلًا للقراءة. أعد الاختيار أو نزّل النسخة إلى الهاتف أولًا.',
      'DOCUMENT_CANCELLED':
          'أُغلقت قراءة النسخة. افتح صفحة النسخ وأعد اختيار الملف.',
      'NO_PICKER': 'تعذر فتح نافذة ملفات Android.',
      'BUSY': 'أغلق نافذة الملفات الحالية أولًا.',
      'SCHEDULE_FAILED':
          'تعذرت جدولة التنبيهات المحلية. أعد المحاولة من الإعدادات.',
    };
    return messages[error.code] ??
        'تعذر إتمام العملية على الهاتف. أعد المحاولة.';
  }
  if (error is TimeoutException) {
    return 'تأخر الاتصال بالخادم. تحقق من الإنترنت ثم أعد المحاولة.';
  }
  if (error is SocketException) {
    return 'لا يوجد اتصال بالخادم. تحقق من الشبكة ثم أعد المحاولة.';
  }
  if (error is FunctionException) {
    final details = error.details;
    if (details is Map && details['error'] is String) {
      return details['error'] as String;
    }
    return 'تعذر تنفيذ الطلب. تحقق من الاتصال وإعداد خدمة التسجيل.';
  }
  if (error is AuthException) {
    if (error.code == 'invalid_credentials') {
      return 'البريد أو كلمة المرور غير صحيحة';
    }
    if (error.code == 'email_not_confirmed') {
      return 'فعّل الحساب من رسالة البريد أولًا';
    }
    return 'تعذر إتمام الدخول. تحقق من الاتصال والبريد وكلمة المرور.';
  }
  if (error is PostgrestException) {
    if (['42P01', 'PGRST202', 'PGRST205'].contains(error.code)) {
      return 'يلزم تطبيق تحديث قاعدة البيانات المناسب لهذا الإصدار. راجع دليل النشر.';
    }
    if (error.code == '42501') return 'ليس لديك صلاحية لهذه العملية';
    if (error.code == '23505') return 'الباركود أو البيانات مسجلة مسبقًا';
    if (error.code == '23514' || error.code == '22P02') {
      return 'تحقق من القيم المدخلة';
    }
    if (error.code == 'P0001' || error.code == 'P0002') return error.message;
    return 'تعذر الوصول إلى البيانات. تحقق من الاتصال وإعداد المتجر.';
  }
  if (error is FormatException) return error.message;
  if (error is StateError) return error.message;
  return 'تعذر إتمام العملية. تحقق من الاتصال ثم أعد المحاولة.';
}
