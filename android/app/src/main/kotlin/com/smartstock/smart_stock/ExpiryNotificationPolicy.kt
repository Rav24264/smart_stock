package com.smartstock.smart_stock

import java.time.LocalDate
import java.time.temporal.ChronoUnit

internal object ExpiryNotificationPolicy {
    const val CHECK_INTERVAL_MS=15*60*1000L
    fun stage(today:LocalDate,expiration:LocalDate,stages:List<Int>):Int? {
        val remaining=ChronoUnit.DAYS.between(today,expiration)
        return stages.filter {it>=0 && remaining<=it}.minOrNull()
    }
    fun shouldNotify(stage:Int,previous:Int?)=previous==null || stage<previous
}

internal data class ExpiryNotificationMessage(val title:String,val body:String,val summary:String,val line:String,val remainingDays:Long)
internal fun ExpiryNotificationPolicy.message(name:String,today:LocalDate,expiration:LocalDate):ExpiryNotificationMessage {
    val remaining=ChronoUnit.DAYS.between(today,expiration)
    val count=kotlin.math.abs(remaining)
    val period=when(count){1L->"يوم واحد";2L->"يومين";in 3L..10L->"$count أيام";else->"$count يومًا"}
    val summary=when {remaining==0L->"تنتهي الصلاحية اليوم.";remaining==2L->"تنتهي الصلاحية بعد يومين.";remaining>0->"متبقٍ $period على انتهاء الصلاحية.";else->"انتهت الصلاحية منذ $period."}
    val title=when {remaining<0->"منتهي الصلاحية: ";remaining==0L->"تنتهي اليوم: ";else->"تنبيه صلاحية: "}+name.trim()
    val date=expiration.format(java.time.format.DateTimeFormatter.ofPattern("yyyy/MM/dd"))
    return ExpiryNotificationMessage(title,summary+"\nالمنتج: "+name.trim()+"\nتاريخ الانتهاء: "+date,summary,name.trim()+" — "+summary+" — "+date,remaining)
}
