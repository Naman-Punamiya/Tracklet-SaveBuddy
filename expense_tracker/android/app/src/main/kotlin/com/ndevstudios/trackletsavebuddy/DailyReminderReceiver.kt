package com.ndevstudios.trackletsavebuddy

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import java.util.Calendar

class DailyReminderReceiver : BroadcastReceiver() {

    companion object {
        const val ACTION_DAILY_REMINDER =
            "com.ndevstudios.trackletsavebuddy.ACTION_DAILY_REMINDER"
        private const val EXTRA_SLOT = "reminder_slot"
        private const val SLOT_NOON = "noon"
        private const val SLOT_NIGHT = "night"

        private const val REQUEST_CODE_NOON = 1001
        private const val REQUEST_CODE_NIGHT = 1002

        private const val CHANNEL_ID = "daily_expense_reminders"
        private const val CHANNEL_NAME = "Daily Expense Reminders"
        private const val CHANNEL_DESCRIPTION =
            "Daily noon and nightly reminders to log your expenses"

        private const val PREFS_NAME = "tracklet_notification_prefs"
        private const val KEY_ENABLED = "daily_reminder_enabled"

        const val NOON_HOUR = 12
        const val NOON_MINUTE = 0
        const val NIGHT_HOUR = 22
        const val NIGHT_MINUTE = 30

        fun scheduleDailyReminders(context: Context) {
            setEnabledFlag(context, true)
            scheduleSlot(context, SLOT_NOON, NOON_HOUR, NOON_MINUTE, REQUEST_CODE_NOON)
            scheduleSlot(context, SLOT_NIGHT, NIGHT_HOUR, NIGHT_MINUTE, REQUEST_CODE_NIGHT)
        }

        fun cancelDailyReminders(context: Context) {
            setEnabledFlag(context, false)
            cancelSlot(context, SLOT_NOON, REQUEST_CODE_NOON)
            cancelSlot(context, SLOT_NIGHT, REQUEST_CODE_NIGHT)
        }

        fun isEnabled(context: Context): Boolean {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            return prefs.getBoolean(KEY_ENABLED, true)
        }

        private fun setEnabledFlag(context: Context, enabled: Boolean) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_ENABLED, enabled)
                .apply()
        }

        private fun scheduleSlot(
            context: Context,
            slot: String,
            hour: Int,
            minute: Int,
            requestCode: Int,
        ) {
            val alarmManager =
                context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val pendingIntent = buildReminderPendingIntent(context, slot, requestCode)
            val triggerAtMillis = nextTriggerMillis(hour, minute)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager.setAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent,
                )
            } else {
                alarmManager.set(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent,
                )
            }
        }

        private fun cancelSlot(context: Context, slot: String, requestCode: Int) {
            val alarmManager =
                context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val pendingIntent = buildReminderPendingIntent(context, slot, requestCode)
            alarmManager.cancel(pendingIntent)
            pendingIntent.cancel()
        }

        private fun buildReminderPendingIntent(
            context: Context,
            slot: String,
            requestCode: Int,
        ): PendingIntent {
            val intent = Intent(context, DailyReminderReceiver::class.java).apply {
                action = ACTION_DAILY_REMINDER
                putExtra(EXTRA_SLOT, slot)
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            return PendingIntent.getBroadcast(context, requestCode, intent, flags)
        }

        private fun nextTriggerMillis(hour: Int, minute: Int): Long {
            val now = Calendar.getInstance()
            val target = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, hour)
                set(Calendar.MINUTE, minute)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            if (target.timeInMillis <= now.timeInMillis) {
                target.add(Calendar.DAY_OF_YEAR, 1)
            }
            return target.timeInMillis
        }
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return

        if (action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            if (isEnabled(context)) {
                scheduleDailyReminders(context)
            }
            return
        }

        if (action == ACTION_DAILY_REMINDER) {
            if (!isEnabled(context)) return

            val slot = intent.getStringExtra(EXTRA_SLOT) ?: SLOT_NOON
            showReminderNotification(context, slot)

            // Chain the next day's alarm for this slot.
            if (slot == SLOT_NIGHT) {
                scheduleSlot(context, SLOT_NIGHT, NIGHT_HOUR, NIGHT_MINUTE, REQUEST_CODE_NIGHT)
            } else {
                scheduleSlot(context, SLOT_NOON, NOON_HOUR, NOON_MINUTE, REQUEST_CODE_NOON)
            }
        }
    }

    private fun showReminderNotification(context: Context, slot: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
            if (!granted) return
        }

        val notificationManager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                CHANNEL_NAME,
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = CHANNEL_DESCRIPTION
            }
            notificationManager.createNotificationChannel(channel)
        }

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val contentIntent = PendingIntent.getActivity(
            context,
            if (slot == SLOT_NIGHT) REQUEST_CODE_NIGHT else REQUEST_CODE_NOON,
            launchIntent,
            contentFlags,
        )

        val isNight = slot == SLOT_NIGHT
        val title = if (isNight) {
            "Nightly Expense Reminder"
        } else {
            "Midday Expense Check"
        }
        val body = if (isNight) {
            "Wrapping up your day? Don't forget to record today's expenses."
        } else {
            "Had lunch or any morning spends? Log your expenses in Tracklet SaveBuddy."
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }

        val smallIcon = if (context.applicationInfo.icon != 0) {
            context.applicationInfo.icon
        } else {
            android.R.drawable.ic_dialog_info
        }

        val notification = builder
            .setSmallIcon(smallIcon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
            .build()

        val notificationId = if (isNight) REQUEST_CODE_NIGHT else REQUEST_CODE_NOON
        notificationManager.notify(notificationId, notification)
    }
}

class BootReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action == Intent.ACTION_BOOT_COMPLETED &&
            DailyReminderReceiver.isEnabled(context)
        ) {
            DailyReminderReceiver.scheduleDailyReminders(context)
        }
    }
}
