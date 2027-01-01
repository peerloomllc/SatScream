package com.peerloomllc.satscream

import android.Manifest
import com.peerloomllc.satscream.R
import android.annotation.SuppressLint
import android.app.ActivityOptions
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.graphics.Paint
import android.os.Build
import android.os.Bundle
import android.text.format.DateUtils
import android.view.HapticFeedbackConstants
import android.view.View
import android.widget.Button
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.RequiresApi
import androidx.appcompat.app.AppCompatActivity
import androidx.appcompat.app.AppCompatDelegate
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat.AccessibilityActionCompat
import com.google.android.material.bottomsheet.BottomSheetBehavior
import com.google.android.material.bottomsheet.BottomSheetDialog
import com.google.android.material.button.MaterialButtonToggleGroup
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class MainActivity : AppCompatActivity() {

    private lateinit var tvPrice: TextView
    private lateinit var unitSwitch: MaterialButtonToggleGroup
    private lateinit var tvLastUpdated: TextView
    private lateinit var btnDarkMode: ImageButton
    private lateinit var btnWidgetBg: ImageButton

    // Alert buttons
    private lateinit var btnSetPumpAlert: Button
    private lateinit var tvPumpAlertStatus: TextView

    private lateinit var btnSetDumpAlert: Button
    private lateinit var tvDumpAlertStatus: TextView

    // Alert-hit rocket burst: rocket ImageViews are created on the fly and added
    // behind the content; these track the live ones so a new burst can clear them.
    private lateinit var rootFrame: android.widget.FrameLayout
    private val burstSets = mutableListOf<android.animation.AnimatorSet>()
    private val burstViews = mutableListOf<ImageView>()
    // Previous triggered states, so we fire the burst for whichever alert *just*
    // crossed (false -> true) rather than on every price tick. This also means a
    // dump hit shows the dump rocket even while a pump alert is still latched (and
    // vice-versa) — no priority masking.
    private var prevPumpTriggered = false
    private var prevDumpTriggered = false

    private var isBitcoinStandardMode = false
    private var currentPrice: Double? = null

    // Info button
    private lateinit var btnInfo: ImageButton

    // Audio settings button
    private lateinit var btnAudioSettings: ImageButton

    private val dateFormat = SimpleDateFormat("hh:mm:ss a", Locale.US)

    // Event-driven UI refresh: BitcoinService writes the latest price/alert state to
    // SharedPreferences, so we update only when a relevant key actually changes instead of
    // polling once per second. The service writes via apply() on a background thread, so the
    // callback can fire off the main thread — marshal UI work back with runOnUiThread.
    private val prefsListener =
        SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            when (key) {
                Prefs.LAST_PRICE, Prefs.LAST_UPDATE_AT,
                Prefs.PUMP_TRIGGERED, Prefs.DUMP_TRIGGERED ->
                    runOnUiThread { loadPriceFromPrefs() }
            }
        }

    @RequiresApi(Build.VERSION_CODES.R)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Check if this is first launch
        val sharedPrefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
        val welcomeShown = sharedPrefs.getBoolean(Prefs.WELCOME_SHOWN, false)

        if (!welcomeShown) {
            // First launch - show welcome screen
            val intent = Intent(this, WelcomeActivity::class.java)
            startActivity(intent)
            finish()
            return
        }

        // Load and apply dark mode preference BEFORE setContentView
        val isDarkMode = sharedPrefs.getBoolean(Prefs.DARK_MODE, false)

        AppCompatDelegate.setDefaultNightMode(
            if (isDarkMode) AppCompatDelegate.MODE_NIGHT_YES
            else AppCompatDelegate.MODE_NIGHT_NO
        )

        setContentView(R.layout.activity_main)

        // Request notification permission for Android 13+ (CRITICAL FOR NOTIFICATIONS)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 100)
            }
        }

        // Initialize all views
        tvPrice = findViewById(R.id.tvPrice)
        unitSwitch = findViewById(R.id.unitSwitch)
        tvLastUpdated = findViewById(R.id.tvLastUpdated)
        btnDarkMode = findViewById(R.id.btnDarkMode)
        btnWidgetBg = findViewById(R.id.btnWidgetBg)

        btnSetPumpAlert = findViewById(R.id.btnSetPumpAlert)
        tvPumpAlertStatus = findViewById(R.id.tvPumpAlertStatus)

        btnSetDumpAlert = findViewById(R.id.btnSetDumpAlert)
        tvDumpAlertStatus = findViewById(R.id.tvDumpAlertStatus)

        rootFrame = findViewById(R.id.rootFrame)

        btnInfo = findViewById(R.id.btnInfo)
        btnAudioSettings = findViewById(R.id.btnAudioSettings)

        // Load Bitcoin Standard mode preference
        isBitcoinStandardMode = sharedPrefs.getBoolean(Prefs.BITCOIN_STANDARD_MODE, false)

        setupUnitSwitch()
        findViewById<LinearLayout>(R.id.llAlertButtons).stackIfTextIsLarge()

        findViewById<TextView>(R.id.tvPoweredBy).apply {
            paintFlags = paintFlags or Paint.UNDERLINE_TEXT_FLAG
            setOnClickListener { openWebsite(COINGECKO_URL) }
        }

        // Setup Dark Mode toggle (after views are initialized)
        setupDarkModeToggle(isDarkMode)

        // Setup widget background toggle (theme vs transparent)
        setupWidgetBackgroundToggle()

        // Setup info button
        setupInfoButton()

        // Setup audio settings button
        setupAudioSettingsButton()

        // Setup UI
        setupAlertUI()

        // Seed the "previously triggered" flags from the saved state so an
        // already-latched alert isn't treated as a fresh fire on launch or on
        // activity recreation (e.g. toggling dark mode). The burst should only
        // play on a genuine trigger transition while the screen is open.
        prevPumpTriggered = sharedPrefs.getBoolean(Prefs.PUMP_TRIGGERED, false)
        prevDumpTriggered = sharedPrefs.getBoolean(Prefs.DUMP_TRIGGERED, false)

        // Load initial price from SharedPreferences (set by BitcoinService)
        loadPriceFromPrefs()
        // Live updates are driven by the SharedPreferences listener registered in onResume().

        // Without new prices nothing changes in the preferences, but the shown age still grows
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                while (true) {
                    renderLastUpdated()
                    delay(60_000)
                }
            }
        }

        showSoundNotice()
    }

    private fun setupDarkModeToggle(isDarkMode: Boolean) {
        val sharedPrefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)

        // Icon shows the current theme (moon when dark, sun when light); tap flips it.
        btnDarkMode.setImageResource(if (isDarkMode) R.drawable.ic_moon else R.drawable.ic_sun)

        btnDarkMode.setOnClickListener { view ->
            view.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK)
            val newMode = !isDarkMode

            // Save preference
            sharedPrefs.edit { putBoolean(Prefs.DARK_MODE, newMode) }

            // Update widget with new theme
            BitcoinWidget.updateAllWidgets(this)

            // Apply new mode (recreates activity; onCreate re-reads the pref and
            // refreshes the icon).
            AppCompatDelegate.setDefaultNightMode(
                if (newMode) AppCompatDelegate.MODE_NIGHT_YES
                else AppCompatDelegate.MODE_NIGHT_NO
            )
        }
    }

    private fun setupWidgetBackgroundToggle() {
        val sharedPrefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)

        // A dimmed icon hints "see-through"; full opacity hints a solid themed container.
        fun reflectState(transparent: Boolean) {
            btnWidgetBg.alpha = if (transparent) 0.7f else 1.0f
        }
        reflectState(sharedPrefs.getBoolean(Prefs.WIDGET_TRANSPARENT, false))

        btnWidgetBg.setOnClickListener { view ->
            view.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK)
            val newTransparent = !sharedPrefs.getBoolean(Prefs.WIDGET_TRANSPARENT, false)

            sharedPrefs.edit { putBoolean(Prefs.WIDGET_TRANSPARENT, newTransparent) }
            reflectState(newTransparent)

            // Repaint widgets with the new background
            BitcoinWidget.updateAllWidgets(this)

            showPopup(getString(if (newTransparent) R.string.widget_bg_transparent else R.string.widget_bg_theme))
        }
    }

    private fun setupInfoButton() {
        btnInfo.setOnClickListener {
            it.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK)
            val intent = Intent(this, AboutActivity::class.java)

            // Use ActivityOptions for slide animation (modern approach)
            val options = ActivityOptions.makeCustomAnimation(
                this,
                android.R.anim.slide_in_left,
                android.R.anim.slide_out_right
            )
            startActivity(intent, options.toBundle())
        }
    }

    private fun setupAudioSettingsButton() {
        btnAudioSettings.setOnClickListener {
            it.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK)
            val intent = Intent(this, AudioSettingsActivity::class.java)
            val options = ActivityOptions.makeCustomAnimation(
                this,
                android.R.anim.slide_in_left,
                android.R.anim.slide_out_right
            )
            startActivity(intent, options.toBundle())
        }
    }

    /** The switch and a tap on the price do the same: show dollars or sats per dollar. */
    private fun setupUnitSwitch() {
        tvPrice.contentDescription = getString(R.string.desc_price_content, getString(R.string.loading))
        ViewCompat.replaceAccessibilityAction(
            tvPrice, AccessibilityActionCompat.ACTION_CLICK, getString(R.string.desc_switch_unit), null
        )
        tvPrice.setOnClickListener {
            it.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK)
            setBitcoinStandardMode(!isBitcoinStandardMode)
        }

        unitSwitch.check(if (isBitcoinStandardMode) R.id.btnUnitSats else R.id.btnUnitDollars)
        unitSwitch.addOnButtonCheckedListener { _, checkedId, isChecked ->
            if (isChecked) setBitcoinStandardMode(checkedId == R.id.btnUnitSats)
        }
    }

    private fun setBitcoinStandardMode(on: Boolean) {
        if (on == isBitcoinStandardMode) return
        isBitcoinStandardMode = on
        unitSwitch.check(if (on) R.id.btnUnitSats else R.id.btnUnitDollars)

        // Save preference
        getSharedPreferences(Prefs.FILE, MODE_PRIVATE).edit { putBoolean(Prefs.BITCOIN_STANDARD_MODE, on) }

        // Update widget with new mode
        BitcoinWidget.updateAllWidgets(this)

        // Update display with current price
        currentPrice?.let { price ->
            updatePriceDisplay(price)
        }

        // Update alert status display (also reflects HIT state / icons consistently)
        updateAlertStatusDisplays()
    }

    /** Once after the update that made alert sounds follow the phone's silent mode. */
    private fun showSoundNotice() {
        val sharedPrefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
        if (sharedPrefs.getBoolean(Prefs.SOUND_NOTICE_SHOWN, false)) return

        fun choose(alwaysOn: Boolean) {
            sharedPrefs.edit {
                putBoolean(Prefs.SOUND_ALWAYS_ON, alwaysOn)
                putBoolean(Prefs.SOUND_NOTICE_SHOWN, true)
            }
            BitcoinService.cancelSoundNotice(this)
        }
        showPopup(
            title = getString(R.string.sound_notice_title),
            message = getString(R.string.sound_notice_message),
            button = getString(R.string.sound_follow_silent),
            onButton = { choose(alwaysOn = false) },
            secondButton = getString(R.string.sound_always),
            onSecondButton = { choose(alwaysOn = true) },
            cancelable = false
        )
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun setupAlertUI() {
        // Pump alert button - show bottom sheet
        btnSetPumpAlert.setOnClickListener { view ->
            view.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
            showPriceInputBottomSheet(isPump = true)
        }

        // Dump alert button - show bottom sheet
        btnSetDumpAlert.setOnClickListener { view ->
            view.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
            showPriceInputBottomSheet(isPump = false)
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    @SuppressLint("InflateParams")
    private fun showPriceInputBottomSheet(isPump: Boolean) {
        // Custom theme rounds + colors the sheet's own surface (see themes.xml), so
        // no secondary background peeks out behind the rounded corners.
        val bottomSheetDialog = BottomSheetDialog(this, R.style.Theme_SatScream_BottomSheetDialog)
        val bottomSheetView = layoutInflater.inflate(R.layout.bottom_sheet_price_input, null)
        bottomSheetDialog.setContentView(bottomSheetView)

        // Large text makes the sheet taller than the part that opens by default
        bottomSheetDialog.behavior.skipCollapsed = true
        bottomSheetDialog.behavior.state = BottomSheetBehavior.STATE_EXPANDED

        val sharedPrefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
        val savedTarget = sharedPrefs.getFloat(if (isPump) Prefs.PUMP_TARGET else Prefs.DUMP_TARGET, 0f)
        val savedIsSats = sharedPrefs.getBoolean(
            if (isPump) Prefs.PUMP_IS_BITCOIN_MODE else Prefs.DUMP_IS_BITCOIN_MODE, false
        )
        val hasTarget = savedTarget > 0f

        // Set title based on alert type
        val tvTitle = bottomSheetView.findViewById<TextView>(R.id.tvBottomSheetTitle)
        tvTitle.setText(
            when {
                hasTarget && isPump -> R.string.bottom_sheet_title_pump_change
                hasTarget -> R.string.bottom_sheet_title_dump_change
                isPump -> R.string.bottom_sheet_title_pump
                else -> R.string.bottom_sheet_title_dump
            }
        )

        // Get views
        val tvPriceInput = bottomSheetView.findViewById<TextView>(R.id.tvPriceInput)
        val btnCreateAlert = bottomSheetView.findViewById<Button>(R.id.btnCreateAlert)
        val btnCancel = bottomSheetView.findViewById<Button>(R.id.btnCancel)
        val btnRemoveAlert = bottomSheetView.findViewById<Button>(R.id.btnRemoveAlert)
        bottomSheetView.findViewById<LinearLayout>(R.id.llSheetButtons).stackIfTextIsLarge()
        if (hasTarget) {
            btnCreateAlert.setText(R.string.btn_save)
            btnRemoveAlert.visibility = View.VISIBLE
        }

        // Number buttons
        val numberButtons = listOf(
            bottomSheetView.findViewById<Button>(R.id.btn0),
            bottomSheetView.findViewById<Button>(R.id.btn1),
            bottomSheetView.findViewById<Button>(R.id.btn2),
            bottomSheetView.findViewById<Button>(R.id.btn3),
            bottomSheetView.findViewById<Button>(R.id.btn4),
            bottomSheetView.findViewById<Button>(R.id.btn5),
            bottomSheetView.findViewById<Button>(R.id.btn6),
            bottomSheetView.findViewById<Button>(R.id.btn7),
            bottomSheetView.findViewById<Button>(R.id.btn8),
            bottomSheetView.findViewById<Button>(R.id.btn9)
        )

        val btnBackspace = bottomSheetView.findViewById<Button>(R.id.btnBackspace)
        val btnClear = bottomSheetView.findViewById<Button>(R.id.btnClear)

        // Starts with the saved target. The first digit typed replaces it.
        val savedInput = if (hasTarget) targetInShownUnit(savedTarget, savedIsSats).toString() else ""
        var currentInput = savedInput
        var replaceOnDigit = true

        // Update display
        @SuppressLint("SetTextI18n")
        fun updateDisplay() {
            if (isBitcoinStandardMode) {
                // Bitcoin Standard Mode: Show number with "/$" suffix
                tvPriceInput.text = if (currentInput.isEmpty()) {
                    "0/$"
                } else {
                    val number = currentInput.toLongOrNull() ?: 0L
                    String.format(Locale.US, "%,d/$", number)
                }
            } else {
                // Fiat Mode: Show "$" prefix
                tvPriceInput.text = if (currentInput.isEmpty()) {
                    "$0"
                } else {
                    val number = currentInput.toLongOrNull() ?: 0L
                    String.format(Locale.US, "$%,d", number)
                }
            }
        }

        // Initialize display when bottom sheet loads
        updateDisplay()

        // Number button clicks
        numberButtons.forEachIndexed { index, button ->
            button.setOnClickListener {
                it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                if (replaceOnDigit) currentInput = ""
                replaceOnDigit = false
                // Limit to 10 digits
                if (currentInput.length < 10) {
                    currentInput += index.toString()
                    updateDisplay()
                }
            }
        }

        // Backspace
        btnBackspace.setOnClickListener {
            it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            replaceOnDigit = false
            if (currentInput.isNotEmpty()) {
                currentInput = currentInput.dropLast(1)
                updateDisplay()
            }
        }

        // Clear
        btnClear.setOnClickListener {
            it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            currentInput = ""
            updateDisplay()
        }

        // Cancel
        btnCancel.setOnClickListener {
            it.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK)
            bottomSheetDialog.dismiss()
        }

        // Create or change the alert
        btnCreateAlert.setOnClickListener {
            it.performHapticFeedback(HapticFeedbackConstants.CONFIRM)

            val target = currentInput.toFloatOrNull() ?: 0f
            val price = recentPrice()
            val alreadyFired = sharedPrefs.getBoolean(if (isPump) Prefs.PUMP_TRIGGERED else Prefs.DUMP_TRIGGERED, false)
            when {
                target <= 0f ->
                    showPopup(getString(R.string.no_target_title), getString(R.string.no_target_message))

                // Not changed: the target stays exactly as it was typed, in its own unit
                currentInput == savedInput && !alreadyFired -> bottomSheetDialog.dismiss()

                price != null && isTargetPassed(isPump, target, price) ->
                    showPopup(
                        getString(R.string.target_passed_title),
                        getString(
                            when {
                                isBitcoinStandardMode && isPump -> R.string.pump_passed_sats
                                isBitcoinStandardMode -> R.string.dump_passed_sats
                                isPump -> R.string.pump_passed_dollars
                                else -> R.string.dump_passed_dollars
                            },
                            formatPrice(price)
                        )
                    )

                else -> {
                    sharedPrefs.edit {
                        putFloat(if (isPump) Prefs.PUMP_TARGET else Prefs.DUMP_TARGET, target)
                        putBoolean(if (isPump) Prefs.PUMP_TRIGGERED else Prefs.DUMP_TRIGGERED, false)
                        putBoolean(
                            if (isPump) Prefs.PUMP_IS_BITCOIN_MODE else Prefs.DUMP_IS_BITCOIN_MODE,
                            isBitcoinStandardMode
                        )
                    }
                    updateAlertStatusDisplays()
                    // "Stop" may have been tapped since the app was opened
                    BitcoinService.resume(this)
                    bottomSheetDialog.dismiss()

                    // Sats per dollar falls when BTC rises
                    val whenAbove = isPump != isBitcoinStandardMode
                    val message = getString(
                        if (whenAbove) R.string.alert_when_above else R.string.alert_when_below,
                        formatInShownUnit(target.toLong())
                    )
                    showPopup(
                        getString(if (isPump) R.string.pump_set_title else R.string.dump_set_title),
                        if (price != null) message else message + "\n\n" + getString(R.string.alert_not_compared)
                    )
                }
            }
        }

        btnRemoveAlert.setOnClickListener {
            it.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
            sharedPrefs.edit {
                remove(if (isPump) Prefs.PUMP_TARGET else Prefs.DUMP_TARGET)
                remove(if (isPump) Prefs.PUMP_TRIGGERED else Prefs.DUMP_TRIGGERED)
            }
            updateAlertStatusDisplays()
            bottomSheetDialog.dismiss()
            showPopup(getString(if (isPump) R.string.pump_removed_title else R.string.dump_removed_title))
        }

        bottomSheetDialog.show()
    }

    /** The last price, or null when there is none or it is too old to compare a target with. */
    private fun recentPrice(): Double? {
        val sharedPrefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
        val price = sharedPrefs.getFloat(Prefs.LAST_PRICE, 0f).toDouble()
        return price.takeIf { it > 0 && !BtcPrice.isOld(sharedPrefs.getLong(Prefs.LAST_UPDATE_AT, 0L)) }
    }

    /** Whether a new target in the unit on screen would set off its alert right away. */
    private fun isTargetPassed(isPump: Boolean, target: Float, price: Double): Boolean =
        PriceAlert.check(isPump, target, isBitcoinStandardMode, triggered = false, price) == PriceAlert.Result.FIRE

    private fun loadPriceFromPrefs() {
        val sharedPrefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
        val lastPrice = sharedPrefs.getFloat(Prefs.LAST_PRICE, 0f)

        if (lastPrice > 0f) {
            // Capture the previous price before updatePriceDisplay overwrites it, so we
            // only flash on a genuine price change (not on alert-flag writes or resume).
            val previousPrice = currentPrice
            val newPrice = lastPrice.toDouble()

            updatePriceDisplay(newPrice)
            renderLastUpdated()

            if (previousPrice != null && newPrice != previousPrice) {
                flashPrice(up = newPrice > previousPrice)
            }
        }

        // Update alert status displays based on triggered state
        updateAlertStatusDisplays()
    }

    @SuppressLint("SetTextI18n")
    private fun renderLastUpdated() {
        val updatedAt = getSharedPreferences(Prefs.FILE, MODE_PRIVATE).getLong(Prefs.LAST_UPDATE_AT, 0L)
        tvLastUpdated.text = when {
            updatedAt == 0L -> "Waiting for update..."
            BtcPrice.isOld(updatedAt) -> "Last updated: " + DateUtils.getRelativeTimeSpanString(
                updatedAt, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS
            )
            else -> "Last updated: ${dateFormat.format(Date(updatedAt))}"
        }
    }

    // Briefly tints the hero price green/red and gives it a small spring pulse on each
    // real tick. Always reflects BTC (USD) direction, even in Bitcoin Standard mode.
    private fun flashPrice(up: Boolean) {
        val flashColor = ContextCompat.getColor(this, if (up) R.color.price_up else R.color.price_down)
        val baseColor = ContextCompat.getColor(this, R.color.text_primary)

        tvPrice.animate().cancel()
        tvPrice.setTextColor(flashColor)
        tvPrice.scaleX = 1f
        tvPrice.scaleY = 1f
        tvPrice.animate()
            .scaleX(1.06f).scaleY(1.06f)
            .setDuration(120)
            .withEndAction {
                tvPrice.animate().scaleX(1f).scaleY(1f).setDuration(180).start()
            }
            .start()
        tvPrice.postDelayed({ tvPrice.setTextColor(baseColor) }, 600)
    }

    @SuppressLint("SetTextI18n")
    private fun updatePriceDisplay(price: Double) {
        currentPrice = price

        tvPrice.text = if (isBitcoinStandardMode) {
            // Bitcoin Standard Mode: Show sats per dollar
            BtcPrice.formatSatsPerDollar(price)
        } else {
            // Fiat Mode: Show USD price
            BtcPrice.formatUsd(price)
        }
        tvPrice.contentDescription = getString(
            R.string.desc_price_content,
            if (isBitcoinStandardMode) {
                getString(R.string.desc_sats_per_dollar, String.format(Locale.US, "%,d", BtcPrice.satsPerDollar(price)))
            } else {
                tvPrice.text
            }
        )
    }

    override fun onStart() {
        super.onStart()
        BitcoinService.appOpen = true
        BitcoinService.resume(this)
    }

    override fun onStop() {
        super.onStop()
        if (isChangingConfigurations) return
        BitcoinService.appOpen = false
        BitcoinService.stopIfNotNeeded()
    }

    override fun onResume() {
        super.onResume()
        // Refresh once to catch any update that landed while paused, then listen for changes.
        loadPriceFromPrefs()
        getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
            .registerOnSharedPreferenceChangeListener(prefsListener)
    }

    override fun onPause() {
        super.onPause()
        getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
            .unregisterOnSharedPreferenceChangeListener(prefsListener)
    }

    @SuppressLint("SetTextI18n")
    private fun updateAlertStatusDisplays() {
        val sharedPrefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
        val lastPrice = sharedPrefs.getFloat(Prefs.LAST_PRICE, 0f)
        val isDarkMode = sharedPrefs.getBoolean(Prefs.DARK_MODE, false)

        val pumpTriggered = sharedPrefs.getBoolean(Prefs.PUMP_TRIGGERED, false)
        val dumpTriggered = sharedPrefs.getBoolean(Prefs.DUMP_TRIGGERED, false)

        renderAlertStatus(
            label = "Pump",
            target = sharedPrefs.getFloat(Prefs.PUMP_TARGET, 0f),
            triggered = pumpTriggered,
            wasSetInBitcoinMode = sharedPrefs.getBoolean(Prefs.PUMP_IS_BITCOIN_MODE, false),
            lastPrice = lastPrice,
            statusView = tvPumpAlertStatus
        )
        renderAlertStatus(
            label = "Dump",
            target = sharedPrefs.getFloat(Prefs.DUMP_TARGET, 0f),
            triggered = dumpTriggered,
            wasSetInBitcoinMode = sharedPrefs.getBoolean(Prefs.DUMP_IS_BITCOIN_MODE, false),
            lastPrice = lastPrice,
            statusView = tvDumpAlertStatus
        )

        // Rocket "blast off" for whichever alert JUST fired (false -> true), so a
        // dump hit shows the dump rocket even if a pump alert is still latched.
        val pumpJustFired = pumpTriggered && !prevPumpTriggered
        val dumpJustFired = dumpTriggered && !prevDumpTriggered
        prevPumpTriggered = pumpTriggered
        prevDumpTriggered = dumpTriggered

        when {
            dumpJustFired -> launchHitBurst(
                if (isDarkMode) R.drawable.ic_dump_hit_dark else R.drawable.ic_dump_hit_light,
                isPump = false
            )
            pumpJustFired -> launchHitBurst(
                if (isDarkMode) R.drawable.ic_pump_hit_dark else R.drawable.ic_pump_hit_light,
                isPump = true
            )
        }
        // Clear any lingering rockets once neither alert is hit.
        if (!pumpTriggered && !dumpTriggered) clearBurst()
    }

    /**
     * Launches a burst of 20–30 rockets across the full screen height — bottom→top
     * for pump (nose up), top→bottom for dump (nose down) — each at a random
     * horizontal position and a random start delay, with a subtle size pulse. The
     * two art assets aren't oriented the same, hence the different angles. Rockets
     * are added behind the content (index 0) and removed when they finish.
     */
    private fun launchHitBurst(drawableRes: Int, isPump: Boolean) {
        clearBurst()

        val dm = resources.displayMetrics
        val sizePx = (48 * dm.density).toInt()
        val edge = dm.heightPixels / 2f + 64f * dm.density
        val startY = if (isPump) edge else -edge
        val endY = if (isPump) -edge else edge
        val rot = if (isPump) -45f else 45f
        val usableWidth = dm.widthPixels * 0.84f

        val count = (20..30).random()
        repeat(count) {
            val iv = ImageView(this)
            iv.setImageResource(drawableRes)
            iv.rotation = rot
            iv.scaleX = 0.9f
            iv.scaleY = 0.9f
            iv.translationX = (Math.random().toFloat() - 0.5f) * usableWidth
            iv.translationY = startY
            iv.layoutParams = android.widget.FrameLayout.LayoutParams(sizePx, sizePx, android.view.Gravity.CENTER)
            rootFrame.addView(iv, 0) // index 0 => behind the content
            burstViews.add(iv)

            val travel = android.animation.ObjectAnimator.ofFloat(iv, View.TRANSLATION_Y, startY, endY).apply {
                duration = 1400
                interpolator = android.view.animation.LinearInterpolator()
            }
            val scaleX = android.animation.ObjectAnimator.ofFloat(iv, View.SCALE_X, 0.9f, 1.12f).apply {
                duration = 350; repeatCount = 3; repeatMode = android.animation.ValueAnimator.REVERSE
            }
            val scaleY = android.animation.ObjectAnimator.ofFloat(iv, View.SCALE_Y, 0.9f, 1.12f).apply {
                duration = 350; repeatCount = 3; repeatMode = android.animation.ValueAnimator.REVERSE
            }
            val set = android.animation.AnimatorSet()
            set.playTogether(travel, scaleX, scaleY)
            set.startDelay = (Math.random() * 2000).toLong()
            set.addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    rootFrame.removeView(iv)
                    burstViews.remove(iv)
                    burstSets.remove(set)
                }
            })
            burstSets.add(set)
            set.start()
        }
    }

    private fun clearBurst() {
        burstSets.toList().forEach { it.cancel() }
        burstSets.clear()
        burstViews.toList().forEach { rootFrame.removeView(it) }
        burstViews.clear()
    }

    /**
     * Renders a single alert's status line and hit icon, handling the Fiat <-> Bitcoin-Standard
     * display conversion. Replaces the former duplicated pump/dump blocks and the separate
     * updateAlertStatusDisplay()/updateAlertStatusDisplays() pair, so the firing and display
     * logic can no longer drift apart.
     */
    @SuppressLint("SetTextI18n")
    private fun renderAlertStatus(
        label: String,
        target: Float,
        triggered: Boolean,
        wasSetInBitcoinMode: Boolean,
        lastPrice: Float,
        statusView: TextView
    ) {
        if (target <= 0f) {
            statusView.text = "No ${label.lowercase(Locale.US)} alert set"
            return
        }

        if (triggered) {
            statusView.text = "${label.uppercase(Locale.US)} HIT: ${formatPrice(lastPrice.toDouble())}"
        } else {
            statusView.text = "$label alert: ${formatInShownUnit(targetInShownUnit(target, wasSetInBitcoinMode))}"
        }
    }

    /** A saved target in the unit on screen, converted if it was typed in the other one. */
    private fun targetInShownUnit(target: Float, targetIsSats: Boolean): Long =
        if (targetIsSats == isBitcoinStandardMode) target.toLong()
        else (BtcPrice.SATS_PER_BTC / target).toLong()

    private fun formatPrice(price: Double): String =
        formatInShownUnit(if (isBitcoinStandardMode) BtcPrice.satsPerDollar(price) else price.toLong())

    // No line break inside "2,500 sats/$": a no-break space and a word joiner
    private fun formatInShownUnit(value: Long): String =
        String.format(Locale.US, if (isBitcoinStandardMode) "%,d\u00A0sats/\u2060$" else "$%,d", value)

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putString("SAVED_PRICE", tvPrice.text.toString())
        outState.putString("SAVED_LAST_UPDATED", tvLastUpdated.text.toString())
    }

    override fun onRestoreInstanceState(savedInstanceState: Bundle) {
        super.onRestoreInstanceState(savedInstanceState)
        savedInstanceState.getString("SAVED_PRICE")?.let { savedPrice ->
            if (savedPrice != getString(R.string.loading)) {
                tvPrice.text = savedPrice
            }
        }
        savedInstanceState.getString("SAVED_LAST_UPDATED")?.let { savedTime ->
            tvLastUpdated.text = savedTime
        }
    }
}