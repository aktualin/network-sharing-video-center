package org.mediaremote.media_remote

import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "nsvc/screen"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "startService" -> {
                    val intent = Intent(this, ScreenCaptureService::class.java)
                    intent.putExtra(ScreenCaptureService.EXTRA_MODE, call.argument<String>("mode") ?: "screen")
                    intent.putExtra(ScreenCaptureService.EXTRA_WITH_MIC, call.argument<Boolean>("withMic") ?: false)
                    call.argument<String>("title")?.let { intent.putExtra(ScreenCaptureService.EXTRA_TITLE, it) }
                    call.argument<String>("text")?.let { intent.putExtra(ScreenCaptureService.EXTRA_TEXT, it) }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(true)
                }
                "stopService" -> {
                    stopService(Intent(this, ScreenCaptureService::class.java))
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}
