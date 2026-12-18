package app.scrubby.scrubby

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.util.Log
import id.flutter.flutter_background_service.BackgroundService
import id.flutter.flutter_background_service.WatchdogReceiver

/**
 * Restarts background monitoring after Android kills the process or the phone
 * restarts. The plugin returns START_NOT_STICKY and its own watchdog only fires
 * once, so a killed service would otherwise stay dead until the app is opened
 * again. A reboot also clears alarms, including after the restarts Samsung
 * phones do for system updates, so boot has to start monitoring again.
 */
class KeepAliveReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        schedule(context)
        if (intent.action in restartActions) {
            startAfterRestart(context)
            return
        }
        // The plugin's watchdog starts the service only if it is not running
        // and was not deliberately stopped.
        context.sendBroadcast(
            Intent(context, WatchdogReceiver::class.java)
                .setAction("id.flutter.background_service.RESPAWN"),
        )
    }

    /**
     * Starts the service directly rather than through the watchdog, which
     * skips a service last stopped because the app was open. The service
     * stops itself again if there is no saved Home Assistant session.
     */
    private fun startAfterRestart(context: Context) {
        val config = context.getSharedPreferences(PLUGIN_PREFERENCES, Context.MODE_PRIVATE)
        if (config.getLong("background_handle", 0) == 0L) return
        val service = Intent(context, BackgroundService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                config.getBoolean("is_foreground", false)
            ) {
                context.startForegroundService(service)
            } else {
                context.startService(service)
            }
        } catch (error: RuntimeException) {
            // The alarm scheduled above retries through the watchdog.
            Log.w(TAG, "Could not start monitoring after restart", error)
        }
    }

    companion object {
        private const val TAG = "ScrubbyKeepAlive"
        private const val PLUGIN_PREFERENCES = "id.flutter.background_service"
        private val restartActions = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            "android.intent.action.QUICKBOOT_POWERON",
        )

        fun schedule(context: Context) {
            context.getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(
                AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + AlarmManager.INTERVAL_FIFTEEN_MINUTES,
                pendingIntent(context),
            )
        }

        fun cancel(context: Context) {
            context.getSystemService(AlarmManager::class.java).cancel(pendingIntent(context))
        }

        private fun pendingIntent(context: Context) = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, KeepAliveReceiver::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
