package com.kkqin.pickstarpet

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val permissionCallbacks = mutableListOf<(Boolean) -> Unit>()
    private var remindersChannel: MethodChannel? = null
    private var pendingStoryLink: String? = null
    private var companionAudio: CompanionAudio? = null

    override fun onResume() {
        super.onResume()
        companionAudio?.resume()
    }

    override fun onPause() {
        companionAudio?.pause()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        companionAudio?.dispose()
        companionAudio = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun rememberArrival(intent: Intent): Boolean {
        val link = intent.getStringExtra(CompanionReminderReceiver.STORY_LINK)
        if (link.isNullOrEmpty()) return false
        intent.removeExtra(CompanionReminderReceiver.STORY_LINK)
        pendingStoryLink = link
        return true
    }

    override fun onNewIntent(intent: Intent) {
        val arrival = rememberArrival(intent)
        // The Dart listener handles warm navigation. Avoid a second route push
        // from Flutter's built-in deep link handler for the same tap.
        if (arrival && intent.dataString == "/personal") intent.data = null
        setIntent(intent)
        super.onNewIntent(intent)
        if (arrival) remindersChannel?.invokeMethod("arrivalTapped", null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        companionAudio = CompanionAudio(this, flutterEngine.dartExecutor.binaryMessenger)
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
        rememberArrival(intent)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pickstarpet/reminders")
            .also { remindersChannel = it }
            .setMethodCallHandler { call, result ->
                val id = call.argument<String>("id").orEmpty()
                when (call.method) {
                    "takeArrival" -> {
                        val link = pendingStoryLink
                        pendingStoryLink = null
                        result.success(link)
                    }
                    "openSettings" -> result.success(openNotificationSettings())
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
                                CompanionReminderReceiver.schedule(
                                    this, id, value, call.argument<String>("storyLink")
                                ))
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

    private fun openNotificationSettings(): Boolean {
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
        val target = if (Build.VERSION.SDK_INT >= 26) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        } else details
        return try {
            startActivity(if (target.resolveActivity(packageManager) != null) target else details)
            true
        } catch (error: RuntimeException) {
            Log.w("CompanionReminders", "Notification settings unavailable", error)
            false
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
