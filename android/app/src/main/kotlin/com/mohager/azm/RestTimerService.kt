package com.mohager.azm

import android.annotation.SuppressLint
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat

/**
 * Counts a rest down while the app is out of sight and posts "Rest over" at
 * its end, so it rings on time with the phone locked and no special
 * permission (docs/designs/rest_timer_service.md).
 *
 * MainActivity starts it from onStop and stops it from onResume. All text
 * and the color come from Dart; the notification channels are created by
 * Dart too (LocalNotifications.createRestChannels), this class only posts
 * to them. Nothing here may throw: a failure only means no countdown.
 */
class RestTimerService : Service() {
    companion object {
        const val ACTION_START = "com.mohager.azm.REST_START"
        const val ACTION_STOP = "com.mohager.azm.REST_STOP"
        const val EXTRA_ENDS_AT = "endsAtEpochMs"
        const val EXTRA_TITLE = "title"
        const val EXTRA_BODY = "body"
        const val EXTRA_RUNNING_TEXT = "runningText"
        const val EXTRA_COLOR = "color"

        /** The only extra a tap puts on the launch intent (a boolean). */
        const val EXTRA_REST_OVER = "azm.rest_over"

        const val OVER_ID = 1
        const val RUNNING_ID = 2
        const val OVER_CHANNEL = "rest_over"
        const val RUNNING_CHANNEL = "rest_running"

        private const val TAG = "RestTimerService"
        private const val EARLY_SLACK_MS = 50L
        private const val WAKE_LOCK_EXTRA_MS = 10_000L

        /** Set by MainActivity: called when Android refuses to run the service. */
        @Volatile
        var onRefused: (() -> Unit)? = null
    }

    private val handler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var targetElapsed = 0L
    private var title = ""
    private var body = ""
    private var color = 0

    private val tick = object : Runnable {
        override fun run() {
            val remaining = targetElapsed - SystemClock.elapsedRealtime()
            if (remaining > EARLY_SLACK_MS) {
                // Woke early (the CPU slept despite the wake lock): wait on.
                handler.postDelayed(this, remaining)
            } else {
                finishRest()
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            if (intent == null || intent.action == ACTION_STOP) {
                cleanUp()
                stopSelf()
                return START_NOT_STICKY
            }
            val endsAt = intent.getLongExtra(EXTRA_ENDS_AT, 0L)
            title = intent.getStringExtra(EXTRA_TITLE) ?: ""
            body = intent.getStringExtra(EXTRA_BODY) ?: ""
            color = intent.getIntExtra(EXTRA_COLOR, 0)
            val runningText = intent.getStringExtra(EXTRA_RUNNING_TEXT) ?: ""

            // Every startForegroundService must be followed by this call.
            try {
                ServiceCompat.startForeground(
                    this,
                    RUNNING_ID,
                    runningNotification(runningText, endsAt),
                    foregroundType()
                )
            } catch (e: Exception) {
                Log.w(TAG, "startForeground refused", e)
                cleanUp()
                onRefused?.invoke()
                stopSelf()
                return START_NOT_STICKY
            }

            val wait = endsAt - System.currentTimeMillis()
            targetElapsed = SystemClock.elapsedRealtime() + wait
            holdWakeLock(wait)
            handler.removeCallbacks(tick)
            handler.post(tick)
        } catch (e: Exception) {
            Log.w(TAG, "start failed", e)
            cleanUp()
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        cleanUp()
        super.onDestroy()
    }

    private fun foregroundType(): Int =
        if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0

    private fun smallIcon(): Int {
        val id = resources.getIdentifier("ic_stat_rest", "drawable", packageName)
        return if (id != 0) id else applicationInfo.icon
    }

    private fun contentIntent(requestCode: Int): PendingIntent {
        val launch = Intent(this, MainActivity::class.java)
            .setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra(EXTRA_REST_OVER, true)
        return PendingIntent.getActivity(
            this,
            requestCode,
            launch,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
    }

    private fun runningNotification(text: String, endsAt: Long) =
        NotificationCompat.Builder(this, RUNNING_CHANNEL)
            .setSmallIcon(smallIcon())
            .setColor(color)
            .setContentTitle(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setShowWhen(true)
            .setWhen(endsAt)
            .setUsesChronometer(true)
            .setChronometerCountDown(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(contentIntent(RUNNING_ID))
            .build()

    private fun holdWakeLock(waitMs: Long) {
        try {
            val lock = wakeLock ?: (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "azm:rest_timer")
                .apply { setReferenceCounted(false) }
            wakeLock = lock
            lock.acquire(maxOf(waitMs, 0L) + WAKE_LOCK_EXTRA_MS)
        } catch (e: Exception) {
            Log.w(TAG, "wake lock failed", e)
        }
    }

    @SuppressLint("MissingPermission")
    private fun finishRest() {
        try {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(OVER_CHANNEL) == null) {
                Log.w(TAG, "channel $OVER_CHANNEL is missing")
            }
            val over = NotificationCompat.Builder(this, OVER_CHANNEL)
                .setSmallIcon(smallIcon())
                .setColor(color)
                .setContentTitle(title)
                .setContentText(body)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setContentIntent(contentIntent(OVER_ID))
                .build()
            NotificationManagerCompat.from(this).notify(OVER_ID, over)
        } catch (e: Exception) {
            Log.w(TAG, "could not post Rest over", e)
        }
        cleanUp()
        stopSelf()
    }

    /** Stops the timer, drops the countdown, releases the wake lock. */
    private fun cleanUp() {
        handler.removeCallbacks(tick)
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
            Log.w(TAG, "wake lock release failed", e)
        }
        try {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        } catch (e: Exception) {
            Log.w(TAG, "stopForeground failed", e)
        }
    }
}
