package com.ndevstudios.trackletsavebuddy

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "expense_tracker/share"
        private const val PDF_CHANNEL = "expense_tracker/pdf"
        private const val REVIEW_CHANNEL = "expense_tracker/review"
        private const val NOTIFICATION_CHANNEL = "expense_tracker/notifications"
        private const val REQUEST_CODE_POST_NOTIFICATIONS = 2001
    }

    private var pendingSharedText: String? = null
    private var initialWidgetUri: String? = null
    private var homeWidgetBridge: HomeWidgetChannelBridge? = null
    private var methodChannel: MethodChannel? = null
    private var pdfMethodChannel: MethodChannel? = null
    private var reviewMethodChannel: MethodChannel? = null
    private var notificationMethodChannel: MethodChannel? = null
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        methodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL
        )

        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {

                "getSharedText" -> {
                    result.success(pendingSharedText)
                    pendingSharedText = null
                }

                else -> result.notImplemented()
            }
        }

        pdfMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PDF_CHANNEL
        )

        pdfMethodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "savePdfToDownloads" -> {
                    val fileName = call.argument<String>("fileName")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (fileName.isNullOrBlank() || bytes == null) {
                        result.error("INVALID_ARGS", "Missing fileName or bytes", null)
                        return@setMethodCallHandler
                    }
                    savePdfToDownloadsAsync(fileName, bytes, result)
                }

                else -> result.notImplemented()
            }
        }

        homeWidgetBridge = HomeWidgetChannelBridge(
            context = applicationContext,
            onConsumeInitialUri = {
                val uri = initialWidgetUri
                initialWidgetUri = null
                uri
            },
        ).also { it.attach(flutterEngine) }

        reviewMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            REVIEW_CHANNEL
        )

        reviewMethodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "openPlayStore" -> openPlayStore(result)
                else -> result.notImplemented()
            }
        }

        notificationMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NOTIFICATION_CHANNEL
        )

        notificationMethodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "scheduleDailyReminders" -> {
                    val requestPermission =
                        call.argument<Boolean>("requestPermission") ?: false
                    handleScheduleDailyReminders(requestPermission, result)
                }

                "cancelDailyReminders" -> {
                    DailyReminderReceiver.cancelDailyReminders(applicationContext)
                    result.success(true)
                }

                "areNotificationsEnabled" -> {
                    result.success(hasNotificationPermission())
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            return true
        }
        return checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun handleScheduleDailyReminders(
        requestPermission: Boolean,
        result: MethodChannel.Result,
    ) {
        if (hasNotificationPermission()) {
            DailyReminderReceiver.scheduleDailyReminders(applicationContext)
            result.success(true)
            return
        }

        if (requestPermission && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pendingNotificationPermissionResult?.success(false)
            pendingNotificationPermissionResult = result
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_CODE_POST_NOTIFICATIONS,
            )
        } else {
            // Schedule alarms even if permission is not yet granted so they fire
            // once the user grants notification permission.
            DailyReminderReceiver.scheduleDailyReminders(applicationContext)
            result.success(false)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_CODE_POST_NOTIFICATIONS) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            DailyReminderReceiver.scheduleDailyReminders(applicationContext)
            pendingNotificationPermissionResult?.success(granted)
            pendingNotificationPermissionResult = null
        }
    }

    private fun openPlayStore(result: MethodChannel.Result) {
        val packageName = applicationContext.packageName
        val marketIntent = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("market://details?id=$packageName")
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            startActivity(marketIntent)
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            val webIntent = Intent(
                Intent.ACTION_VIEW,
                Uri.parse("https://play.google.com/store/apps/details?id=$packageName")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            try {
                startActivity(webIntent)
                result.success(true)
            } catch (e: Exception) {
                result.error(
                    "OPEN_STORE_FAILED",
                    e.localizedMessage ?: "Unable to open Play Store",
                    null
                )
            }
        }
    }

    private fun savePdfToDownloadsAsync(
        fileName: String,
        bytes: ByteArray,
        result: MethodChannel.Result
    ) {
        val mainHandler = Handler(Looper.getMainLooper())
        Thread {
            try {
                val savedLocation = savePdfToDownloads(fileName, bytes)
                mainHandler.post { result.success(savedLocation) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error(
                        "PDF_SAVE_ERROR",
                        e.localizedMessage ?: "Failed to save PDF",
                        null
                    )
                }
            }
        }.start()
    }

    private fun savePdfToDownloads(fileName: String, bytes: ByteArray): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = applicationContext.contentResolver
            val contentValues = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/pdf")
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }

            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, contentValues)
                ?: throw IllegalStateException("Unable to create MediaStore download entry")

            try {
                resolver.openOutputStream(uri)?.use { outputStream ->
                    outputStream.write(bytes)
                    outputStream.flush()
                } ?: throw IllegalStateException("Unable to open output stream for PDF")

                contentValues.clear()
                contentValues.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, contentValues, null, null)
                return "Downloads/$fileName"
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            val targetDir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir
            if (!targetDir.exists()) {
                targetDir.mkdirs()
            }
            val file = File(targetDir, fileName)
            FileOutputStream(file).use { outputStream ->
                outputStream.write(bytes)
                outputStream.flush()
            }
            return file.absolutePath
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleShareIntent(intent)
        handleWidgetLaunchIntent(intent, isInitial = true)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent)
        handleWidgetLaunchIntent(intent, isInitial = false)
    }

    private fun handleWidgetLaunchIntent(intent: Intent?, isInitial: Boolean) {
        val dataUri = intent?.data ?: return
        if (dataUri.scheme == "tracklet" && dataUri.host == "quick-expense") {
            val uriStr = dataUri.toString()
            if (isInitial) {
                initialWidgetUri = uriStr
            } else {
                homeWidgetBridge?.emitClickUri(uriStr)
            }
        }
    }

    private fun handleShareIntent(intent: Intent?) {

        if (intent?.action == Intent.ACTION_SEND) {

            pendingSharedText =
                intent.getStringExtra(Intent.EXTRA_TEXT)
        }
    }
}
