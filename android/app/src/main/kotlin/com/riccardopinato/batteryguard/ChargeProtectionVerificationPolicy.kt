package com.riccardopinato.batteryguard

object ChargeProtectionVerificationPolicy {
    private const val OBSERVATION_WINDOW_MS = 3 * 60 * 1000L
    private const val DIRECT_COMMAND_WINDOW_MS = 15 * 1000L

    const val LEVEL_AVAILABLE = "protectionLevelAvailable"
    const val STATUS = "protectionStatus"
    const val PLUG_CODE = "protectionPlugCode"
    const val RECEIVED_ELAPSED_MS = "protectionReceivedElapsedMs"

    enum class Status { UNKNOWN, CHARGING, FULL, NOT_CHARGING, DISCHARGING }

    fun sampleFromSnapshot(snapshot: Map<String, Any>): Sample =
        Sample(
            level = (snapshot["level"] as? Number)?.toInt()
                ?.takeIf { snapshot[LEVEL_AVAILABLE] == true },
            plugCode = (snapshot[PLUG_CODE] as? Number)?.toInt()?.takeIf { it >= 0 },
            status = Status.entries.firstOrNull { it.name == snapshot[STATUS] }
                ?: Status.UNKNOWN,
            receivedElapsedMs = (snapshot[RECEIVED_ELAPSED_MS] as? Number)?.toLong() ?: -1L,
            receivedWallMs = (snapshot["timestamp"] as? Number)?.toLong() ?: 0L,
        )

    data class Sample(
        val level: Int?,
        val plugCode: Int?,
        val status: Status,
        // Time our receiver saw the broadcast, NOT a battery hardware sample timestamp.
        val receivedElapsedMs: Long,
        val receivedWallMs: Long,
    )

    data class Decision(
        val verification: String,
        val verifiedAtWallMs: Long = 0L,
        val verificationValidForMs: Long = 0L,
    )

    /**
     * Conservative heuristic, not proof of OEM settings: a series of known stopped
     * live events on one observed session. Sticky reads cannot advance its clock.
     */
    class PauseTracker {
        private data class Window(
            val sessionId: String,
            val plugCode: Int,
            val level: Int,
            val firstElapsedMs: Long,
            val lastElapsedMs: Long,
        )

        private var window: Window? = null

        fun reset() { window = null }

        fun observe(
            sessionId: String,
            sample: Sample,
            liveEvent: Boolean,
        ): Int? {
            val level = sample.level
            val plug = sample.plugCode
            if (level == null || level !in 60..99 || plug == null || plug <= 0 ||
                sample.status != Status.NOT_CHARGING || sample.receivedElapsedMs < 0L
            ) {
                reset()
                return null
            }
            val old = window
            val now = sample.receivedElapsedMs
            val continuous = old != null && old.sessionId == sessionId &&
                old.plugCode == plug && kotlin.math.abs(level - old.level) <= 1 &&
                now >= old.lastElapsedMs && now - old.lastElapsedMs <= OBSERVATION_WINDOW_MS
            if (!liveEvent) {
                if (!continuous) reset()
                return null
            }
            if (!continuous) {
                window = Window(sessionId, plug, level, now, now)
                return null
            }
            window = old.copy(lastElapsedMs = now)
            return level.takeIf { now - old.firstElapsedMs >= 8 * 60 * 1000L }
        }
    }

    /** Process-local only: no persisted proof or inferred continuity after a receiver gap. */
    class Tracker {
        private data class Scope(val target: Int, val mode: String, val adapterId: String)
        private var scope: Scope? = null
        private var lastLive: Sample? = null
        private var verified: Sample? = null
        private var commandElapsedMs: Long? = null
        private var lastElapsedMs: Long? = null

        fun reset() {
            scope = null
            clearEvidence()
            lastElapsedMs = null
        }

        private fun clearEvidence() {
            lastLive = null
            verified = null
            commandElapsedMs = null
        }

