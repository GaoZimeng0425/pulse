package dev.local.pulsepanel

import dev.local.remotelink.core.Endpoint
import dev.local.remotelink.core.Pairing
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PairingsTest {
    private fun pairing(token: String, host: String = "192.168.1.5") =
        Pairing.of(token, listOf(Endpoint.of(host, 57292)!!), "Mac-$token")!!

    @Test
    fun addingSecondMacKeepsBothAndSelectsNew() {
        val result = Pairings().add(pairing("a")).add(pairing("b"))

        assertEquals(listOf("a", "b"), result.items.map { it.pairing.token })
        assertEquals("b", result.current?.pairing?.token)
    }

    @Test
    fun rescanningSameTokenReplacesInsteadOfAdding() {
        val result = Pairings().add(pairing("a")).add(pairing("a", "10.0.0.2"))

        assertEquals(1, result.items.size)
        assertEquals("10.0.0.2", result.current?.pairing?.endpoints?.first()?.host)
    }

    @Test
    fun sameMacWithNewTokenDropsTheStaleRecord() {
        val result = Pairings()
            .add(pairing("old")).identified("old", "mac-1")
            .add(pairing("other")).identified("other", "mac-2")
            .add(pairing("new")).identified("new", "mac-1")

        assertEquals(listOf("other", "new"), result.items.map { it.pairing.token })
        assertEquals("new", result.current?.pairing?.token)
    }

    @Test
    fun removingCurrentSelectsAnotherAndLastRemovalLeavesNone() {
        val two = Pairings().add(pairing("a")).add(pairing("b"))

        val one = two.removeCurrent()

        assertEquals("a", one.current?.pairing?.token)
        assertNull(one.removeCurrent().current)
    }

    @Test
    fun survivesSaveAndLoad() {
        val saved = Pairings().add(pairing("a")).identified("a", "mac-1").add(pairing("b")).select(0)

        assertEquals(saved, Pairings.load(saved.save()))
        assertEquals(Pairings(), Pairings.load("garbage"))
        assertEquals(Pairings(), Pairings.load(null))
    }
}
