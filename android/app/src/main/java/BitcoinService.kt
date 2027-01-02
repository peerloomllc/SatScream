package com.peerloomllc.satscream

import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume

class BitcoinService : Service() {

    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private val client = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(10, TimeUnit.SECONDS)
        .build()

    private val json = Json { ignoreUnknownKeys = true }

    // The one running price loop
    private var priceJob: Job? = null

    @Volatile
    private var lastStartId = 0

    private var notificationText = "Starting Bitcoin price updates..."

    // Store last successful price to retain on failure
    private var lastSuccessfulPrice: Double? = null

    @SuppressLint("UnsafeOptInUsageError")
    @Serializable
    data class BitcoinPrice(
        val bitcoin: BitcoinData
    )

    @SuppressLint("UnsafeOptInUsageError")
    @Serializable
    data class BitcoinData(
        val usd: Double
    )

    // Coinbase API response structure
    @SuppressLint("UnsafeOptInUsageError")
    @Serializable
    data class CoinbaseResponse(
        val data: CoinbaseData
    )

    @SuppressLint("UnsafeOptInUsageError")
    @Serializable
    data class CoinbaseData(
        val amount: String
    )

    companion object {
        private const val CHANNEL_ID = "BitcoinPriceChannel"
        private const val ALERT_CHANNEL_ID = "BitcoinAlertChannel_Silent"
        private const val NOTIFICATION_ID = 1
        private const val ALERT_NOTIFICATION_ID = 2
        private const val STOPPED_NOTIFICATION_ID = 3
        private const val SOUND_NOTICE_NOTIFICATION_ID = 4
        private const val ACTION_STOP = "com.peerloomllc.satscream.STOP"
        private const val ACTION_CHECK = "com.peerloomllc.satscream.CHECK_PRICE"
        private const val CHECK_MS = 60_000L
        private const val SLEEP_CHECK_MS = 5 * 60_000L
        private const val WAKE_LOCK_MS = 60_000L
        private const val API_URL_PRIMARY = "https://api.coingecko.com/api/v3/simple/price?ids=bitcoin&vs_currencies=usd"
        private const val API_URL_SECONDARY = "https://api.coinbase.com/v2/prices/BTC-USD/spot"

        /** Whether the main screen is showing. It needs the live price, also without a target. */
        @Volatile
        var appOpen = false

        // Makes the running loop look again now: is it still needed and is a check due?
        private val wakeLoop = Channel<Unit>(Channel.CONFLATED)

        private fun hasTarget(context: Context): Boolean {
            val prefs = context.getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
            return prefs.getFloat(Prefs.PUMP_TARGET, 0f) > 0f || prefs.getFloat(Prefs.DUMP_TARGET, 0f) > 0f
        }

        private fun isStopped(context: Context): Boolean =
            context.getSharedPreferences(Prefs.FILE, MODE_PRIVATE).getBoolean(Prefs.STOPPED, false)

        private fun isNeeded(context: Context): Boolean =
            !isStopped(context) && (appOpen || hasTarget(context) || BitcoinWidget.isPlaced(context))

        /** Starts the price checks when a target, a widget or the open app needs them. */
        fun startIfNeeded(context: Context) {
            if (!isNeeded(context)) return
            try {
                ContextCompat.startForegroundService(context, Intent(context, BitcoinService::class.java))
            } catch (e: IllegalStateException) {
                // Android does not allow a start from the background at every moment
                android.util.Log.w("BitcoinService", "Price service not started", e)
            }
        }

        /** Ends the price checks when nothing needs them any more. */
        fun stopIfNotNeeded() {
            wakeLoop.trySend(Unit)
        }

        /** Undoes an earlier "Stop" and starts the price checks. */
        fun resume(context: Context) {
            context.getSharedPreferences(Prefs.FILE, MODE_PRIVATE).edit().remove(Prefs.STOPPED).apply()
            val manager = context.getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            manager.cancel(STOPPED_NOTIFICATION_ID)
            startIfNeeded(context)
        }

        /** After "Stop", tells someone who has a target set that no alerts will come. */
        fun showStoppedNotice(context: Context) {
            if (!isStopped(context) || !hasTarget(context)) return
            showNotice(
                context, CHANNEL_ID, STOPPED_NOTIFICATION_ID,
                R.string.stopped_notice_title, R.string.stopped_notice_text
            )
        }

        /** After an update, for people with a target who may not open the app. */
        fun showSoundNotice(context: Context) {
            val prefs = context.getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
            if (prefs.getBoolean(Prefs.SOUND_NOTICE_SHOWN, false) || !hasTarget(context)) return
            showNotice(
                context, ALERT_CHANNEL_ID, SOUND_NOTICE_NOTIFICATION_ID,
                R.string.sound_notice_title, R.string.sound_notice_text
            )
        }

        fun cancelSoundNotice(context: Context) {
            val manager = context.getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            manager.cancel(SOUND_NOTICE_NOTIFICATION_ID)
        }

        private fun showNotice(context: Context, channel: String, id: Int, title: Int, text: Int) {
            createNotificationChannels(context)
            val openApp = PendingIntent.getActivity(
                context, 0, Intent(context, MainActivity::class.java),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val notification = NotificationCompat.Builder(context, channel)
                .setContentTitle(context.getString(title))
                .setContentText(context.getString(text))
                .setStyle(NotificationCompat.BigTextStyle().bigText(context.getString(text)))
                .setSmallIcon(R.drawable.ic_notification)
                .setContentIntent(openApp)
                .setAutoCancel(true)
                .build()
            val manager = context.getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            manager.notify(id, notification)
        }

        private fun createNotificationChannels(context: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val manager = context.getSystemService(NOTIFICATION_SERVICE) as NotificationManager

                // Silent channel for ongoing price updates
                val serviceChannel = NotificationChannel(
                    CHANNEL_ID,
                    "Bitcoin Price Updates",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Shows current Bitcoin price"
                    setShowBadge(false)
                }
                manager.createNotificationChannel(serviceChannel)

                // Alert channel - HIGH importance with vibration but NO SOUND
                val alertChannel = NotificationChannel(
                    ALERT_CHANNEL_ID,
                    "Price Alerts",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Alerts for Pumps and Dumps"

                    // Disable strict notification sound so we can play custom sound via MediaPlayer
                    setSound(null, null)

                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 500, 200, 500, 200, 500)
                    enableLights(true)
                }
                manager.createNotificationChannel(alertChannel)
            }
        }

