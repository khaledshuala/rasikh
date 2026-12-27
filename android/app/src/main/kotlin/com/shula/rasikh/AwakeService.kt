package com.shula.rasikh

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/** Keeps the app awake while it works, also with the screen off, and offers "stop" in a notification. */
abstract class AwakeService(private val channel: String, private val id: Int, private val type: Int) : Service() {
    private var wake: PowerManager.WakeLock? = null
    private var note: NotificationCompat.Builder? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            onStop[javaClass]?.invoke()
            stopSelf()
            return START_NOT_STICKY
        }
        val title = intent?.getStringExtra("title") ?: getString(R.string.app_name)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java)
                .createNotificationChannel(NotificationChannel(channel, title, NotificationManager.IMPORTANCE_LOW))
        }
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN), PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(this, 1, Intent(this, javaClass).setAction(STOP), PendingIntent.FLAG_IMMUTABLE)
        val builder = NotificationCompat.Builder(this, channel)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(0, intent?.getStringExtra("stop") ?: "", stop)
            .setOnlyAlertOnce(true)
        note = builder
        running[javaClass] = this
        try {
            ServiceCompat.startForeground(this, id, builder.build(), type)
            if (wake == null) {
                wake = getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rasikh:$channel").apply { acquire(6 * 60 * 60 * 1000L) }
            }
        } catch (e: Exception) {
            Log.w("AwakeService", "cannot stay awake", e)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    /** Android 15 allows a few hours a day; the app must leave by itself then. */
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    private fun show(percent: Int, text: String) {
        val b = note ?: return
        b.setProgress(100, percent, false).setContentText(text)
        getSystemService(NotificationManager::class.java).notify(id, b.build())
    }

    override fun onDestroy() {
        running.remove(javaClass)
        note = null
        wake?.let { if (it.isHeld) it.release() }
        wake = null
        super.onDestroy()
    }

    companion object {
        private const val STOP = "com.shula.rasikh.STOP"

        /** What "stop" in the notification of a service does. */
        val onStop = mutableMapOf<Class<out AwakeService>, () -> Unit>()

        private val running = mutableMapOf<Class<out AwakeService>, AwakeService>()

        fun progress(service: Class<out AwakeService>, percent: Int, text: String) {
            running[service]?.show(percent, text)
        }

        fun start(c: Context, service: Class<out AwakeService>, title: String, stop: String) {
            try {
                ContextCompat.startForegroundService(c, Intent(c, service).putExtra("title", title).putExtra("stop", stop))
            } catch (e: Exception) {
                // Not allowed from the background: the work goes on as long as the system lets it.
                Log.w("AwakeService", "cannot start", e)
            }
        }

        fun stop(c: Context, service: Class<out AwakeService>) {
            c.stopService(Intent(c, service))
        }
    }
}

class ReadingService : AwakeService("reading", 41, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)

class BookService : AwakeService("book", 42, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
