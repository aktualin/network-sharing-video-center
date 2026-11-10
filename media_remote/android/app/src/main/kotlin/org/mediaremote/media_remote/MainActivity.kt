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
                    intent.putExtra(ScreenCaptureService.EXTRA_TITLE, call.argument<String>("title") ?: "Berbagi layar")
                    intent.putExtra(ScreenCaptureService.EXTRA_TEXT, call.argument<String>("text") ?: "Layar sedang dikirim ke server")
                    intent.putExtra(ScreenCaptureService.EXTRA_WITH_MIC, call.argument<Boolean>("withMic") ?: false)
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