        /** Returns the AudioAttributes usage to play with, or null when the alert should stay quiet. */
        internal fun alertAudioUsage(
            alwaysOn: Boolean,
            ringerMode: Int,
            interruptionFilter: Int,
            channelBypassesDnd: Boolean,
            notificationAudible: Boolean
        ): Int? {
            if (alwaysOn) return AudioAttributes.USAGE_ALARM
            return when (interruptionFilter) {
                NotificationManager.INTERRUPTION_FILTER_ALL,
                NotificationManager.INTERRUPTION_FILTER_UNKNOWN ->
                    if (ringerMode == AudioManager.RINGER_MODE_NORMAL) {
                        AudioAttributes.USAGE_NOTIFICATION
                    } else {
                        null
                    }
                // While Do Not Disturb is on, Android reports external ringerMode as SILENT even
                // when the phone's own ringer is normal, and AppOps mutes USAGE_NOTIFICATION for
                // app MediaPlayers even when the channel bypasses DND. Use USAGE_ALARM once the
                // channel override and unmuted notification stream are confirmed.
                NotificationManager.INTERRUPTION_FILTER_PRIORITY ->
                    if (channelBypassesDnd &&
                        ringerMode != AudioManager.RINGER_MODE_VIBRATE &&
                        notificationAudible
                    ) {
                        AudioAttributes.USAGE_ALARM
                    } else {
                        null
                    }
                else -> null
            }
        }
    }

    // Runs the next check right away instead of waiting for the minute to pass
    private val wakeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            // Keeps a sleeping phone awake until the loop has finished this check
            if (intent.action == ACTION_CHECK) wakeLock.acquire(WAKE_LOCK_MS)
            wakeLoop.trySend(Unit)
        }
    }

    private val wakeLock by lazy {
        (getSystemService(POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "SatScream:priceCheck")
            .apply { setReferenceCounted(false) }
    }

    private val sleepAlarm by lazy {
        PendingIntent.getBroadcast(
            this, 0, Intent(ACTION_CHECK).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    override fun onCreate() {
        super.onCreate()
        createNotificationChannels(this)
        val filter = IntentFilter(ACTION_CHECK).apply { addAction(Intent.ACTION_SCREEN_ON) }
        ContextCompat.registerReceiver(this, wakeReceiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            val prefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
            prefs.edit().putBoolean(Prefs.STOPPED, true).apply()
            BitcoinWidget.updateAllWidgets(this)
            showStoppedNotice(this)
            stopSelf(startId)
            return START_NOT_STICKY
        }

        startForeground(NOTIFICATION_ID, createNotification(notificationText))
        lastStartId = startId

        if (priceJob?.isActive == true) {
            wakeLoop.trySend(Unit)
        } else {
            priceJob = scope.launch { priceLoop() }
        }
        return START_STICKY
    }

    private suspend fun priceLoop() {
        var nextCheckAt = 0L
        var lastCheckFailed = false

        while (true) {
            // False when a newer start command is on its way: that one decides again
            if (!isNeeded(this) && stopSelfResult(lastStartId)) return

            scheduleSleepCheck()
            if (SystemClock.elapsedRealtime() >= nextCheckAt || lastCheckFailed) {
                lastCheckFailed = !checkPrice()
                nextCheckAt = SystemClock.elapsedRealtime() + CHECK_MS
            }
            wakeLock.release()

            withTimeoutOrNull(nextCheckAt - SystemClock.elapsedRealtime()) { wakeLoop.receive() }
        }
    }

    /**
     * The loop stands still while the phone sleeps. With a target set, this alarm wakes the phone
     * for a check. Every pass of the loop moves it, so it only goes off when the loop is asleep.
     */
    private fun scheduleSleepCheck() {
        val alarms = getSystemService(ALARM_SERVICE) as AlarmManager
        if (hasTarget(this)) {
            alarms.setAndAllowWhileIdle(
                AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + SLEEP_CHECK_MS,
                sleepAlarm
            )
        } else {
            alarms.cancel(sleepAlarm)
        }
    }

    /** Fetches the price once, saves and shows it and checks the alerts. False when it failed. */
    private suspend fun checkPrice(): Boolean {
        try {
            val price = fetchBitcoinPrice()

            if (price != null) {
                // Success - store and update
                lastSuccessfulPrice = price

                // Save price and time to SharedPreferences for MainActivity and the widget
                getSharedPreferences(Prefs.FILE, MODE_PRIVATE).edit()
                    .putFloat(Prefs.LAST_PRICE, price.toFloat())
                    .putLong(Prefs.LAST_UPDATE_AT, System.currentTimeMillis())
                    .apply()

                // Update the silent ongoing notification with current price
                updateNotification("BTC: ${BtcPrice.formatUsd(price)}")

                checkAlert(isPump = true, price = price)
                checkAlert(isPump = false, price = price)
            } else if (lastSuccessfulPrice != null) {
                // Price fetch failed - retain previous price in notification
                // Note: We don't update SharedPreferences on failure to retain last good data
                updateNotification("BTC: ${BtcPrice.formatUsd(lastSuccessfulPrice!!)} (cached)")
            }

            // Also after a failed fetch, so the widget can show that its price is old
            BitcoinWidget.updateAllWidgets(this)
            return price != null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            e.printStackTrace()
            return false
        }
    }

    private fun updateNotification(text: String) {
        notificationText = text
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, createNotification(text))
    }

    private fun checkAlert(isPump: Boolean, price: Double) {
        val prefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
        val triggeredKey = if (isPump) Prefs.PUMP_TRIGGERED else Prefs.DUMP_TRIGGERED

        val result = PriceAlert.check(
            isPump = isPump,
            target = prefs.getFloat(if (isPump) Prefs.PUMP_TARGET else Prefs.DUMP_TARGET, 0f),
            targetIsSats = prefs.getBoolean(
                if (isPump) Prefs.PUMP_IS_BITCOIN_MODE else Prefs.DUMP_IS_BITCOIN_MODE, false
            ),
            triggered = prefs.getBoolean(triggeredKey, false),
            price = price
        )

        when (result) {
            PriceAlert.Result.FIRE -> {
                prefs.edit().putBoolean(triggeredKey, true).apply()
                playAlertSound(isPump)

                // The text follows the unit on screen, the check above follows the target's unit
                val priceText = if (prefs.getBoolean(Prefs.BITCOIN_STANDARD_MODE, false)) {
                    "${String.format(Locale.US, "%,d", BtcPrice.satsPerDollar(price))} sats/$"
                } else {
                    "BTC: ${BtcPrice.formatUsd(price)}"
                }
                val label = if (isPump) "PUMPING ALERT!" else "DUMPING ALERT!"
                val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                manager.notify(ALERT_NOTIFICATION_ID, createAlertNotification("$label $priceText", isPump))
            }
            PriceAlert.Result.REARM -> prefs.edit().putBoolean(triggeredKey, false).apply()
            PriceAlert.Result.NONE -> {}
        }
    }

    suspend fun fetchBitcoinPrice(): Double? = suspendCancellableCoroutine { continuation ->
        // Try primary API first
        tryPrimaryApi(continuation)
    }

    private fun tryPrimaryApi(continuation: kotlinx.coroutines.CancellableContinuation<Double?>) {
        val request = Request.Builder().url(API_URL_PRIMARY).build()
        val call = client.newCall(request)

        continuation.invokeOnCancellation {
            call.cancel()
        }

        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (!continuation.isActive) return
                // Primary failed, try secondary
                trySecondaryApi(continuation)
            }

            override fun onResponse(call: Call, response: Response) {
                response.use {
                    if (!continuation.isActive) return@use

                    if (!it.isSuccessful) {
                        // Primary failed, try secondary
                        trySecondaryApi(continuation)
                        return@use
                    }

                    try {
                        val body = it.body?.string()
                        if (body == null) {
                            trySecondaryApi(continuation)
                            return@use
                        }

                        // Decode the JSON payload
                        val priceData: BitcoinPrice = json.decodeFromString(body)
                        continuation.resume(priceData.bitcoin.usd)
                    } catch (e: Exception) {
                        // Primary parsing failed, try secondary
                        trySecondaryApi(continuation)
                    }
                }
            }
        })
    }

    private fun trySecondaryApi(continuation: kotlinx.coroutines.CancellableContinuation<Double?>) {
        if (!continuation.isActive) return

        val request = Request.Builder().url(API_URL_SECONDARY).build()
        val call = client.newCall(request)

        // Don't register another cancellation handler - already registered in tryPrimaryApi

        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (continuation.isActive) continuation.resume(null)
            }

            override fun onResponse(call: Call, response: Response) {
                response.use {
                    if (!continuation.isActive) return@use

                    if (!it.isSuccessful) {
                        continuation.resume(null)
                        return@use
                    }

                    try {
                        val body = it.body?.string()
                        if (body == null) {
                            continuation.resume(null)
                            return@use
                        }

                        // Decode Coinbase JSON
                        val priceData: CoinbaseResponse = json.decodeFromString(body)
                        val price = priceData.data.amount.toDoubleOrNull()
                        continuation.resume(price)
                    } catch (e: Exception) {
                        continuation.resume(null)
                    }
                }
            }
        })
    }

    private fun createNotification(priceText: String): android.app.Notification {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK
        }
        val pendingIntent = PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = PendingIntent.getService(
            this, 0, Intent(this, BitcoinService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Bitcoin Price")
            .setContentText(priceText)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(0, getString(R.string.stop), stopIntent)
            .build()
    }

    private fun createAlertNotification(alertText: String, isPump: Boolean): android.app.Notification {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK
        }
        val pendingIntent = PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val title = if(isPump) "PUMP ALERT!" else "DUMP ALERT!"

        return NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(alertText)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentIntent(pendingIntent)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVibrate(longArrayOf(0, 500, 200, 500))
            .build()
    }

    private var mediaPlayer: MediaPlayer? = null

    // Creates a MediaPlayer that releases itself once playback finishes, so a short alert
    // sound doesn't leak a native player until the next alert or onDestroy().
    private fun newSelfReleasingPlayer(audioUsage: Int): MediaPlayer =
        MediaPlayer().apply {
            setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(audioUsage)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            // An alert can come while the phone sleeps
            setWakeMode(this@BitcoinService, PowerManager.PARTIAL_WAKE_LOCK)
            setOnCompletionListener { mp ->
                mp.release()
                if (mediaPlayer === mp) mediaPlayer = null
            }
        }

    /** Returns the audio usage to play an alert on now, or null if the phone should stay quiet. */
    private fun resolvedAlertAudioUsage(alwaysOn: Boolean): Int? {
        val audio = getSystemService(AUDIO_SERVICE) as AudioManager
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val channelBypassesDnd = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            manager.getNotificationChannel(ALERT_CHANNEL_ID)?.canBypassDnd() == true
        val notificationAudible = !audio.isStreamMute(AudioManager.STREAM_NOTIFICATION) &&
            audio.getStreamVolume(AudioManager.STREAM_NOTIFICATION) > 0

        return alertAudioUsage(
            alwaysOn = alwaysOn,
            ringerMode = audio.ringerMode,
            interruptionFilter = manager.currentInterruptionFilter,
            channelBypassesDnd = channelBypassesDnd,
            notificationAudible = notificationAudible
        )
    }

    private fun playAlertSound(isPump: Boolean) {
        val alwaysOn = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
            .getBoolean(Prefs.SOUND_ALWAYS_ON, false)
        val audioUsage = resolvedAlertAudioUsage(alwaysOn) ?: return

        try {
            // Release any existing MediaPlayer
            mediaPlayer?.release()
            mediaPlayer = null

            val sharedPrefs = getSharedPreferences(Prefs.FILE, MODE_PRIVATE)
            val customAudioKey = if (isPump) Prefs.CUSTOM_PUMP_AUDIO_PATH else Prefs.CUSTOM_DUMP_AUDIO_PATH
            val customAudioPath = sharedPrefs.getString(customAudioKey, null)

            var useCustomAudio = false

            // Check if custom audio exists and is valid
            if (customAudioPath != null && customAudioPath.isNotEmpty()) {
                val customFile = java.io.File(customAudioPath)
                if (customFile.exists() && customFile.canRead() && customFile.length() > 0) {
                    useCustomAudio = true
                } else {
                    // Custom file doesn't exist or can't be read - clean up the preference
                    android.util.Log.w("BitcoinService", "Custom audio file not found or unreadable, removing preference")
                    sharedPrefs.edit().remove(customAudioKey).apply()
                }
            }

            if (useCustomAudio && customAudioPath != null) {
                // Use custom audio file
                try {
                    mediaPlayer = newSelfReleasingPlayer(audioUsage)
                    mediaPlayer?.setDataSource(customAudioPath)
                    mediaPlayer?.prepare()
                    mediaPlayer?.start()

                    return
                } catch (e: Exception) {
                    android.util.Log.e("BitcoinService", "Error playing custom audio, falling back to default", e)
                    // Fall through to default audio
                    mediaPlayer?.release()
                    mediaPlayer = null
                }
            }

            // Use default audio from assets
            try {
                val assetFileName = if (isPump) "pump.wav" else "dump.wav"


                val afd = assets.openFd(assetFileName)

                mediaPlayer = newSelfReleasingPlayer(audioUsage)
                mediaPlayer?.setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                afd.close()

                mediaPlayer?.prepare()
                mediaPlayer?.start()

            } catch (e: Exception) {
                android.util.Log.e("BitcoinService", "Error playing default audio from assets", e)
                mediaPlayer?.release()
                mediaPlayer = null
                throw e
            }

        } catch (e: Exception) {
            android.util.Log.e("BitcoinService", "Error in playAlertSound", e)
            mediaPlayer?.release()
            mediaPlayer = null
        }
    }

    // Defense-in-depth for the Android 15+ foreground-service runtime cap.
    // The service is declared specialUse, which is NOT time-limited, so this
    // should never fire. But if a build/manifest regression ever reverted the
    // type to a time-limited one (e.g. dataSync), the system would call this at
    // the cap and expect us to stop within seconds -- failing to do so throws
    // ForegroundServiceDidNotStopInTimeException and crashes the app. Stopping
    // cleanly here trades a silent stop for a daily crash.
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onDestroy() {
        super.onDestroy()
        scope.cancel()
        unregisterReceiver(wakeReceiver)
        (getSystemService(ALARM_SERVICE) as AlarmManager).cancel(sleepAlarm)
        wakeLock.release()
        mediaPlayer?.release()
        mediaPlayer = null
        client.dispatcher.executorService.shutdown()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}