package com.ndevstudios.trackletsavebuddy

import android.app.ActivityOptions
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import org.json.JSONArray

internal data class RecentEntryItem(
    val desc: String,
    val amount: String,
    val isCredit: Boolean,
)

internal data class QuickExpenseWidgetSnapshot(
    val bookName: String,
    val bookBalance: String,
    val totalBalance: String,
    val totalIncome: String,
    val totalSpent: String,
    val monthSpent: String,
    val monthSegments: List<Float>,
    val recentEntries: List<RecentEntryItem>,
    val currencySymbol: String,
    val hasBooks: Boolean,
)

internal object QuickExpenseWidgetSupport {
    const val PREFERENCES_NAME = "HomeWidgetPreferences"
    const val LAUNCH_ACTION = "com.ndevstudios.trackletsavebuddy.action.QUICK_EXPENSE_LAUNCH"

    private const val KEY_DEFAULT_BOOK_NAME = "widget_default_book_name"
    private const val KEY_CURRENCY_SYMBOL = "widget_currency_symbol"
    private const val KEY_HAS_BOOKS = "widget_has_books"
    private const val KEY_TOTAL_BALANCE = "widget_total_balance"
    private const val KEY_TOTAL_INCOME = "widget_total_income"
    private const val KEY_TOTAL_SPENT = "widget_total_spent"
    private const val KEY_MONTH_SPENT = "widget_month_spent"
    private const val KEY_MONTH_SEGMENTS = "widget_month_segments"
    private const val KEY_BOOK_BALANCE = "widget_book_balance"
    private const val KEY_RECENT_ENTRIES_JSON = "widget_recent_entries_json"

