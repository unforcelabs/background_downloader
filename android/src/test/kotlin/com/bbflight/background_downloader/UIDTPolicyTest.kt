package com.bbflight.background_downloader

import org.junit.Test

class UIDTPolicyTest {
    @Test
    fun requiresRunningNotificationAndImmediateStart() {
        check(useUIDT(34, 0, 0, true))
        check(!useUIDT(33, 0, 0, true))
        check(!useUIDT(34, 1, 0, true))
        check(!useUIDT(34, 0, 0, false))
        check(!useUIDT(34, 0, 10, true))
    }

    @Test
    fun resolvesCollisionsAndRetainsExistingMapping() {
        check("Aa".hashCode() == "BB".hashCode())
        val first = uidtJobId("Aa", emptyMap())
        val second = uidtJobId("BB", mapOf(first to "Aa"))
        check(second != first)
        check(uidtJobId("BB", mapOf(second to "BB")) == second)
        check(uidtJobId("Aa", mapOf(first to null)) != first)
        check(uidtJobId("", emptyMap()) != 0)
    }
}
