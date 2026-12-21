package com.riccardopinato.batteryguard

/**
 * Read the availability evidence, not the legacy zero/false display defaults.
 * Zero percent and a reported unplugged state are both valid observations.
 */
internal data class BatteryTelemetryObservation(
    val level: Int?,
    val plugged: Boolean?,
) {
    enum class SessionAction { HOLD, UPDATE, FINISH }

    val sessionAction: SessionAction
        get() = when {
            plugged == false -> SessionAction.FINISH
            plugged == true && level != null -> SessionAction.UPDATE
            else -> SessionAction.HOLD
        }

    val hasUsableSample: Boolean
        get() = level != null && plugged != null

    // Idle drain intentionally excludes zero from its rate estimation.
    val idleDrainLevel: Int?
        get() = level?.takeIf { plugged != null && it in 1..100 }

    fun isLowWhileUnplugged(threshold: Int): Boolean =
        plugged == false && level != null && level <= threshold

    companion object {
        fun from(snapshot: Map<String, Any>): BatteryTelemetryObservation {
            val signals = snapshot["signals"] as? Map<*, *>
            val plugSignal = signals?.get("plugType") as? Map<*, *>
            return BatteryTelemetryObservation(
                level = (snapshot["level"] as? Int)
                    ?.takeIf {
                        snapshot[ChargeProtectionVerificationPolicy.LEVEL_AVAILABLE] == true &&
                            it in 0..100
                    },
                plugged = (snapshot["isPlugged"] as? Boolean)
                    ?.takeIf { plugSignal?.get("available") == true },
            )
        }
    }
}

/** A confirmed unplug can be reported once its level is available. */
internal class UnplugAlertTracker {
    private var previousPlugged: Boolean? = null
    private var pending = false

    fun observe(observation: BatteryTelemetryObservation, enabled: Boolean): Int? {
        if (!enabled) pending = false
        when (observation.plugged) {
            true -> {
                previousPlugged = true
                pending = false
                return null
            }
            null -> return null
            false -> {
                if (previousPlugged == true) pending = enabled
                previousPlugged = false
                val level = observation.level
                if (!pending || level == null) return null
                pending = false
                return level
            }
        }
    }
}
