package com.divinallc.divina_shopping

import android.content.Context
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "divina/scan_feedback")
            .setMethodCallHandler { call, result ->
                if (call.method != "feedback") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val alert = call.argument<Boolean>("alert") == true
                try {
                    val tone = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 60)
                    val started = tone.startTone(
                        if (alert) ToneGenerator.TONE_CDMA_ALERT_CALL_GUARD
                        else ToneGenerator.TONE_PROP_ACK,
                        if (alert) 200 else 100
                    )
                    Handler(Looper.getMainLooper()).postDelayed({ tone.release() }, 350)
                    if (!started) {
                        result.error("SOUND_UNAVAILABLE", "Son indisponible", null)
                        return@setMethodCallHandler
                    }
                    if (alert) {
                        @Suppress("DEPRECATION")
                        val vibrator = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                        if (vibrator.hasVibrator()) {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                vibrator.vibrate(VibrationEffect.createOneShot(100, VibrationEffect.DEFAULT_AMPLITUDE))
                            } else {
                                @Suppress("DEPRECATION")
                                vibrator.vibrate(100)
                            }
                        }
                    }
                    result.success(null)
                } catch (error: RuntimeException) {
                    result.error("FEEDBACK_UNAVAILABLE", error.message, null)
                }
            }
    }
}
