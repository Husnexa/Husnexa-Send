package pk.husnexa.send

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.Process

/**
 * Keeps the network and the processor awake while files move, and shows how far they are.
 * Between transfers it can stay with a quiet note, because Android puts apps without one to sleep.
 */
class WorkService : Service() {
    private var wifi: WifiManager.WifiLock? = null
    private var power: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
        // Android wants to see a note even when the work has ended meanwhile.
        val note = note(this)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTE, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(NOTE, note)
        }
        running = this
        if (title == null && idle == null) stopSelf() else lock(title != null)
        return START_NOT_STICKY
    }

    private fun lock(on: Boolean) {
        if (on && wifi == null) {
            val manager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            @Suppress("DEPRECATION")
            val mode = if (Build.VERSION.SDK_INT >= 34) {
                WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            } else {
                WifiManager.WIFI_MODE_FULL_HIGH_PERF
            }
            wifi = manager.createWifiLock(mode, "husnexa:wifi").apply { acquire() }
            power = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "husnexa:work").apply { setReferenceCounted(false) }
        }
        if (on) {
            // Renewed with every sign of life of the transfer.
            power?.acquire(10 * 60 * 1000L)
        } else {
            wifi?.release()
            power?.takeIf { it.isHeld }?.release()
            wifi = null
            power = null
        }
    }

    /** Swiped away: the user wants the app to be closed. */
    override fun onTaskRemoved(intent: Intent?) {
        stopSelf()
        Process.killProcess(Process.myPid())
    }

    override fun onDestroy() {
        lock(false)
        running = null
        super.onDestroy()
    }

    companion object {
        private const val NOTE = 1
        private var title: String? = null
        private var percent = 0
        private var idle: String? = null
        private var running: WorkService? = null

        /** `null` ends the work. */
        fun show(context: Context, newTitle: String?, newPercent: Int) {
            title = newTitle
            percent = newPercent
            update(context)
        }

        /** The text of the quiet note between transfers, `null` for none. */
        fun stay(context: Context, text: String?) {
            idle = text
            update(context)
        }

        private fun update(context: Context) {
            val service = running
            val intent = Intent(context, WorkService::class.java)
            if (service != null && title == null && idle == null) {
                service.stopSelf()
            } else if (service != null) {
                service.lock(title != null)
                context.getSystemService(NotificationManager::class.java).notify(NOTE, note(context))
            } else if (title != null || idle != null) {
                // Android refuses this when the app is in the background. The transfer then simply runs without it.
                runCatching {
                    if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
                }
            }
        }

        private fun note(context: Context): Notification {
            val note = builder(context, "work", false).setOngoing(true).setOnlyAlertOnce(true)
                .setContentTitle(title ?: idle ?: "Husnexa Send")
            if (title != null) note.setProgress(100, percent, percent == 0)
            return note.build()
        }
    }
}

/** Somebody wants to send something while the app is not on the screen. */
fun question(context: Context, title: String, text: String) {
    val note = builder(context, "question", true).setContentTitle(title).setContentText(text).setAutoCancel(true).build()
    context.getSystemService(NotificationManager::class.java).notify(MainActivity.QUESTION, note)
}

private fun builder(context: Context, channel: String, loud: Boolean): Notification.Builder {
    val open = PendingIntent.getActivity(
        context, 0,
        Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE,
    )
    @Suppress("DEPRECATION")
    val builder = if (Build.VERSION.SDK_INT >= 26) {
        val importance = if (loud) NotificationManager.IMPORTANCE_HIGH else NotificationManager.IMPORTANCE_LOW
        context.getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(channel, "Husnexa Send", importance))
        Notification.Builder(context, channel)
    } else {
        Notification.Builder(context).setPriority(if (loud) Notification.PRIORITY_HIGH else Notification.PRIORITY_LOW)
    }
    return builder.setSmallIcon(R.drawable.ic_note).setContentIntent(open)
}
