package com.peerloomllc.satscream

/** Decides whether a pump or dump alert fires, in the unit its target was typed in. */
object PriceAlert {

    enum class Result { NONE, FIRE, REARM }

    /**
     * [target] is USD per BTC, or sats per dollar when [targetIsSats]. Sats per dollar falls
     * when BTC rises, so a pump target in sats is hit from above. A fired alert re-arms once
     * the price is 1% back on the other side of the target.
     */
    fun check(
        isPump: Boolean,
        target: Float,
        targetIsSats: Boolean,
        triggered: Boolean,
        price: Double
    ): Result {
        if (target <= 0f || price <= 0.0) return Result.NONE

        val value = if (targetIsSats) BtcPrice.SATS_PER_BTC / price else price
        val hitWhenAbove = isPump != targetIsSats
        val hit = if (hitWhenAbove) value >= target else value <= target
        val movedAway = if (hitWhenAbove) value < target * 0.99 else value > target * 1.01

        return when {
            hit && !triggered -> Result.FIRE
            movedAway && triggered -> Result.REARM
            else -> Result.NONE
        }
    }
}
