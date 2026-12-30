package com.peerloomllc.satscream

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle

/**
 * Opens without a screen when the user places a widget and starts the price checks. Android lets
 * an activity start the service, but not the widget's own broadcast while the app is closed.
 */
class WidgetSetupActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val widgetId = intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID
        )
        BitcoinWidget.updateAppWidget(this, AppWidgetManager.getInstance(this), widgetId)
        BitcoinService.startIfNeeded(this)

        setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId))
        finish()
    }
}
