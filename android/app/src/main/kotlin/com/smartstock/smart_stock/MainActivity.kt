package com.smartstock.smart_stock

import android.app.Activity
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Intent
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var bytes: ByteArray? = null
    private var requireDrive = false
    private var reading = false
    private var cancelRead: (() -> Unit)? = null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,"smart_stock/documents").setMethodCallHandler { call,result ->
            when(call.method) {
                "save", "open", "backup" -> {
                    if(pending != null) { result.error("BUSY","أغلق نافذة الملفات الحالية أولًا",null); return@setMethodCallHandler }
                    val payload=call.argument<ByteArray>("bytes")
                    val name=call.argument<String>("name") ?: "SmartStock.json"
                    if(call.method=="backup" && Build.VERSION.SDK_INT>=29) {
                        if(payload==null) { result.error("EMPTY","لا توجد بيانات للحفظ",null); return@setMethodCallHandler }
                        Thread {
                            var uri: Uri?=null
                            try {
                                val values=ContentValues().apply {
                                    put(MediaStore.MediaColumns.DISPLAY_NAME,name)
                                    put(MediaStore.MediaColumns.MIME_TYPE,"application/json")
                                    put(MediaStore.MediaColumns.RELATIVE_PATH,"Download/Expire/Backup")
                                    put(MediaStore.MediaColumns.IS_PENDING,1)
                                }
                                uri=contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI,values) ?: error("تعذر إنشاء الملف")
                                contentResolver.openOutputStream(uri!!,"w")!!.use { it.write(payload) }
                                contentResolver.update(uri!!,ContentValues().apply {put(MediaStore.MediaColumns.IS_PENDING,0)},null,null)
                                val location=uri.toString()
                                runOnUiThread { result.success(location) }
                            } catch(e:Exception) {
                                uri?.let { contentResolver.delete(it,null,null) }
                                runOnUiThread { result.error("SAVE_FAILED","تعذر حفظ النسخة على الهاتف",null) }
                            }
                        }.start()
                        return@setMethodCallHandler
                    }
                    pending=result; bytes=payload; reading=call.method=="open"; requireDrive=call.argument<Boolean>("drive")==true
                    val intent=Intent(if(reading) Intent.ACTION_OPEN_DOCUMENT else Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type=if(reading) "*/*" else call.argument<String>("mime") ?: "application/octet-stream"
                        if(!reading) putExtra(Intent.EXTRA_TITLE,name)
                        putExtra(Intent.EXTRA_LOCAL_ONLY,false)
                        addFlags(if(reading) Intent.FLAG_GRANT_READ_URI_PERMISSION else Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    }
                    try { startActivityForResult(intent,7251) } catch(e:Exception) {
                        pending=null;bytes=null;result.error("NO_PICKER","تعذر فتح منتقي الملفات",null)
                    }
                }
                "notifications" -> {
                    if(call.argument<Boolean>("enabled")==true && Build.VERSION.SDK_INT>=33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)!=android.content.pm.PackageManager.PERMISSION_GRANTED) {
                        requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),7254)
                        result.error("PERMISSION_REQUIRED","اسمح بالإشعارات ثم أعد تفعيل التنبيهات المحلية",null);return@setMethodCallHandler
                    }
                    val preferences=getSharedPreferences("expiry_local",MODE_PRIVATE)
                    if(call.argument<Boolean>("enabled")==true && !getSystemService(android.app.NotificationManager::class.java).areNotificationsEnabled()) {
                        result.error("PERMISSION_REQUIRED","فعّل إشعارات التطبيق من إعدادات أندرويد ثم أعد المحاولة",null);return@setMethodCallHandler
                    }
                    preferences.edit().putString("data",call.argument<String>("data")).putBoolean("enabled",call.argument<Boolean>("enabled")==true).apply()
                    val scheduler=getSystemService(JobScheduler::class.java)
                    val enabled=call.argument<Boolean>("enabled")==true
                    if(enabled) {
                        val current=scheduler.getPendingJob(7252)
                        val scheduled=if(current?.intervalMillis==ExpiryNotificationPolicy.CHECK_INTERVAL_MS) JobScheduler.RESULT_SUCCESS else scheduler.schedule(JobInfo.Builder(7252,ComponentName(this,ExpiryJobService::class.java)).setPeriodic(ExpiryNotificationPolicy.CHECK_INTERVAL_MS,5*60*1000L).setPersisted(true).build())
                        if(scheduled!=JobScheduler.RESULT_SUCCESS) {result.error("SCHEDULE_FAILED","تعذر جدولة تنبيهات الصلاحية المحلية",null);return@setMethodCallHandler}
                        Thread { ExpiryJobService.evaluate(this) }.start()
                    } else { scheduler.cancel(7252); ExpiryJobService.clear(this) }
                    result.success(null)
                }
                "clearNotifications" -> {
                    getSystemService(JobScheduler::class.java).cancel(7252)
                    getSharedPreferences("expiry_local",MODE_PRIVATE).edit().remove("data").putBoolean("enabled",false).apply()
                    ExpiryJobService.clear(this);result.success(null)
                }
                "notificationState" -> {
                    val p=getSharedPreferences("expiry_local",MODE_PRIVATE)
                    val same=try {org.json.JSONObject(p.getString("data","{}")!!).optString("scope")==call.argument<String>("scope")} catch(_:Exception) {false}
                    val manager=getSystemService(android.app.NotificationManager::class.java)
                    val channelAllowed=Build.VERSION.SDK_INT<26 || manager.getNotificationChannel("expiry_local")?.importance!=android.app.NotificationManager.IMPORTANCE_NONE
                    result.success(same && p.getBoolean("enabled",false) && manager.areNotificationsEnabled() && channelAllowed)
                }
                "pushChannelAllowed" -> {
                    val manager=getSystemService(android.app.NotificationManager::class.java)
                    result.success(manager.areNotificationsEnabled() && (Build.VERSION.SDK_INT<26 || manager.getNotificationChannel(call.argument<String>("channel") ?: "expiry")?.importance!=android.app.NotificationManager.IMPORTANCE_NONE))
                }
                "notificationPermission" -> result.success(getSystemService(android.app.NotificationManager::class.java).areNotificationsEnabled())
                else -> result.notImplemented()
            }
        }
    }
    @Deprecated("Flutter forwards activity results")
    override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?) {
        super.onActivityResult(requestCode,resultCode,data)
        if(requestCode!=7251) return
        val result=pending ?: return
        val payload=bytes;val isRead=reading;val drive=requireDrive
        val uri=data?.data ?: data?.clipData?.takeIf { it.itemCount==1 }?.getItemAt(0)?.uri
        if(resultCode!=Activity.RESULT_OK) {pending=null;bytes=null;result.success(null);return}
        if(uri==null) {pending=null;bytes=null;result.error("DOCUMENT_NO_URI","لم يُرجع منتقي الملفات ملفًا قابلًا للقراءة",null);return}
        val providerPackage=packageManager.resolveContentProvider(uri.authority ?: "",0)?.packageName
        if(drive && providerPackage!="com.google.android.apps.docs") {
            pending=null;bytes=null
            result.error("SELECT_DRIVE","اختر Google Drive من قائمة الأماكن. ثبّت Drive وسجّل الدخول إذا لم يظهر.",null);return
        }
        if(isRead) {readDocument(result,uri);return}
        pending=null;bytes=null
        Thread {
            try {
                    contentResolver.openOutputStream(uri,"wt")!!.use {it.write(payload ?: error("لا توجد بيانات"))}
                    runOnUiThread {result.success(uri.toString())}
            } catch(e:Exception) {runOnUiThread {result.error("DOCUMENT_FAILED",e.message ?: "تعذرت قراءة الملف أو كتابته",null)}}
        }.start()
    }

    private fun readDocument(result: MethodChannel.Result, uri: Uri) {
        val handler=Handler(Looper.getMainLooper())
        val finished=AtomicBoolean(false)
        val signal=CancellationSignal()
        val stream=AtomicReference<InputStream?>()
        lateinit var deadline: Runnable
        fun finish(value: ByteArray? = null, code: String? = null) {
            // Every completion is delivered on the UI thread, at most once.
            if(!finished.compareAndSet(false,true)) return
            handler.removeCallbacks(deadline)
            if(pending===result) {
                pending=null;bytes=null;cancelRead=null
                if(code==null) result.success(value) else result.error(code,"تعذرت قراءة ملف النسخة",null)
            }
        }
        fun cancel(code: String) {
            finish(code=code)
            Thread {
                try {signal.cancel()} catch(_:Exception) {}
                try {stream.get()?.close()} catch(_:Exception) {}
            }.start()
        }
        deadline=Runnable {cancel("DOCUMENT_TIMEOUT")}
        cancelRead={cancel("DOCUMENT_CANCELLED")}
        handler.postDelayed(deadline,BackupDocumentReader.TIMEOUT_MS)
        Thread {
            try {
                val descriptor=contentResolver.openAssetFileDescriptor(uri,"r",signal)
                    ?: throw BackupDocumentException("DOCUMENT_FAILED")
                val value=descriptor.use { asset ->
                    asset.createInputStream().use { input ->
                        stream.set(input)
                        BackupDocumentReader.read(input,cancelled={finished.get()})
                    }
                }
                runOnUiThread {finish(value=value)}
            } catch(e:Exception) {
                val code=(e as? BackupDocumentException)?.code ?: "DOCUMENT_FAILED"
                runOnUiThread {finish(code=code)}
            } finally {stream.set(null)}
        }.start()
    }

    override fun onDestroy() {
        cancelRead?.invoke()
        super.onDestroy()
    }
}
