package com.riccardopinato.batteryguard

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ReportWriteTicketTest {
    @Test
    fun anActivityClosingWhileQueuedCancelsProviderAccess() {
        val ticket = ReportWriteTicket()
        assertTrue(ticket.cancelBeforeOpen())
        assertFalse(ticket.begin())
        assertFalse(ticket.cancelBeforeOpen())
    }

    @Test
    fun aStartedProviderWriteCannotBeReportedAsCancelled() {
        val ticket = ReportWriteTicket()
        assertTrue(ticket.begin())
        assertFalse(ticket.cancelBeforeOpen())
        assertFalse(ticket.begin())
    }
}
