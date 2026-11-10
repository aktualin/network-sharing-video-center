package org.mediaremote.media_remote

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Foreground service yang menjaga proses tetap hidup selama HP berbagi media
 * (layar, kamera, atau mikrofon). Tanpa ini, Android men-suspend proses saat
 * aplikasi masuk background sehingga WebSocket + WebRTC terputus.
 *
 * Tipe foreground service disesuaikan dengan mode:
 *  - screen -> MEDIA_PROJECTION (+ MICROPHONE bila mic ikut)
 *  - camera -> CAMERA           (+ MICROPHONE bila mic ikut)
 *  - mic    -> MICROPHONE
 *
 * Di Android 14+ tipe wajib benar; mis. tipe CAMERA butuh izin CAMERA, tipe
 * MICROPHONE butuh RECORD_AUDIO. Nama kelas tetap `ScreenCaptureService` demi
 * kompatibilitas dengan deklarasi di AndroidManifest.
 */
class ScreenCaptureService : Service() {
    companion object {
        const val CHANNEL_ID = "nsvc_media_share"
        const val NOTIFICATION_ID = 4211
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_WITH_MIC = "withMic"
        const val EXTRA_MODE = "mode" // screen | camera | mic
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val mode = intent?.getStringExtra(EXTRA_MODE) ?: "screen"
        val withMic = intent?.getBooleanExtra(EXTRA_WITH_MIC, false) ?: false
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: defaultTitle(mode)
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: defaultText(mode)
        createChannel()
        val notification = buildNotification(title, text)

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification, serviceType(mode, withMic))
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            // Jangan meng-crash seluruh aplikasi bila OS menolak foreground service
            // (mis. izin belum lengkap). Biarkan sisi Dart menangani kegagalan capture.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    /** Tipe foreground service sesuai mode + apakah mic ikut. */
    private fun serviceType(mode: String, withMic: Boolean): Int {
        var type = when (mode) {
            "camera" -> ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            "mic" -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            else -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        }
        // Mic tambahan hanya untuk screen/camera; mode "mic" sudah MICROPHONE.
        if (withMic && mode != "mic" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        }
        return type
    }

    private fun defaultTitle(mode: String): String = when (mode) {
        "camera" -> "Berbagi kamera"
        "mic" -> "Berbagi mikrofon"
        else -> "Berbagi layar"
    }

    private fun defaultText(mode: String): String = when (mode) {
        "camera" -> "Kamera sedang dikirim ke NSVC Server"
        "mic" -> "Audio mikrofon sedang dikirim ke NSVC Server"
        else -> "Layar sedang dikirim ke NSVC Server"
    }

    override fun onDestroy() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        super.onDestroy()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Berbagi media",
            NotificationManager.IMPORTANCE_LOW
        )
        channel.description = "Ditampilkan saat layar/kamera/mic dikirim ke NSVC Server"
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(title: String, text: String): Notification {
        val launch = Intent(this, MainActivity::class.java)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pending = PendingIntent.getActivity(this, 0, launch, flags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setContentIntent(pending)
            .setOngoing(true)
            .build()
    }
}
