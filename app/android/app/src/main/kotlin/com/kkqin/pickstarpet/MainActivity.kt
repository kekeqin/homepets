package com.kkqin.pickstarpet

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val permissionCallbacks = mutableListOf<(Boolean) -> Unit>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pickstarpet/companion_widget")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> CompanionWidgetProvider.sync(
                        this, call.argument<String>("coat"), call.argument<String>("state"),
                        call.argument<Number>("returnsAtMillis")?.toLong()
                    )
                    "clear" -> CompanionWidgetProvider.sync(this, null, null)
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pickstarpet/reminders")
            .setMethodCallHandler { call, result ->
                val id = call.argument<String>("id").orEmpty()
                when (call.method) {
                    "authorize" -> authorize { result.success(it) }
                    "status" -> result.success(CompanionReminderReceiver.enabled(this))
                    "schedule" -> {
                        val arrival = call.argument<Number>("arrival")?.toLong()
                        val hour = call.argument<Int>("hour")
                        val minute = call.argument<Int>("minute")
                        val value = when {
                            id.matches(Regex("arrival_[0-9]+")) && arrival != null -> arrival
                            id.matches(Regex("goal_[0-9]+_[0-9]+")) && arrival != null -> arrival
                            id.matches(Regex("daily_[0-9]+")) && hour != null && hour in 0..23 &&
                                minute != null && minute in 0..59 -> (hour * 60 + minute).toLong()
                            else -> null
                        }
                        if (value == null) {
                            result.success(false)
                        } else {
                            result.success(CompanionReminderReceiver.enabled(this) &&
                                CompanionReminderReceiver.schedule(this, id, value))
                        }
                    }
                    "cancel" -> {
                        CompanionReminderReceiver.cancel(this, id)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun authorize(callback: (Boolean) -> Unit) {
        if (Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            callback(CompanionReminderReceiver.enabled(this))
            return
        }
        permissionCallbacks.add(callback)
        if (permissionCallbacks.size == 1) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_PERMISSION)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATION_PERMISSION) {
            val callbacks = permissionCallbacks.toList()
            permissionCallbacks.clear()
            callbacks.forEach { it(CompanionReminderReceiver.enabled(this)) }
        }
    }

    companion object {
        private const val NOTIFICATION_PERMISSION = 7231
    }
}
