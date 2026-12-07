package com.mohager.azm

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Vibrator
import android.os.VibrationEffect
import android.os.VibratorManager
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    /** The rest Dart armed (kept in memory only). */
    private class ArmedRest(
        val endsAt: Long,
        val title: String,
        val body: String,
        val runningText: String,
        val color: Int
    )

    private var restChannel: MethodChannel? = null
    private var armed: ArmedRest? = null

    /** True from a service start in onStop until the next onResume. */
    private var serviceStarted = false

    /** Started by tapping "Rest over": read once by Dart, then cleared. */
    private var openedFromRest = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Rest over on a locked phone: Dart arms the running rest, onStop
        // starts RestTimerService, onResume stops it. Only the boolean
        // extra "azm.rest_over" is read from a tap.
        // lib/core/notifications/rest_timer_channel.dart
        openedFromRest = intent?.getBooleanExtra("azm.rest_over", false) == true
        val rest = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "azm/rest_timer")
        restChannel = rest
        RestTimerService.onRefused = { runOnUiThread { restChannel?.invokeMethod("refused", null) } }
        rest.setMethodCallHandler { call, result ->
            when (call.method) {
                "arm" -> {
                    val args = call.arguments as? Map<*, *>
                    val endsAt = (args?.get("endsAt") as? Number)?.toLong()
                    val title = args?.get("title") as? String
                    val body = args?.get("body") as? String
                    val runningText = args?.get("runningText") as? String
                    val color = (args?.get("color") as? Number)?.toInt()
                    if (endsAt == null || title == null || body == null ||
                        runningText == null || color == null
                    ) {
                        result.error("bad_args", "arm needs endsAt, title, body, runningText, color", null)
                    } else {
                        armed = ArmedRest(endsAt, title, body, runningText, color)
                        result.success(null)
                    }
                }
                "disarm" -> {
                    armed = null
                    result.success(null)
                }
                "openedFromRest" -> {
                    val value = openedFromRest
                    openedFromRest = false
                    result.success(value)
                }
                else -> result.notImplemented()
            }
        }
        // Move games: keep the screen on during a round (the phone lies on
        // the floor, untouched). lib/core/screen_awake/screen_awake.dart
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "azm/screen_awake")
            .setMethodCallHandler { call, result ->
                if (call.method == "keepOn") {
                    val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        // Google's test devices (Firebase Test Lab, which runs Play's
        // pre-launch report): no crash reports, no analytics, plain surfaces.
        // lib/core/device/test_device.dart
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "azm/device")
            .setMethodCallHandler { call, result ->
                if (call.method == "isTestLab") {
                    val value = Settings.System.getString(contentResolver, "firebase.test.lab")
                    result.success("true" == value)
                } else {
                    result.notImplemented()
                }
            }
        // Rest over: a strong vibration pattern the member feels with the
        // phone in a pocket, no notification permission needed.
        // lib/core/haptics/strong_vibration.dart
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "azm/vibrate")
            .setMethodCallHandler { call, result ->
                if (call.method == "pattern") {
                    val list = call.arguments as? List<*>
                    val numbers = list?.map { it as? Number }
                    if (numbers == null || numbers.isEmpty() || numbers.any { it == null }) {
                        result.error("bad_args", "pattern needs a list of numbers", null)
                    } else {
                        val timings = LongArray(numbers.size) { numbers[it]!!.toLong() }
                        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
                        } else {
                            getSystemService(Vibrator::class.java)
                        }
                        if (vibrator != null && vibrator.hasVibrator()) {
                            vibrator.vibrate(VibrationEffect.createWaveform(timings, -1))
                        }
                        result.success(null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }

    /** No longer visible (home, app switch, power button): count the rest down. */
    override fun onStop() {
        super.onStop()
        val rest = armed ?: return
        if (rest.endsAt <= System.currentTimeMillis() + 1000) return
        try {
            val start = Intent(this, RestTimerService::class.java)
                .setAction(RestTimerService.ACTION_START)
                .putExtra(RestTimerService.EXTRA_ENDS_AT, rest.endsAt)
                .putExtra(RestTimerService.EXTRA_TITLE, rest.title)
                .putExtra(RestTimerService.EXTRA_BODY, rest.body)
                .putExtra(RestTimerService.EXTRA_RUNNING_TEXT, rest.runningText)
                .putExtra(RestTimerService.EXTRA_COLOR, rest.color)
            ContextCompat.startForegroundService(this, start)
            serviceStarted = true
        } catch (e: Exception) {
            restChannel?.invokeMethod("refused", null)
        }
    }

    /**
     * Back in front: the screen counts down, so the service must not post.
     * A STOP command, not stopService: locking and unlocking at once could
     * stop the service before it called startForeground, which Android
     * punishes with a crash. Commands run in order, so START (which calls
     * startForeground) always runs before STOP. Allowed here: the activity
     * is visible.
     */
    override fun onResume() {
        super.onResume()
        if (!serviceStarted) return
        serviceStarted = false
        try {
            startService(
                Intent(this, RestTimerService::class.java)
                    .setAction(RestTimerService.ACTION_STOP)
            )
        } catch (e: Exception) {
            stopService(Intent(this, RestTimerService::class.java))
        }
    }

    /** A tap on "Rest over" while the app runs: Dart opens the workout. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra("azm.rest_over", false)) {
            restChannel?.invokeMethod("opened", null)
        }
    }

    override fun onDestroy() {
        RestTimerService.onRefused = null
        super.onDestroy()
    }
}
