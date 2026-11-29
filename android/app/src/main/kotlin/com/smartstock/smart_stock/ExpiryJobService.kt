package com.smartstock.smart_stock

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Notification
import android.app.job.JobService
import android.app.job.JobParameters
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import org.json.JSONObject
import java.time.LocalDate
import java.time.ZoneId

class ExpiryJobService : JobService() {
    override fun onStartJob(params:JobParameters?):Boolean {
        Thread {try {evaluate(this)} finally {jobFinished(params,false)}}.start()
        return true
    }
    override fun onStopJob(params:JobParameters?)=true
    companion object {
        fun clear(context:Context) {context.getSystemService(NotificationManager::class.java).cancel(7253)}
        @Synchronized fun evaluate(context:Context) {
            val prefs=context.getSharedPreferences("expiry_local",Context.MODE_PRIVATE)
            if(!prefs.getBoolean("enabled",false)) return
            if(Build.VERSION.SDK_INT>=33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED) return
            val manager=context.getSystemService(NotificationManager::class.java)
            if(!manager.areNotificationsEnabled()) return
            if(Build.VERSION.SDK_INT>=26) {
                manager.createNotificationChannel(NotificationChannel("expiry_local","صلاحية المنتجات المحفوظة",NotificationManager.IMPORTANCE_HIGH))
                if(manager.getNotificationChannel("expiry_local")?.importance==NotificationManager.IMPORTANCE_NONE) return
            }
            val raw=prefs.getString("data",null) ?: return
            try {
                val data=JSONObject(raw)
                if(data.optBoolean("offline_only",false)) {
                    val connectivity=context.getSystemService(android.net.ConnectivityManager::class.java)
                    if(connectivity.getNetworkCapabilities(connectivity.activeNetwork)?.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED)==true) return
                }
                val scope=data.getString("scope")
                val stages=data.getJSONArray("days")
                val stageDays=(0 until stages.length()).map {stages.getInt(it)}
                val items=data.getJSONArray("entries")
                val today=LocalDate.now(ZoneId.of("Asia/Riyadh"))
                val scopeKey=java.security.MessageDigest.getInstance("SHA-256").digest(scope.toByteArray()).joinToString("") { "%02x".format(it) }
                val sent=JSONObject(prefs.getString("delivered.$scopeKey","{}")!!)
                val active=mutableSetOf<String>()
                val keys=mutableListOf<Pair<String,Int>>();val messages=mutableListOf<ExpiryNotificationMessage>()
                for(i in 0 until items.length()) {
                    val item=items.getJSONObject(i)
                    val key="${item.getString("id")}|${item.getString("expiration")}"
                    active.add(key)
                    val stage=ExpiryNotificationPolicy.stage(today,LocalDate.parse(item.getString("expiration")),stageDays) ?: continue
                    val previous=if(sent.has(key))sent.getInt(key) else null
                    if(ExpiryNotificationPolicy.shouldNotify(stage,previous)) {keys.add(key to stage);messages.add(ExpiryNotificationPolicy.message(item.getString("name"),today,LocalDate.parse(item.getString("expiration"))))}
                }
                sent.keys().asSequence().toList().filter { !active.contains(it) }.forEach { sent.remove(it) }
                prefs.edit().putString("delivered.$scopeKey",sent.toString()).apply()
                if(keys.isEmpty()) return
                val intent=context.packageManager.getLaunchIntentForPackage(context.packageName)
                val open=android.app.PendingIntent.getActivity(context,7253,intent,android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE)
                val builder=if(Build.VERSION.SDK_INT>=26) Notification.Builder(context,"expiry_local") else Notification.Builder(context)
                val title=if(messages.size==1)messages.first().title else "${data.getString("store")}: ${messages.size} دفعات تحتاج متابعة الصلاحية"
                val summary=if(messages.size==1)messages.first().summary else messages.take(3).joinToString("\n") {it.line}
                val details=if(messages.size==1)messages.first().body else messages.take(12).joinToString("\n\n") {it.body}
                manager.notify(7253,builder.setSmallIcon(R.drawable.ic_stat_stock).setContentTitle(title)
                    .setContentText(summary).setStyle(Notification.BigTextStyle().bigText(details).setBigContentTitle(title))
                    .setContentIntent(open).setAutoCancel(true).build())
                keys.forEach { sent.put(it.first,it.second) }
                prefs.edit().putString("delivered.$scopeKey",sent.toString()).apply()
            } catch(e:Exception) { android.util.Log.w("SmartStockExpiry","Local expiry check failed: ${e.javaClass.simpleName}") }
        }
    }
}
