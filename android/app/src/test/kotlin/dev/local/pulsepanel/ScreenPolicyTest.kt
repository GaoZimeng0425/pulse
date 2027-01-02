package dev.local.pulsepanel

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenPolicyTest {
    @Test
    fun keepsScreenOnWhileConnected() {
        assertTrue(ScreenPolicy().succeeded().keepOn(now = 999_999))
    }

    @Test
    fun releasesAfterOneMinuteOfFailuresAndRecovers() {
        val failing = ScreenPolicy().succeeded().failed(now = 1_000).failed(now = 30_000)

        assertTrue(failing.keepOn(now = 60_999))
        assertFalse(failing.keepOn(now = 61_000))
        assertTrue(failing.succeeded().keepOn(now = 61_000))
    }
}
