package com.ndevstudios.trackletsavebuddy

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context

class SpentThisMonthWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        super.onUpdate(context, appWidgetManager, appWidgetIds)
        val widgetData = QuickExpenseWidgetSupport.getPrefs(context)
        for (appWidgetId in appWidgetIds) {
            QuickExpenseWidgetSupport.updateSpentThisMonthWidget(
                context = context,
                appWidgetManager = appWidgetManager,
                appWidgetId = appWidgetId,
                widgetData = widgetData,
            )
        }
    }
}
