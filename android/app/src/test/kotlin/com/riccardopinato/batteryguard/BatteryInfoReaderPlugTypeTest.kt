package com.riccardopinato.batteryguard

import android.os.BatteryManager
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BatteryInfoReaderPlugTypeTest {
    @Test
    fun missingMalformedAndUnknownInputAreNotConnectionEvidence() {
        for (code in listOf(
            null,
            Int.MIN_VALUE,
            -1,
            BatteryManager.BATTERY_PLUGGED_AC or BatteryManager.BATTERY_PLUGGED_USB,
            Int.MAX_VALUE,
        )) {
            assertFalse(BatteryInfoReader.isObservedPlugType(code))
            assertNull(BatteryInfoReader.knownPlugTypeLabel(code))
        }
    }

    @Test
    fun explicitUnplugAndKnownSingleSourcesAreObservations() {
        assertTrue(BatteryInfoReader.isObservedPlugType(0))
        assertNull(BatteryInfoReader.knownPlugTypeLabel(0))
        for (code in listOf(
            BatteryManager.BATTERY_PLUGGED_AC,
            BatteryManager.BATTERY_PLUGGED_USB,
            BatteryManager.BATTERY_PLUGGED_WIRELESS,
            BatteryManager.BATTERY_PLUGGED_DOCK,
        )) {
            assertTrue(BatteryInfoReader.isObservedPlugType(code))
            assertTrue(BatteryInfoReader.knownPlugTypeLabel(code)!!.isNotBlank())
        }
    }
}
