package com.ndevstudios.trackletsavebuddy

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context

class RecentEntriesWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        super.onUpdate(context, appWidgetManager, appWidgetIds)
        val widgetData = QuickExpenseWidgetSupport.getPrefs(context)
        for (appWidgetId in appWidgetIds) {
            QuickExpenseWidgetSupport.updateRecentEntriesWidget(
                context = context,
                appWidgetManager = appWidgetManager,
                appWidgetId = appWidgetId,
                widgetData = widgetData,
            )
        }
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        super.onDeleted(context, appWidgetIds)
        QuickExpenseWidgetSupport.cleanupInstanceData(
            QuickExpenseWidgetSupport.getPrefs(context),
            appWidgetIds,
        )
    }
}
