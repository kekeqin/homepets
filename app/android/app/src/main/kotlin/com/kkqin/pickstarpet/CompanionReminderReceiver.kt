package com.kkqin.pickstarpet

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import java.util.Calendar

class CompanionReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prefs = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
        if (intent.action != DELIVER) {
            if (intent.action in setOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_TIME_CHANGED,
                    Intent.ACTION_TIMEZONE_CHANGED, Intent.ACTION_MY_PACKAGE_REPLACED)) {
                for ((id, value) in prefs.all) {
                    if (value is Long && !schedule(context, id, value)) cancel(context, id)
                }
            }
            return
        }
        val id = intent.data?.lastPathSegment ?: return
        val value = prefs.getLong(id, -1L)
        if (value < 0 || value != intent.getLongExtra("value", -1L)) return
        if (id.startsWith("arrival_")) CompanionWidgetProvider.refresh(context)
        if (!enabled(context)) {
            cancel(context, id)
            return
        }
        val daily = id.startsWith("daily_")
        if (daily) {
            schedule(context, id, value)
        } else {
            prefs.edit().remove(id).apply()
        }
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE)
        @Suppress("DEPRECATION")
        val notification = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, CHANNEL)
            else Notification.Builder(context)
        context.getSystemService(NotificationManager::class.java).notify(id, 1, notification
            .setSmallIcon(R.drawable.ic_companion_notification).setContentTitle("拾星小宠")
            .setContentText(when {
                daily -> "今天有什么想为自己做的小事？"
                id.startsWith("goal_") -> "有一件小事等着你，方便时来看看吧。"
                else -> "伙伴回来啦，带回了一段旅行故事。"
            })
            .setAutoCancel(true).setContentIntent(open).build())
    }

    companion object {
        private const val PREFERENCES = "companion_alarms"
        private const val CHANNEL = "companion_reminders"
        private const val DELIVER = "com.kkqin.pickstarpet.REMIND"

        fun enabled(context: Context): Boolean {
            val manager = context.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) {
                manager.createNotificationChannel(NotificationChannel(CHANNEL, "伙伴提醒", NotificationManager.IMPORTANCE_DEFAULT))
                if (manager.getNotificationChannel(CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE) return false
            }
            return manager.areNotificationsEnabled()
        }

        private fun alarmIntent(context: Context, id: String, value: Long, flags: Int): PendingIntent? {
            val intent = Intent(context, CompanionReminderReceiver::class.java).setAction(DELIVER)
                .setData(Uri.Builder().scheme("pickstarpet").authority("reminder").appendPath(id).build())
                .putExtra("value", value)
            return PendingIntent.getBroadcast(context, 0, intent, flags or PendingIntent.FLAG_IMMUTABLE)
        }

        fun schedule(context: Context, id: String, value: Long): Boolean {
            val now = System.currentTimeMillis()
            val whenDue = if (id.startsWith("daily_")) {
                if (value !in 0L..1439L) return false
                Calendar.getInstance().apply {
                    timeInMillis = now
                    set(Calendar.HOUR_OF_DAY, (value / 60).toInt())
                    set(Calendar.MINUTE, (value % 60).toInt())
                    set(Calendar.SECOND, 0)
                    set(Calendar.MILLISECOND, 0)
                    if (timeInMillis <= now) add(Calendar.DAY_OF_MONTH, 1)
                }.timeInMillis
            } else {
                if (value <= now) return false
                value
            }
            val pending = alarmIntent(context, id, value, PendingIntent.FLAG_UPDATE_CURRENT) ?: return false
            context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).edit().putLong(id, value).apply()
            // Self-care reminders tolerate batching and never require the exact-alarm permission.
            context.getSystemService(AlarmManager::class.java)
                .setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, whenDue, pending)
            return true
        }

        fun cancel(context: Context, id: String) {
            context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).edit().remove(id).apply()
            alarmIntent(context, id, 0, PendingIntent.FLAG_NO_CREATE)?.let {
                context.getSystemService(AlarmManager::class.java).cancel(it)
                it.cancel()
            }
            context.getSystemService(NotificationManager::class.java).cancel(id, 1)
        }
    }
}
