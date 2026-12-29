package com.peerloomllc.satscream

import com.peerloomllc.satscream.PriceAlert.Result.FIRE
import com.peerloomllc.satscream.PriceAlert.Result.NONE
import com.peerloomllc.satscream.PriceAlert.Result.REARM
import org.junit.Assert.assertEquals
import org.junit.Test

class PriceAlertTest {

    private fun pump(target: Float, sats: Boolean, price: Double, triggered: Boolean = false) =
        PriceAlert.check(true, target, sats, triggered, price)

    private fun dump(target: Float, sats: Boolean, price: Double, triggered: Boolean = false) =
        PriceAlert.check(false, target, sats, triggered, price)

    @Test
    fun dollarTargets() {
        assertEquals(NONE, pump(120_000f, false, 95_000.0))
        assertEquals(FIRE, pump(120_000f, false, 120_000.0))
        assertEquals(NONE, dump(80_000f, false, 95_000.0))
        assertEquals(FIRE, dump(80_000f, false, 60_000.0))
    }

    @Test
    fun satsTargets() {
        // 1,000 sats per dollar is $100,000, 1,250 is $80,000
        assertEquals(NONE, pump(1_000f, true, 95_000.0))
        assertEquals(FIRE, pump(1_000f, true, 101_000.0))
        assertEquals(NONE, dump(1_250f, true, 95_000.0))
        assertEquals(FIRE, dump(1_250f, true, 79_000.0))
    }

    @Test
    fun firesOnceAndRearmsOnePercentAway() {
        assertEquals(NONE, pump(100_000f, false, 101_000.0, triggered = true))
        assertEquals(NONE, pump(100_000f, false, 99_500.0, triggered = true))
        assertEquals(REARM, pump(100_000f, false, 98_900.0, triggered = true))
        assertEquals(REARM, dump(100_000f, false, 101_100.0, triggered = true))
        assertEquals(REARM, pump(1_000f, true, 98_900.0, triggered = true))
        assertEquals(REARM, dump(1_000f, true, 101_100.0, triggered = true))
    }

    @Test
    fun noTargetOrNoPrice() {
        assertEquals(NONE, pump(0f, false, 95_000.0))
        assertEquals(NONE, dump(80_000f, false, 0.0))
    }
}