        fun recordCommand(target: Int, adapterId: String, elapsedMs: Long) {
            if (scope == Scope(target, "direct_control", adapterId) &&
                lastLive?.status == Status.CHARGING &&
                fresh(lastLive!!.receivedElapsedMs, elapsedMs, OBSERVATION_WINDOW_MS)
            ) commandElapsedMs = elapsedMs
        }

        fun observe(
            enabled: Boolean,
            targetLevel: Int,
            mode: String,
            adapterId: String,
            nowElapsedMs: Long,
            sample: Sample,
            liveEvent: Boolean,
        ): Decision {
            fun unverified(code: String): Decision {
                clearEvidence()
                return Decision(code)
            }

            val target = targetLevel.coerceIn(70, 100)
            val key = Scope(target, mode, adapterId)
            if (scope != key || lastElapsedMs?.let { nowElapsedMs < it } == true) {
                reset()
                scope = key
            }
            lastElapsedMs = nowElapsedMs

            if (!enabled) return unverified("disabled")
            if (target >= 100) return unverified("not_applicable")
            val plug = sample.plugCode ?: return unverified("pending")
            if (plug == 0) return unverified("unplugged")
            val level = sample.level?.takeIf { it in 0..100 }
                ?: return unverified("pending")
            if (sample.status != Status.CHARGING && sample.status != Status.NOT_CHARGING) {
                return unverified("pending")
            }
            if (mode != "direct_control" && mode != "system_setting") {
                return unverified(when {
                    level < target -> "below_target"
                    sample.status == Status.CHARGING -> "still_charging"
                    else -> "unsupported"
                })
            }
            if (lastLive?.plugCode?.let { it != plug } == true) clearEvidence()

            val admitLive = liveEvent &&
                fresh(sample.receivedElapsedMs, nowElapsedMs, OBSERVATION_WINDOW_MS)
            if (sample.status == Status.CHARGING) {
                verified = null
                if (admitLive) lastLive = sample
                return Decision(if (level < target) "below_target" else "still_charging")
            }
            if (level < target) return unverified("below_target")

            val existing = verified
            if (existing != null && existing.plugCode == plug && existing.level == level &&
                fresh(existing.receivedElapsedMs, nowElapsedMs, OBSERVATION_WINDOW_MS - 1L)
            ) {
                // Receipt of a sticky read or another stopped callback cannot renew the proof.
                return verifiedDecision(existing, nowElapsedMs)
            }
            verified = null
            if (!admitLive) {
                // A sticky read provides no evidence of when the platform changed status. It
                // cannot create a pass, but can invalidate a previously contradictory pass.
                if (existing != null) clearEvidence()
                return Decision("pending")
            }

            val previous = lastLive
            val transition = previous != null && previous.status == Status.CHARGING &&
                previous.plugCode == plug &&
                sample.receivedElapsedMs > previous.receivedElapsedMs &&
                fresh(previous.receivedElapsedMs, sample.receivedElapsedMs, OBSERVATION_WINDOW_MS)
            val commandFresh = commandElapsedMs?.let { sent ->
                fresh(sent, sample.receivedElapsedMs, DIRECT_COMMAND_WINDOW_MS)
            } == true
            lastLive = sample
            commandElapsedMs = null
            if (!transition || (mode == "direct_control" && !commandFresh)) return Decision("pending")

            val result = verifiedDecision(sample, nowElapsedMs)
            if (result.verificationValidForMs <= 0L) return Decision("pending")
            verified = sample
            return result
        }

        private fun verifiedDecision(sample: Sample, nowElapsedMs: Long): Decision =
            Decision(
                "verified_stopped",
                sample.receivedWallMs,
                OBSERVATION_WINDOW_MS - (nowElapsedMs - sample.receivedElapsedMs),
            )

        private fun fresh(at: Long, now: Long, limit: Long): Boolean =
            at >= 0L && now >= at && now - at <= limit
    }
}
