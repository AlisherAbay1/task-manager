package com.skilltimer.skill_timer

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall

/** Идущий таймер в шторке и на экране блокировки. Секунды считает Android. */
class TimerNotification(private val context: Context) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private var shown: Notification? = null
    private var asked = false

    fun show(call: MethodCall, activity: Activity?) {
        val startedAt = call.argument<Number>("startedAt")?.toLong()
        val channel = NotificationChannel(CHANNEL, "Таймер", NotificationManager.IMPORTANCE_LOW)
        channel.setShowBadge(false)
        manager.createNotificationChannel(channel)

        val builder = Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_timer)
            .setColor(call.argument<Number>("color")!!.toInt())
            .setContentTitle(call.argument<String>("title"))
            .setContentText(call.argument<String>("text"))
            .setContentIntent(openApp())
            .setCategory(Notification.CATEGORY_STOPWATCH)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(startedAt != null)
        if (startedAt != null) {
            builder.setWhen(startedAt).setUsesChronometer(true)
            builder.addAction(button("pause", "Пауза"))
        } else {
            builder.addAction(button("resume", "Продолжить"))
        }
        builder.addAction(button("stop", "Завершить"))

        shown = builder.build()
        repeat()
        askPermission(activity)
    }

    fun repeat() {
        shown?.let { manager.notify(ID, it) }
    }

    fun hide() {
        shown = null
        manager.cancel(ID)
    }

    /** Спрашивает, когда уже понятно зачем: при первом запуске таймера. */
    private fun askPermission(activity: Activity?) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (activity == null || asked || manager.areNotificationsEnabled()) return
        asked = true
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
    }

    private fun openApp() = PendingIntent.getActivity(
        context,
        0,
        context.packageManager.getLaunchIntentForPackage(context.packageName)!!,
        PendingIntent.FLAG_IMMUTABLE,
    )

    private fun button(action: String, label: String): Notification.Action {
        val intent = Intent(context, TimerButtons::class.java).setAction(action)
        val pending =
            PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
        return Notification.Action.Builder(null, label, pending).build()
    }

    private companion object {
        const val CHANNEL = "timer"
        const val ID = 1
    }
}

/** Кнопки уведомления. Работают, даже если программу уже выгрузили. */
class TimerButtons : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        Taps.add(context, intent.action ?: return)
        val answer = goAsync()
        var finished = false
        fun finish() {
            if (!finished) answer.finish()
            finished = true
        }
        // Дольше десяти секунд Android ждать не станет и остановит процесс.
        Handler(Looper.getMainLooper()).postDelayed({ finish() }, 8_000)
        val phone = Phone.of(context)
        phone.wake { sent ->
            if (!sent) phone.syncLater()
            finish()
        }
    }
}

/**
 * Нажатия со временем, когда они сделаны: «stop 1798650000000». Хранятся на
 * диске, пока их не заберёт Dart.
 */
object Taps {
    private const val KEY = "taps"

    private fun prefs(context: Context) =
        context.getSharedPreferences("taps", Context.MODE_PRIVATE)

    fun add(context: Context, action: String) {
        val taps = prefs(context).getString(KEY, null).orEmpty()
        val tap = "$action ${System.currentTimeMillis()}\n"
        prefs(context).edit().putString(KEY, taps + tap).commit()
    }

    fun take(context: Context): List<String> {
        val taps = prefs(context).getString(KEY, null).orEmpty().lines()
        prefs(context).edit().remove(KEY).commit()
        return taps.filter { it.isNotEmpty() }
    }
}
