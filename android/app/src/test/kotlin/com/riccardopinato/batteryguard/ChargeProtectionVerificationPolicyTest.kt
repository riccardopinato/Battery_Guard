package com.riccardopinato.batteryguard

import com.riccardopinato.batteryguard.ChargeProtectionVerificationPolicy.Sample
import com.riccardopinato.batteryguard.ChargeProtectionVerificationPolicy.Status
import com.riccardopinato.batteryguard.ChargeProtectionVerificationPolicy.Tracker
import com.riccardopinato.batteryguard.ChargeProtectionVerificationPolicy.PauseTracker
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ChargeProtectionVerificationPolicyTest {
    private val t = 1_000_000L

    private fun sample(
        status: Status,
        at: Long = t,
        level: Int? = 80,
        plug: Int? = 1,
        wall: Long = at + 50_000_000L,
    ) = Sample(level, plug, status, at, wall)

    private fun Tracker.read(
        status: Status = Status.NOT_CHARGING,
        at: Long = t,
        level: Int? = 80,
        plug: Int? = 1,
        target: Int = 80,
        mode: String = "system_setting",
        adapter: String = "test_oem",
        live: Boolean = true,
        enabled: Boolean = true,
        wall: Long = at + 50_000_000L,
    ) = observe(enabled, target, mode, adapter, at, sample(status, at, level, plug, wall), live)

    @Test
    fun protectionSnapshotDoesNotInferPauseFromLegacyBooleans() {
        val legacy = mapOf("level" to 80, "isCharging" to false, "isPlugged" to true)
        val missing = ChargeProtectionVerificationPolicy.sampleFromSnapshot(legacy)
        assertNull(missing.level)
        assertNull(missing.plugCode)
        assertEquals(Status.UNKNOWN, missing.status)

        val known = legacy + mapOf(
            ChargeProtectionVerificationPolicy.LEVEL_AVAILABLE to true,
            ChargeProtectionVerificationPolicy.STATUS to Status.NOT_CHARGING.name,
            ChargeProtectionVerificationPolicy.PLUG_CODE to 1,
            ChargeProtectionVerificationPolicy.RECEIVED_ELAPSED_MS to t,
            "timestamp" to 120L,
        )
        assertEquals(sample(Status.NOT_CHARGING, wall = 120L),
            ChargeProtectionVerificationPolicy.sampleFromSnapshot(known))
    }

    @Test
    fun onlyARealKnownTransitionCreatesAProof() {
        val tracker = Tracker()
        assertEquals("pending", tracker.read().verification)
        assertEquals("below_target", tracker.read(Status.CHARGING, t + 1, 79).verification)
        val decision = tracker.read(at = t + 2, wall = 4L)
        assertEquals("verified_stopped", decision.verification)
        assertEquals(4L, decision.verifiedAtWallMs)
        val sticky = tracker.read(at = t + 3, live = false, wall = 900L)
        assertEquals(decision.verification, sticky.verification)
        assertEquals(decision.verifiedAtWallMs, sticky.verifiedAtWallMs)
        assertEquals(180_000L, decision.verificationValidForMs)
        assertEquals(179_999L, sticky.verificationValidForMs)
        val expired = tracker.read(at = t + 180_002, live = false, wall = 1L)
        assertEquals("pending", expired.verification)
        assertEquals(0L, expired.verificationValidForMs)
    }

    @Test
    fun staleOrScopeChangedProofNeverSurvivesARead() {
        for (parameters in listOf("clock", "gap", "target", "mode", "adapter", "level", "disabled")) {
            val tracker = Tracker()
            tracker.read(Status.CHARGING)
            assertEquals("verified_stopped", tracker.read(at = t + 1).verification)
            val actual = when (parameters) {
                "clock" -> tracker.read(at = t - 1, live = false)
                "gap" -> tracker.read(at = t + 180_002, live = false)
                "target" -> tracker.read(at = t + 2, target = 78, live = false)
                "mode" -> tracker.read(at = t + 2, mode = "alert_only", live = false)
                "adapter" -> tracker.read(at = t + 2, adapter = "other", live = false)
                "level" -> tracker.read(at = t + 2, level = 81, live = false)
                else -> tracker.read(at = t + 2, enabled = false, live = false)
            }
            assertEquals(0L, actual.verifiedAtWallMs)
            assertEquals(when (parameters) {
                "mode" -> "unsupported"
                "disabled" -> "disabled"
                else -> "pending"
            }, actual.verification)
        }
    }

    @Test
    fun repeatedSnapshotsCannotStartOrExtendVerification() {
        val tracker = Tracker()
        tracker.read(Status.CHARGING, live = false)
        assertEquals("pending", tracker.read(at = t + 1).verification)
        tracker.read(Status.CHARGING, t + 2)
        assertEquals("pending", tracker.read(at = t + 3, live = false).verification)
        assertEquals("verified_stopped", tracker.read(at = t + 4).verification)
        assertEquals("verified_stopped", tracker.read(at = t + 179_999).verification)
        assertEquals("pending", tracker.read(at = t + 180_005).verification)
    }

    @Test
    fun fullUnknownAndDischargingNeverBecomeStops() {
        for (status in listOf(Status.FULL, Status.UNKNOWN, Status.DISCHARGING)) {
            val tracker = Tracker()
            tracker.read(Status.CHARGING)
            assertEquals("pending", tracker.read(status, t + 1).verification)
            assertEquals("pending", tracker.read(at = t + 2).verification)
        }
    }

    @Test
    fun disconnectMissingSignalsOrLifecycleResetBreakContinuity() {
        for (kind in listOf("unplug", "different_plug", "missing_plug", "missing_level", "reset")) {
            val tracker = Tracker()
            tracker.read(Status.CHARGING)
            when (kind) {
                "unplug" -> tracker.read(at = t + 1, plug = 0)
                "different_plug" -> tracker.read(at = t + 1, plug = 2)
                "missing_plug" -> tracker.read(at = t + 1, plug = null)
                "missing_level" -> tracker.read(at = t + 1, level = null)
                else -> tracker.reset()
            }
            assertEquals("pending", tracker.read(at = t + 2).verification)
        }
    }

    @Test
    fun staleOrSameTimestampTransitionCannotVerify() {
        val stale = Tracker()
        stale.read(Status.CHARGING)
        assertEquals("pending", stale.read(at = t + 180_001).verification)
        val same = Tracker()
        same.read(Status.CHARGING)
        assertEquals("pending", same.read().verification)
    }

    @Test
    fun directControlNeedsAFreshMatchingCommandWithoutEnablingHardware() {
        for (commandAge in listOf(null, 2_000L, 15_001L)) {
            val tracker = Tracker()
            tracker.read(Status.CHARGING, mode = "direct_control")
            if (commandAge != null) {
                tracker.recordCommand(80, "test_oem", t + 20_000 - commandAge)
            }
            val decision = tracker.read(at = t + 20_000, mode = "direct_control")
            assertEquals(
                if (commandAge == 2_000L) "verified_stopped" else "pending",
                decision.verification,
            )
        }
    }

    @Test
    fun pauseHeuristicRejectsUnknownGapStickyAndSessionChange() {
        val pause = PauseTracker()
        assertNull(pause.observe("one", sample(Status.NOT_CHARGING), true))
        assertNull(pause.observe("one", sample(Status.NOT_CHARGING, t + 120_000L), true))
        assertNull(pause.observe("one", sample(Status.UNKNOWN, t + 121_000L), false))
        for (minutes in 0..3) {
            assertNull(pause.observe("one", sample(Status.NOT_CHARGING, t + 180_000L + minutes * 120_000L), true))
        }
        assertNull(pause.observe("one", sample(Status.NOT_CHARGING, t + 660_000L), false))
        assertNull(pause.observe("two", sample(Status.NOT_CHARGING, t + 660_000L), true))
        assertNull(pause.observe("two", sample(Status.NOT_CHARGING, t + 900_000L), true))
        pause.reset()
        for (i in 0..3) {
            assertNull(pause.observe("one", sample(Status.NOT_CHARGING, t + i * 120_000L), true))
        }
        assertEquals(80, pause.observe("one", sample(Status.NOT_CHARGING, t + 480_000L), true))
    }
}
