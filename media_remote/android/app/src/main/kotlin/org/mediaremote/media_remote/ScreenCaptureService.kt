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
 * Foreground service yang harus berjalan SEBELUM MediaProjection dimulai
 * (wajib di Android 10+, dan tipe mediaProjection wajib di Android 14+).
 * flutter_webrtc akan memakai MediaProjection; service ini hanya menjaga
 * proses tetap foreground dan menampilkan notifikasi "Berbagi layar".
 */
class ScreenCaptureService : Service() {
    companion object {
        const val CHANNEL_ID = "nsvc_screen_share"
        const val NOTIFICATION_ID = 4211
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_WITH_MIC = "withMic"
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Berbagi layar"
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: "Layar sedang dikirim ke server"
        // Tipe `microphone` hanya ditambahkan bila audio mic ikut dibagikan; kalau tidak,
        // Android 14+ akan menolak (butuh RECORD_AUDIO) dan meng-crash aplikasi.
        val withMic = intent?.getBooleanExtra(EXTRA_WITH_MIC, false) ?: false
        createChannel()
        val notification = buildNotification(title, text)

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                if (withMic && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                }
                startForeground(NOTIFICATION_ID, notification, type)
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
            "Berbagi layar",
            NotificationManager.IMPORTANCE_LOW
        )
        channel.description = "Ditampilkan saat layar dikirim ke NSVC Server"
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
