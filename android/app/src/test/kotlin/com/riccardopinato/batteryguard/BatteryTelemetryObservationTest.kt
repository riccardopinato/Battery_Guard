package com.riccardopinato.batteryguard

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BatteryTelemetryObservationTest {
    private fun snapshot(
        level: Int = 0,
        levelAvailable: Boolean = false,
        plugged: Boolean = false,
        plugAvailable: Boolean = false,
    ): Map<String, Any> = mapOf(
        "level" to level,
        ChargeProtectionVerificationPolicy.LEVEL_AVAILABLE to levelAvailable,
        "isPlugged" to plugged,
        "signals" to mapOf("plugType" to mapOf("available" to plugAvailable)),
    )

    @Test
    fun legacyZeroWithoutAvailabilityNeitherClosesSessionNorAlerts() {
        val observation = BatteryTelemetryObservation.from(snapshot())
        assertNull(observation.level)
        assertNull(observation.plugged)
        assertFalse(observation.hasUsableSample)
        assertFalse(observation.isLowWhileUnplugged(20))
        assertEquals(BatteryTelemetryObservation.SessionAction.HOLD, observation.sessionAction)
    }

    @Test
    fun observedZeroAndUnpluggedRemainValid() {
        val observation = BatteryTelemetryObservation.from(
            snapshot(levelAvailable = true, plugAvailable = true),
        )
        assertEquals(0, observation.level)
        assertTrue(observation.hasUsableSample)
        assertTrue(observation.isLowWhileUnplugged(20))
        assertEquals(BatteryTelemetryObservation.SessionAction.FINISH, observation.sessionAction)
    }

    @Test
    fun observedUnplugWithoutLevelCanFinishButNotAppendFakeZeroOrAlert() {
        val observation = BatteryTelemetryObservation.from(snapshot(plugAvailable = true))
        assertNull(observation.level)
        assertEquals(false, observation.plugged)
        assertFalse(observation.isLowWhileUnplugged(20))
        assertEquals(BatteryTelemetryObservation.SessionAction.FINISH, observation.sessionAction)
    }

    @Test
    fun knownConnectedWithoutLevelWaitsAndValidReconnectUpdates() {
        val incomplete = BatteryTelemetryObservation.from(snapshot(plugged = true, plugAvailable = true))
        val recovered = BatteryTelemetryObservation.from(
            snapshot(level = 57, levelAvailable = true, plugged = true, plugAvailable = true),
        )
        assertEquals(BatteryTelemetryObservation.SessionAction.HOLD, incomplete.sessionAction)
        assertEquals(BatteryTelemetryObservation.SessionAction.UPDATE, recovered.sessionAction)
    }

    @Test
    fun confirmedUnplugWaitsForALevelAndEmitsOnlyOnce() {
        val tracker = UnplugAlertTracker()
        assertNull(tracker.observe(BatteryTelemetryObservation(70, true), enabled = true))
        assertNull(tracker.observe(BatteryTelemetryObservation(null, false), enabled = true))
        assertNull(tracker.observe(BatteryTelemetryObservation(67, null), enabled = true))
        assertEquals(67, tracker.observe(BatteryTelemetryObservation(67, false), enabled = true))
        assertNull(tracker.observe(BatteryTelemetryObservation(66, false), enabled = true))
    }

    @Test
    fun replugOrDisableCancelsPendingUnplugAndAnInitialUnplugIsNotATransition() {
        val tracker = UnplugAlertTracker()
        assertNull(tracker.observe(BatteryTelemetryObservation(70, false), enabled = true))
        tracker.observe(BatteryTelemetryObservation(70, true), enabled = true)
        tracker.observe(BatteryTelemetryObservation(null, false), enabled = true)
        assertNull(tracker.observe(BatteryTelemetryObservation(70, true), enabled = true))
        assertNull(tracker.observe(BatteryTelemetryObservation(null, false), enabled = false))
        assertNull(tracker.observe(BatteryTelemetryObservation(68, false), enabled = true))
    }

    @Test
    fun idleDrainCannotContinueThroughAnUnavailableObservation() {
        assertEquals(72, BatteryTelemetryObservation(72, false).idleDrainLevel)
        assertNull(BatteryTelemetryObservation(72, null).idleDrainLevel)
        assertNull(BatteryTelemetryObservation(null, false).idleDrainLevel)
        assertNull(BatteryTelemetryObservation(0, false).idleDrainLevel)
    }

    @Test
    fun invalidConnectionOrLevelNeverEnterAlertOrCurve() {
        val badLevel = BatteryTelemetryObservation.from(
            snapshot(level = 101, levelAvailable = true, plugged = true, plugAvailable = true),
        )
        val missingPlug = BatteryTelemetryObservation.from(
            snapshot(level = 8, levelAvailable = true, plugged = true),
        )
        assertNull(badLevel.level)
        assertEquals(BatteryTelemetryObservation.SessionAction.HOLD, badLevel.sessionAction)
        assertFalse(missingPlug.isLowWhileUnplugged(20))
        assertEquals(BatteryTelemetryObservation.SessionAction.HOLD, missingPlug.sessionAction)
    }
}
