package com.smartstock.smart_stock
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate
class ExpiryNotificationPolicyTest {
 private val today=LocalDate.of(2026,11,26)
 @Test fun twoDaysIsSevenDayStage(){assertEquals(7,ExpiryNotificationPolicy.stage(today,today.plusDays(2),listOf(30,15,7,0)))}
 @Test fun expiredAndTodayUseZeroStage(){assertEquals(0,ExpiryNotificationPolicy.stage(today,today.minusDays(2),listOf(30,7,0)));assertEquals(0,ExpiryNotificationPolicy.stage(today,today,listOf(30,7,0)))}
 @Test fun outsideWindowIsNotDue(){assertNull(ExpiryNotificationPolicy.stage(today,today.plusDays(31),listOf(30,7,0)))}
 @Test fun stageOrderAndDuplicatesDoNotChangeResult(){assertEquals(7,ExpiryNotificationPolicy.stage(today,today.plusDays(2),listOf(0,30,7,7,15)))}
 @Test fun repeatDoesNotNotifyButCloserStageDoes(){assertFalse(ExpiryNotificationPolicy.shouldNotify(7,7));assertFalse(ExpiryNotificationPolicy.shouldNotify(30,7));assertTrue(ExpiryNotificationPolicy.shouldNotify(0,7));assertTrue(ExpiryNotificationPolicy.shouldNotify(7,null))}

 @Test fun fiveDaysIncludesNameActualCountdownAndDate(){val m=ExpiryNotificationPolicy.message("حليب",today,today.plusDays(5));assertEquals("تنبيه صلاحية: حليب",m.title);assertEquals("متبقٍ 5 أيام على انتهاء الصلاحية.",m.summary);assertTrue(m.body.contains("المنتج: حليب"));assertTrue(m.body.contains("2026/12/01"));assertEquals(5L,m.remainingDays)}
 @Test fun todayAndPastNeverClaimPositiveRemaining(){val m=ExpiryNotificationPolicy.message("جبن",today,today);assertEquals("تنتهي الصلاحية اليوم.",m.summary);val old=ExpiryNotificationPolicy.message("جبن",today,today.minusDays(5));assertEquals("انتهت الصلاحية منذ 5 أيام.",old.summary);assertEquals("منتهي الصلاحية: جبن",old.title);assertEquals(-5L,old.remainingDays)}
 @Test fun singleDualAndLargerCountsAreReadable(){assertEquals("متبقٍ يوم واحد على انتهاء الصلاحية.",ExpiryNotificationPolicy.message("حليب",today,today.plusDays(1)).summary);assertEquals("تنتهي الصلاحية بعد يومين.",ExpiryNotificationPolicy.message("حليب",today,today.plusDays(2)).summary);assertEquals("متبقٍ 11 يومًا على انتهاء الصلاحية.",ExpiryNotificationPolicy.message("حليب",today,today.plusDays(11)).summary);assertEquals("انتهت الصلاحية منذ يومين.",ExpiryNotificationPolicy.message("حليب",today,today.minusDays(2)).summary)}
 @Test fun sameBatchRecomputedNextDayUsesFourNotFive(){val expiration=today.plusDays(5);assertEquals(5L,ExpiryNotificationPolicy.message("حليب",today,expiration).remainingDays);val tomorrow=ExpiryNotificationPolicy.message("حليب",today.plusDays(1),expiration);assertEquals(4L,tomorrow.remainingDays);assertTrue(tomorrow.summary.contains("4 أيام"))}
 @Test fun combinedLinesKeepSeparateProductNamesAndCountdowns(){val lines=listOf(ExpiryNotificationPolicy.message("حليب",today,today.plusDays(5)),ExpiryNotificationPolicy.message("عصير",today,today.plusDays(2))).joinToString("\n"){it.line};assertTrue(lines.contains("حليب — متبقٍ 5 أيام"));assertTrue(lines.contains("عصير — تنتهي الصلاحية بعد يومين"))}
}
