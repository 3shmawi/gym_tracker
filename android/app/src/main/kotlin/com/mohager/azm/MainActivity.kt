package com.mohager.azm

import android.content.Context
import android.os.Build
import android.os.Vibrator
import android.os.VibrationEffect
import android.os.VibratorManager
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
}