    fun getPrefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)

    fun readSnapshot(
        widgetData: SharedPreferences,
        appWidgetId: Int,
    ): QuickExpenseWidgetSnapshot {
        val hasBooks = widgetData.getBoolean(KEY_HAS_BOOKS, false)
        val instanceName =
            widgetData.getString("widget_book_name_$appWidgetId", null)?.trim().orEmpty()
        val defaultName =
            widgetData.getString(KEY_DEFAULT_BOOK_NAME, null)?.trim().orEmpty()
        val resolvedBookName = when {
            instanceName.isNotEmpty() -> instanceName
            defaultName.isNotEmpty() -> defaultName
            hasBooks -> "Select book"
            else -> "No book yet"
        }

        val currency = widgetData.getString(KEY_CURRENCY_SYMBOL, "₹")?.trim().orEmpty()
            .ifEmpty { "₹" }

        val useInstance = instanceName.isNotEmpty()
        val instBalance =
            widgetData.getString("widget_book_balance_$appWidgetId", null)?.trim().orEmpty()
        val globalBalance =
            widgetData.getString(KEY_BOOK_BALANCE, null)?.trim().orEmpty()
        val bookBalance = (if (useInstance && instBalance.isNotEmpty()) instBalance else globalBalance)
            .ifEmpty { "${currency}0" }

        val totalBalance = widgetData.getString(KEY_TOTAL_BALANCE, null)?.trim().orEmpty()
            .ifEmpty { "${currency}0.00" }
        val totalIncome = widgetData.getString(KEY_TOTAL_INCOME, null)?.trim().orEmpty()
            .ifEmpty { "${currency}0" }
        val totalSpent = widgetData.getString(KEY_TOTAL_SPENT, null)?.trim().orEmpty()
            .ifEmpty { "${currency}0" }
        val monthSpent = widgetData.getString(KEY_MONTH_SPENT, null)?.trim().orEmpty()
            .ifEmpty { "${currency}0" }

        val segmentsRaw = widgetData.getString(KEY_MONTH_SEGMENTS, "[]").orEmpty()
        val segments = parseSegments(segmentsRaw)

        val entriesRaw = if (useInstance) {
            widgetData.getString("widget_recent_entries_json_$appWidgetId", null)
                ?: widgetData.getString(KEY_RECENT_ENTRIES_JSON, "[]")
        } else {
            widgetData.getString(KEY_RECENT_ENTRIES_JSON, "[]")
        }.orEmpty()
        val recentEntries = parseRecentEntries(entriesRaw)

        return QuickExpenseWidgetSnapshot(
            bookName = resolvedBookName,
            bookBalance = bookBalance,
            totalBalance = totalBalance,
            totalIncome = totalIncome,
            totalSpent = totalSpent,
            monthSpent = monthSpent,
            monthSegments = segments,
            recentEntries = recentEntries,
            currencySymbol = currency,
            hasBooks = hasBooks,
        )
    }

    private fun parseSegments(raw: String): List<Float> {
        return try {
            val arr = JSONArray(raw)
            val list = mutableListOf<Float>()
            for (i in 0 until arr.length()) {
                val v = arr.optDouble(i, 0.0).toFloat()
                if (v > 0f) list.add(v)
            }
            list
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun parseRecentEntries(raw: String): List<RecentEntryItem> {
        return try {
            val arr = JSONArray(raw)
            val list = mutableListOf<RecentEntryItem>()
            for (i in 0 until minOf(arr.length(), 3)) {
                val obj = arr.optJSONObject(i) ?: continue
                val desc = obj.optString("desc", "").trim()
                val amount = obj.optString("amount", "").trim()
                val isCredit = obj.optBoolean("isCredit", false)
                if (desc.isNotEmpty() && amount.isNotEmpty()) {
                    list.add(RecentEntryItem(desc = desc, amount = amount, isCredit = isCredit))
                }
            }
            list
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun buildLaunchPendingIntent(
        context: Context,
        appWidgetId: Int,
        mode: String? = null,
        requestCodeOffset: Int = 0,
    ): PendingIntent {
        val uriBuilder = Uri.Builder()
            .scheme("tracklet")
            .authority("quick-expense")
            .appendQueryParameter("widgetId", appWidgetId.toString())
        if (!mode.isNullOrBlank()) {
            uriBuilder.appendQueryParameter("mode", mode)
        }
        val intent = Intent(context, QuickExpenseActivity::class.java).apply {
            action = LAUNCH_ACTION
            data = uriBuilder.build()
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            flags = flags or PendingIntent.FLAG_IMMUTABLE
        }
        val reqCode = appWidgetId * 10 + requestCodeOffset
        if (Build.VERSION.SDK_INT >= 34) {
            val options = ActivityOptions.makeBasic()
            if (Build.VERSION.SDK_INT >= 35) {
                options.setPendingIntentCreatorBackgroundActivityStartMode(
                    ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                )
            } else {
                @Suppress("DEPRECATION")
                options.pendingIntentBackgroundActivityStartMode =
                    ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
            }
            return PendingIntent.getActivity(
                context,
                reqCode,
                intent,
                flags,
                options.toBundle(),
            )
        }
        return PendingIntent.getActivity(context, reqCode, intent, flags)
    }

    fun buildMainAppPendingIntent(context: Context, requestCode: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        return PendingIntent.getActivity(context, requestCode, intent, flags)
    }

    fun updateSmallWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        widgetData: SharedPreferences,
    ) {
        val snapshot = readSnapshot(widgetData, appWidgetId)
        val views = RemoteViews(context.packageName, R.layout.widget_quick_expense_small)
        views.setTextViewText(R.id.widget_book_name, snapshot.bookName)
        views.setTextViewText(R.id.widget_book_balance, snapshot.bookBalance)

        val addIntent = buildLaunchPendingIntent(context, appWidgetId)
        val openIntent = buildMainAppPendingIntent(context, appWidgetId + 10000)
        views.setOnClickPendingIntent(R.id.widget_root, openIntent)
        views.setOnClickPendingIntent(R.id.widget_add_button, addIntent)

        appWidgetManager.updateAppWidget(appWidgetId, views)
    }

    fun updateMediumWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        widgetData: SharedPreferences,
        @Suppress("UNUSED_PARAMETER") newOptions: Bundle? = null,
    ) {
        val snapshot = readSnapshot(widgetData, appWidgetId)
        val views = RemoteViews(context.packageName, R.layout.widget_quick_expense_medium)
        views.setTextViewText(R.id.widget_total_balance, snapshot.totalBalance)
        views.setTextViewText(R.id.widget_total_income, snapshot.totalIncome)
        views.setTextViewText(R.id.widget_total_spent, snapshot.totalSpent)

        val addIntent = buildLaunchPendingIntent(context, appWidgetId)
        val openIntent = buildMainAppPendingIntent(context, appWidgetId + 20000)
        views.setOnClickPendingIntent(R.id.widget_root, openIntent)
        views.setOnClickPendingIntent(R.id.widget_add_button, addIntent)

        appWidgetManager.updateAppWidget(appWidgetId, views)
    }

    fun updateSpentThisMonthWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        widgetData: SharedPreferences,
    ) {
        val snapshot = readSnapshot(widgetData, appWidgetId)
        val views = RemoteViews(context.packageName, R.layout.widget_spent_this_month)
        views.setTextViewText(R.id.widget_month_spent, snapshot.monthSpent)
        views.setImageViewBitmap(
            R.id.widget_donut_chart,
            renderDonutBitmap(context, snapshot.monthSegments),
        )

        val openIntent = buildMainAppPendingIntent(context, appWidgetId + 30000)
        views.setOnClickPendingIntent(R.id.widget_root, openIntent)

        appWidgetManager.updateAppWidget(appWidgetId, views)
    }

    fun updateQuickActionsWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
    ) {
        val views = RemoteViews(context.packageName, R.layout.widget_quick_actions)
        val expenseIntent = buildLaunchPendingIntent(
            context,
            appWidgetId,
            mode = "expense",
            requestCodeOffset = 1,
        )
        val incomeIntent = buildLaunchPendingIntent(
            context,
            appWidgetId,
            mode = "income",
            requestCodeOffset = 2,
        )
        views.setOnClickPendingIntent(R.id.widget_btn_expense, expenseIntent)
        views.setOnClickPendingIntent(R.id.widget_btn_income, incomeIntent)

        appWidgetManager.updateAppWidget(appWidgetId, views)
    }

    fun updateRecentEntriesWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        widgetData: SharedPreferences,
    ) {
        val snapshot = readSnapshot(widgetData, appWidgetId)
        val views = RemoteViews(context.packageName, R.layout.widget_recent_entries)
        views.setTextViewText(R.id.widget_book_name, snapshot.bookName)

        val rowIds = listOf(
            Triple(R.id.widget_entry_row_1, R.id.widget_entry_desc_1, R.id.widget_entry_amount_1),
            Triple(R.id.widget_entry_row_2, R.id.widget_entry_desc_2, R.id.widget_entry_amount_2),
            Triple(R.id.widget_entry_row_3, R.id.widget_entry_desc_3, R.id.widget_entry_amount_3),
        )
        val dividerIds = listOf(R.id.widget_entry_divider_1, R.id.widget_entry_divider_2)

        val entries = snapshot.recentEntries
        if (entries.isEmpty()) {
            views.setViewVisibility(R.id.widget_entries_empty, View.VISIBLE)
            for ((rowId, _, _) in rowIds) {
                views.setViewVisibility(rowId, View.GONE)
            }
            for (divId in dividerIds) {
                views.setViewVisibility(divId, View.GONE)
            }
        } else {
            views.setViewVisibility(R.id.widget_entries_empty, View.GONE)
            val incomeColor = ContextCompat.getColor(context, R.color.widget_income_text)
            val expenseColor = ContextCompat.getColor(context, R.color.widget_expense_text)

            for (i in rowIds.indices) {
                val (rowId, descId, amountId) = rowIds[i]
                if (i < entries.size) {
                    val item = entries[i]
                    views.setViewVisibility(rowId, View.VISIBLE)
                    views.setTextViewText(descId, item.desc)
                    views.setTextViewText(amountId, item.amount)
                    views.setTextColor(amountId, if (item.isCredit) incomeColor else expenseColor)
                } else {
                    views.setViewVisibility(rowId, View.GONE)
                }
            }
            views.setViewVisibility(
                dividerIds[0],
                if (entries.size > 1) View.VISIBLE else View.GONE,
            )
            views.setViewVisibility(
                dividerIds[1],
                if (entries.size > 2) View.VISIBLE else View.GONE,
            )
        }

        val openIntent = buildMainAppPendingIntent(context, appWidgetId + 40000)
        views.setOnClickPendingIntent(R.id.widget_root, openIntent)

        appWidgetManager.updateAppWidget(appWidgetId, views)
    }

    private fun renderDonutBitmap(context: Context, segments: List<Float>): Bitmap {
        val isNight = (context.resources.configuration.uiMode and
            Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val sizePx = 220
        val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val strokeWidth = 34f
        val pad = strokeWidth / 2f + 6f
        val rect = RectF(pad, pad, sizePx - pad, sizePx - pad)

        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            this.strokeWidth = strokeWidth
            strokeCap = Paint.Cap.BUTT
        }

        val palette = if (isNight) {
            intArrayOf(
                Color.parseColor("#5EA080"), // Sage mint
                Color.parseColor("#A5B2A3"), // Pale sage gray
                Color.parseColor("#BFA065"), // Warm ochre
                Color.parseColor("#3C453E"), // Deep olive gray
            )
        } else {
            intArrayOf(
                Color.parseColor("#1E4D38"), // Forest green
                Color.parseColor("#8FA896"), // Sage green
                Color.parseColor("#A89166"), // Warm ochre
                Color.parseColor("#E5E1D7"), // Warm stone
            )
        }

        val total = segments.sum()
        if (total <= 0f) {
            paint.color = Color.parseColor(if (isNight) "#3C453E" else "#E5E1D7")
            canvas.drawArc(rect, 0f, 360f, false, paint)
            return bitmap
        }

        var startAngle = -90f
        for (i in segments.indices) {
            val sweep = (segments[i] / total) * 360f
            paint.color = palette[i % palette.size]
            canvas.drawArc(rect, startAngle, sweep, false, paint)
            startAngle += sweep
        }

        return bitmap
    }

    fun cleanupInstanceData(widgetData: SharedPreferences, appWidgetIds: IntArray) {
        val editor = widgetData.edit()
        for (id in appWidgetIds) {
            editor.remove("widget_book_id_$id")
            editor.remove("widget_book_name_$id")
            editor.remove("widget_book_balance_$id")
            editor.remove("widget_recent_desc_$id")
            editor.remove("widget_recent_amount_$id")
            editor.remove("widget_recent_meta_$id")
            editor.remove("widget_recent_entries_json_$id")
        }
        editor.apply()
    }
}
