package app.scrubby.scrubby

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import id.flutter.flutter_background_service.WatchdogReceiver

/**
 * Restarts background monitoring after Android kills the process. The plugin
 * returns START_NOT_STICKY and its own watchdog only fires once, so a killed
 * service would otherwise stay dead until the app is opened again.
 */
class KeepAliveReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        schedule(context)
        // The plugin's watchdog starts the service only if it is not running
        // and was not deliberately stopped.
        context.sendBroadcast(
            Intent(context, WatchdogReceiver::class.java)
                .setAction("id.flutter.background_service.RESPAWN"),
        )
    }

    companion object {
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
