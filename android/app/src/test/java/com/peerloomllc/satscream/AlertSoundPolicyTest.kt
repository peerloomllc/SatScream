package com.peerloomllc.satscream

import android.app.NotificationManager.INTERRUPTION_FILTER_ALARMS
import android.app.NotificationManager.INTERRUPTION_FILTER_ALL
import android.app.NotificationManager.INTERRUPTION_FILTER_NONE
import android.app.NotificationManager.INTERRUPTION_FILTER_PRIORITY
import android.app.NotificationManager.INTERRUPTION_FILTER_UNKNOWN
import android.media.AudioAttributes.USAGE_ALARM
import android.media.AudioAttributes.USAGE_NOTIFICATION
import android.media.AudioManager.RINGER_MODE_NORMAL
import android.media.AudioManager.RINGER_MODE_SILENT
import android.media.AudioManager.RINGER_MODE_VIBRATE
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AlertSoundPolicyTest {

    @Test
    fun alwaysOnUsesAlarmUsageRegardlessOfPhoneMode() {
        assertEquals(USAGE_ALARM, BitcoinService.alertAudioUsage(true, RINGER_MODE_SILENT, INTERRUPTION_FILTER_NONE, false, false))
        assertEquals(USAGE_ALARM, BitcoinService.alertAudioUsage(true, RINGER_MODE_VIBRATE, INTERRUPTION_FILTER_PRIORITY, false, false))
    }

    @Test
    fun normalModeWithoutDndFollowsRingerMode() {
        assertEquals(USAGE_NOTIFICATION, BitcoinService.alertAudioUsage(false, RINGER_MODE_NORMAL, INTERRUPTION_FILTER_ALL, false, true))
        assertEquals(USAGE_NOTIFICATION, BitcoinService.alertAudioUsage(false, RINGER_MODE_NORMAL, INTERRUPTION_FILTER_UNKNOWN, false, true))
        assertNull(BitcoinService.alertAudioUsage(false, RINGER_MODE_VIBRATE, INTERRUPTION_FILTER_ALL, false, false))
        assertNull(BitcoinService.alertAudioUsage(false, RINGER_MODE_SILENT, INTERRUPTION_FILTER_ALL, false, false))
    }

    @Test
    fun priorityDndWithBypassUsesAlarmUsageSoAppOpsDoesNotMuteIt() {
        assertEquals(USAGE_ALARM, BitcoinService.alertAudioUsage(false, RINGER_MODE_SILENT, INTERRUPTION_FILTER_PRIORITY, true, true))
        assertEquals(USAGE_ALARM, BitcoinService.alertAudioUsage(false, RINGER_MODE_NORMAL, INTERRUPTION_FILTER_PRIORITY, true, true))
    }

    @Test
    fun priorityDndRespectsMissingBypassOrMutedPhone() {
        assertNull(BitcoinService.alertAudioUsage(false, RINGER_MODE_SILENT, INTERRUPTION_FILTER_PRIORITY, false, true))
        assertNull(BitcoinService.alertAudioUsage(false, RINGER_MODE_NORMAL, INTERRUPTION_FILTER_PRIORITY, false, true))
        assertNull(BitcoinService.alertAudioUsage(false, RINGER_MODE_VIBRATE, INTERRUPTION_FILTER_PRIORITY, true, true))
        assertNull(BitcoinService.alertAudioUsage(false, RINGER_MODE_SILENT, INTERRUPTION_FILTER_PRIORITY, true, false))
    }

    @Test
    fun alarmsOnlyAndTotalSilenceStayQuiet() {
        assertNull(BitcoinService.alertAudioUsage(false, RINGER_MODE_NORMAL, INTERRUPTION_FILTER_ALARMS, true, true))
        assertNull(BitcoinService.alertAudioUsage(false, RINGER_MODE_SILENT, INTERRUPTION_FILTER_NONE, true, true))
    }
}
