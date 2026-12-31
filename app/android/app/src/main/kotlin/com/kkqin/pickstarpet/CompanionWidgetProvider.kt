package com.kkqin.pickstarpet

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews
import java.util.Calendar

class CompanionWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        render(context, manager, appWidgetIds)
    }

    companion object {
        private const val PREFERENCES = "companion_widget"
        private val coats = mapOf(
            "rose" to 0xffffc1bc.toInt(),
            "cream" to 0xffffebcb.toInt(),
            "peach" to 0xffffba8b.toInt()
        )
        private val messages = mapOf(
            "home" to R.string.companion_widget_home,
            "away" to R.string.companion_widget_away,
            "story" to R.string.companion_widget_story,
            "rest" to R.string.companion_widget_rest
        )

        private fun dayAt(millis: Long): Int = Calendar.getInstance().run {
            timeInMillis = millis
            get(Calendar.YEAR) * 1000 + get(Calendar.DAY_OF_YEAR)
        }

        fun sync(context: Context, coat: String?, state: String?, returnsAtMillis: Long? = null) {
            val prefs = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            val edit = prefs.edit().clear()
            if (coat in coats && state in messages) {
                edit.putString("coat", coat).putString("state", state)
                    .putInt("day", dayAt(System.currentTimeMillis()))
                if (state == "away" && returnsAtMillis != null && returnsAtMillis > 0L) {
                    edit.putLong("returnsAtMillis", returnsAtMillis)
                }
            }
            edit.apply()
            refresh(context)
        }

        // Alarms can arrive late, after a switch of account or trip. Only reread current data.
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val provider = ComponentName(context, CompanionWidgetProvider::class.java)
            render(context, manager, manager.getAppWidgetIds(provider))
        }

        private fun render(context: Context, manager: AppWidgetManager, ids: IntArray) {
            if (ids.isEmpty()) return
            val prefs = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            val now = System.currentTimeMillis()
            // An overnight trip can legitimately return after the widget's
            // original day. Do not carry obsolete snapshots into later days.
            val deadline = prefs.getLong("returnsAtMillis", 0L)
            val current = prefs.getInt("day", 0) == dayAt(now) ||
                (deadline > 0 && dayAt(deadline) == dayAt(now))
            val coat = if (current) coats[prefs.getString("coat", null)] else null
            val state = if (current) prefs.getString("state", null) else null
            val returned = state == "away" && deadline in 1L..now
            val message = messages[if (returned) "story" else state]
            val open = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                data = Uri.parse("/personal")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            val views = RemoteViews(context.packageName, R.layout.companion_widget).apply {
                setInt(R.id.widget_coat, "setColorFilter", coat ?: coats.getValue("rose"))
                setTextViewText(
                    R.id.widget_message,
                    context.getString(message ?: R.string.companion_widget_welcome)
                )
                setOnClickPendingIntent(
                    R.id.widget_root,
                    PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE)
                )
            }
            manager.updateAppWidget(ids, views)
        }
    }
}
