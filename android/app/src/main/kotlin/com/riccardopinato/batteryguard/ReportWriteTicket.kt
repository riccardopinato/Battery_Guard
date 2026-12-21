package com.riccardopinato.batteryguard

/** Authorize provider access only if a queued export still has its owner. */
internal class ReportWriteTicket {
    private enum class State { QUEUED, WRITING, CANCELLED }
    private var state = State.QUEUED

    @Synchronized
    fun begin(): Boolean {
        if (state != State.QUEUED) return false
        state = State.WRITING
        return true
    }

    @Synchronized
    fun cancelBeforeOpen(): Boolean {
        if (state != State.QUEUED) return false
        state = State.CANCELLED
        return true
    }
}
