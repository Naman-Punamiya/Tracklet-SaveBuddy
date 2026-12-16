package com.ndevstudios.trackletsavebuddy

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.os.Bundle

class QuickExpenseMediumWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        super.onUpdate(context, appWidgetManager, appWidgetIds)
        val widgetData = QuickExpenseWidgetSupport.getPrefs(context)
        for (appWidgetId in appWidgetIds) {
            QuickExpenseWidgetSupport.updateMediumWidget(
                context = context,
                appWidgetManager = appWidgetManager,
                appWidgetId = appWidgetId,
                widgetData = widgetData,
            )
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        QuickExpenseWidgetSupport.updateMediumWidget(
            context = context,
            appWidgetManager = appWidgetManager,
            appWidgetId = appWidgetId,
            widgetData = QuickExpenseWidgetSupport.getPrefs(context),
            newOptions = newOptions,
        )
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        super.onDeleted(context, appWidgetIds)
        QuickExpenseWidgetSupport.cleanupInstanceData(
            QuickExpenseWidgetSupport.getPrefs(context),
            appWidgetIds,
        )
    }
}
