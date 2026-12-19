package com.jim608.jms

import org.junit.Assert.assertEquals
import org.junit.Test

class EditionSwitcherTest {
    private val standard = "com.jim608.jms"
    private val early = "com.jim608.jms.early"
    private val signers = mutableMapOf(standard to setOf("a", "b"), early to setOf("b", "a"))
    private val lookups = mutableListOf<String>()
    private val opened = mutableListOf<String>()
    private val switcher = EditionSwitcher(
        signingCertificates = { id -> lookups.add(id); signers[id] },
        launch = { opened.add(it) },
    )

    @Test
    fun opensOnlyTheOppositeInstalledEditionAndChecksSignersEveryTime() {
        assertEquals("opened", switcher.openOtherEdition(standard, null))
        assertEquals("opened", switcher.openOtherEdition(early, null))
        signers[early] = setOf("c")
        assertEquals("untrusted", switcher.openOtherEdition(standard, null))
        assertEquals(listOf(early, standard), opened)
    }

    @Test
    fun developmentUnknownAndPayloadRequestsNeverQueryOrLaunch() {
        for (caller in listOf("com.jim608.jms.dev", "", "com.jim608.jms.early.extra")) {
            assertEquals("unavailable", switcher.openOtherEdition(caller, null))
        }
        for (args in listOf(early, emptyMap<String, String>(), mapOf("url" to "jms://details"))) {
            assertEquals("unavailable", switcher.openOtherEdition(standard, args))
        }
        assertEquals(emptyList<String>(), lookups)
        assertEquals(emptyList<String>(), opened)
    }

    @Test
    fun distinguishesMissingAppFromMissingOrPartialSignerEvidence() {
        signers.remove(early)
        assertEquals("missing", switcher.openOtherEdition(standard, null))
        assertEquals("unavailable", switcher.openOtherEdition(early, null))
        for (replacement in listOf(setOf("a"), setOf("a", "b", "c"), emptySet())) {
            signers[early] = replacement
            assertEquals("untrusted", switcher.openOtherEdition(standard, null))
        }
        signers[standard] = emptySet()
        assertEquals("untrusted", switcher.openOtherEdition(early, null))
        assertEquals(emptyList<String>(), opened)
    }

    @Test
    fun failedLauncherAndSystemRestrictionsStayUnavailable() {
        val noLauncher = EditionSwitcher(signers::get) { false }
        val blocked = EditionSwitcher(signers::get) { throw SecurityException() }
        val hidden = EditionSwitcher({ throw SecurityException() }) { error("Must not launch") }
        for (candidate in listOf(noLauncher, blocked, hidden)) {
            assertEquals("unavailable", candidate.openOtherEdition(early, null))
        }
    }
}
