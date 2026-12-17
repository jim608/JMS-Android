package com.jim608.jms.updates

import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AutoDownloadPolicyTest {
    @Test fun automaticWorkCannotOutliveItsForegroundOwner() {
        val session = AutoDownloadLease()
        val first = requireNotNull(session.acquire())
        assertNull(session.acquire())
        assertTrue(session.owns(first))
        val persisted = setOf("jms-auto-download", first)
        assertTrue(session.ownsAny(persisted))
        assertFalse(AutoDownloadLease().ownsAny(persisted))
        session.revoke(String(first.toCharArray()))
        val next = requireNotNull(session.acquire())
        assertFalse(session.owns(first))
        assertFalse(session.ownsAny(persisted))
        session.revoke(first)
        assertTrue(session.owns(next))
        session.revoke(next)
        assertFalse(session.owns(next))
    }

    @Test fun requireValidatedUnmeteredLocalTransport() {
        val session = AutoDownloadLease()
        fun allowed(unmetered: Boolean = true, validated: Boolean = true, wifi: Boolean = true,
                    ethernet: Boolean = false, cellular: Boolean = false, vpn: Boolean = false) =
            session.networkAllowed(unmetered, validated, wifi, ethernet, cellular, vpn)
        assertTrue(allowed())
        assertTrue(allowed(wifi = false, ethernet = true))
        assertFalse(allowed(wifi = false))
        assertFalse(allowed(unmetered = false))
        assertFalse(allowed(unmetered = false, wifi = false, ethernet = true))
        assertFalse(allowed(validated = false))
        assertFalse(allowed(cellular = true))
        assertFalse(allowed(vpn = true))
    }
}
