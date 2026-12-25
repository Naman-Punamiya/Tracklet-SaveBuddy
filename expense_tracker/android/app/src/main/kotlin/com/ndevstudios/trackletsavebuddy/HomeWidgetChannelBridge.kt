package com.ndevstudios.trackletsavebuddy

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

internal class HomeWidgetChannelBridge(
    private val context: Context,
    private val onConsumeInitialUri: () -> String?,
    private val onOpenMainAppRequested: (() -> Unit)? = null,
    private val onClosePopupRequested: (() -> Unit)? = null,
) {
    companion object {
        const val METHOD_CHANNEL = "expense_tracker/home_widget"
        const val EVENT_CHANNEL = "expense_tracker/home_widget_updates"
    }

    private var widgetClickSink: EventChannel.EventSink? = null

    fun attach(flutterEngine: FlutterEngine) {
        val methodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            METHOD_CHANNEL,
        )
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "saveWidgetData" -> {
                    val id = call.argument<String>("id")
                    val data = call.argument<Any>("data")
                    if (id.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing widget data id", null)
                        return@setMethodCallHandler
                    }
                    val editor = QuickExpenseWidgetSupport.getPrefs(context).edit()
                    when (data) {
                        null -> editor.remove(id)
                        is Boolean -> editor.putBoolean(id, data)
                        is String -> editor.putString(id, data)
                        is Int -> editor.putInt(id, data)
                        is Long -> editor.putLong(id, data)
                        is Float -> editor.putFloat(id, data)
                        is Double -> editor.putFloat(id, data.toFloat())
                        else -> {
                            result.error("INVALID_TYPE", "Unsupported type", null)
                            return@setMethodCallHandler
                        }
                    }
                    result.success(editor.commit())
                }

                "getWidgetData" -> {
                    val id = call.argument<String>("id")
                    val defaultValue = call.argument<Any>("defaultValue")
                    if (id.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing widget data id", null)
                        return@setMethodCallHandler
                    }
                    val prefs = QuickExpenseWidgetSupport.getPrefs(context)
                    result.success(prefs.all[id] ?: defaultValue)
                }

                "updateWidget" -> {
                    val qualifiedName = call.argument<String>("qualifiedAndroidName")
                    val androidName = call.argument<String>("android")
                    val targetName = qualifiedName
                        ?: androidName?.let { "${context.packageName}.$it" }
                    if (targetName.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing widget provider name", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val clazz = Class.forName(targetName)
                        val component = ComponentName(context, clazz)
                        val manager = AppWidgetManager.getInstance(context)
                        val ids = manager.getAppWidgetIds(component)
                        if (ids.isNotEmpty()) {
                            val updateIntent = Intent(context, clazz).apply {
                                action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
                                putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
                            }
                            context.sendBroadcast(updateIntent)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("WIDGET_UPDATE_ERROR", e.localizedMessage, null)
                    }
                }

                "getInstalledWidgetIds" -> {
                    val manager = AppWidgetManager.getInstance(context)
                    val allIds = mutableListOf<Int>()
                    val providers = listOf(
                        QuickExpenseSmallWidgetProvider::class.java,
                        QuickExpenseMediumWidgetProvider::class.java,
                        SpentThisMonthWidgetProvider::class.java,
                        QuickActionsWidgetProvider::class.java,
                        RecentEntriesWidgetProvider::class.java,
                    )
                    for (provider in providers) {
                        val ids = manager.getAppWidgetIds(ComponentName(context, provider))
                        allIds.addAll(ids.toList())
                    }
                    result.success(allIds)
                }

                "initiallyLaunchedFromHomeWidget" -> {
                    result.success(onConsumeInitialUri())
                }

                "openMainApp" -> {
                    onOpenMainAppRequested?.invoke()
                    result.success(true)
                }

                "closePopup" -> {
                    onClosePopupRequested?.invoke()
                    result.success(true)
                }

                "requestPinWidget" -> {
                    val qualifiedName = call.argument<String>("qualifiedAndroidName")
                    val androidName = call.argument<String>("android")
                    val targetName = qualifiedName
                        ?: androidName?.let { "${context.packageName}.$it" }
                    if (targetName.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing widget provider name", null)
                        return@setMethodCallHandler
                    }
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val clazz = Class.forName(targetName)
                        val component = ComponentName(context, clazz)
                        val manager = AppWidgetManager.getInstance(context)
                        if (manager.isRequestPinAppWidgetSupported) {
                            result.success(manager.requestPinAppWidget(component, null, null))
                        } else {
                            result.success(false)
                        }
                    } catch (e: Exception) {
                        result.error("WIDGET_PIN_ERROR", e.localizedMessage, null)
                    }
                }

                else -> result.notImplemented()
            }
        }

        val eventChannel = EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            EVENT_CHANNEL,
        )
        eventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                widgetClickSink = events
            }

            override fun onCancel(arguments: Any?) {
                widgetClickSink = null
            }
        })
    }

    fun emitClickUri(uriString: String) {
        widgetClickSink?.success(uriString)
    }
}
