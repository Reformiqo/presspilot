package com.thetinyappcompany.presspilot

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * Home-screen fleet-status widget. Data is pushed from Dart
 * (lib/core/notifications/widget_data_publisher.dart) after every background
 * poll — updatePeriodMillis is 0, the widget never fetches on its own.
 */
class FleetWidgetProvider : HomeWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.fleet_widget).apply {
                val active = widgetData.getInt("fleet_active", 0)
                val down = widgetData.getInt("fleet_down", 0)
                val unreachable = widgetData.getInt("fleet_unreachable", 0)
                val unread = widgetData.getInt("unread_count", 0)
                val updatedAt = widgetData.getString("updated_at", "") ?: ""

                setTextViewText(R.id.widget_active, "● $active up")
                setTextViewText(R.id.widget_down, "● $down down")
                setTextViewText(R.id.widget_unreachable, "● $unreachable unreachable")
                setTextViewText(
                    R.id.widget_unread,
                    when (unread) {
                        0 -> "No unread notifications"
                        1 -> "1 unread notification"
                        else -> "$unread unread notifications"
                    }
                )
                setTextViewText(R.id.widget_updated, formatUpdated(updatedAt))

                setOnClickPendingIntent(
                    R.id.widget_root,
                    HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java)
                )
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }

    /** ISO-8601 local timestamp -> "as of HH:mm"; honest staleness label. */
    private fun formatUpdated(iso: String): String {
        if (iso.length < 16) return "waiting for sync"
        return "as of " + iso.substring(11, 16)
    }
}
