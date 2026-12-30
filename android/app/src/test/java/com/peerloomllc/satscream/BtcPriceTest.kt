package com.peerloomllc.satscream

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BtcPriceTest {

    @Test
    fun priceIsOldAfterFifteenMinutes() {
        val now = 1_800_000_000_000L
        assertFalse(BtcPrice.isOld(now - 60_000, now))
        assertFalse(BtcPrice.isOld(now - 15 * 60_000, now))
        assertTrue(BtcPrice.isOld(now - 15 * 60_000 - 1, now))
        assertTrue(BtcPrice.isOld(now - 2 * 24 * 3_600_000L, now))
    }
}
