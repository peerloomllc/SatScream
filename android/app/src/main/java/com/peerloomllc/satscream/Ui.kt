package com.peerloomllc.satscream

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.children
import com.google.android.material.dialog.MaterialAlertDialogBuilder

const val COINGECKO_URL = "https://www.coingecko.com"

/** The one kind of message in the app: centered, with the app's round buttons. */
fun Activity.showPopup(
    title: String,
    message: String? = null,
    button: String = getString(R.string.ok),
    onButton: () -> Unit = {},
    secondButton: String? = null,
    onSecondButton: () -> Unit = {},
    cancelable: Boolean = true
) {
    if (isFinishing || isDestroyed) return

    val view = View.inflate(this, R.layout.popup, null)
    val dialog = MaterialAlertDialogBuilder(this, R.style.ThemeOverlay_SatScream_Popup)
        .setView(view)
        .setCancelable(cancelable)
        .create()
    // Not shown, but read out by TalkBack when the pop-up opens
    dialog.window?.setTitle(title)

    view.findViewById<TextView>(R.id.tvPopupTitle).text = title
    view.findViewById<TextView>(R.id.tvPopupMessage).apply {
        text = message
        visibility = if (message == null) View.GONE else View.VISIBLE
    }
    view.findViewById<Button>(R.id.btnPopup).apply {
        text = button
        setOnClickListener { dialog.dismiss(); onButton() }
    }
    view.findViewById<Button>(R.id.btnPopupSecond).apply {
        text = secondButton
        visibility = if (secondButton == null) View.GONE else View.VISIBLE
        setOnClickListener { dialog.dismiss(); onSecondButton() }
    }
    dialog.show()
}

/** Two buttons side by side go below each other when the phone's text size is large. */
fun LinearLayout.stackIfTextIsLarge() {
    if (resources.configuration.fontScale < 1.5f) return
    orientation = LinearLayout.VERTICAL
    for (child in children) {
        child.layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = resources.getDimensionPixelSize(R.dimen.spacing_small) }
    }
}

fun Activity.openWebsite(url: String) {
    try {
        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
    } catch (e: ActivityNotFoundException) {
        showPopup(getString(R.string.no_browser), url)
    }
}
