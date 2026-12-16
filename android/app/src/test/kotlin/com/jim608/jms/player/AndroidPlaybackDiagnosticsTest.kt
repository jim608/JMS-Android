package com.jim608.jms.player

import io.flutter.plugin.common.EventChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidPlaybackDiagnosticsTest {
    @Test
    fun offByDefaultAndOldPlayerNeverUsesNewConsent() {
        val delivered = mutableListOf<Any?>()
        val sink = object : EventChannel.EventSink {
            override fun success(event: Any?) { delivered += event }
            override fun error(code: String, message: String?, details: Any?) = Unit
            override fun endOfStream() = Unit
        }
        val stream = AndroidDiagnosticsChannel
        try {
            assertNull(stream.active)
            stream.onListen("not a generation", sink)
            assertNull(stream.active)
            stream.onListen(4, sink)
            val first = requireNotNull(stream.active)
            stream.emit(first, emptyMap())
            stream.onCancel(null)
            assertNull(stream.active)
            stream.emit(first, emptyMap())
            stream.onListen(7L, sink)
            stream.emit(first, emptyMap())
            stream.emit(requireNotNull(stream.active), emptyMap())
            assertEquals(listOf(mapOf("generation" to 4L), mapOf("generation" to 7L)), delivered)
        } finally {
            stream.onCancel(null)
        }
    }

    @Test
    fun filtersShortStartupWaitsAndReportsOnlyOncePerContinuousStall() {
        val probe = AndroidPlaybackDiagnostics()
        assertFalse(probe.stall(0, false, true))
        assertFalse(probe.stall(4_999, false, true))
        assertTrue(probe.stall(5_000, false, true))
        assertFalse(probe.stall(7_000, false, true))
        assertFalse(probe.stall(8_000, true, false))
        assertFalse(probe.stall(9_000, false, true))
        assertTrue(probe.stall(11_000, false, true))
        assertFalse(probe.stall(12_000, false, false))
        assertFalse(probe.stall(13_000, false, true))
        assertFalse(probe.stall(14_000, false, false))
        assertFalse(probe.stall(19_000, false, true))
    }

    @Test
    fun cumulativeCountersReportOnlyDeltasAndSkipPlaybackAndDecoderGaps() {
        val probe = AndroidPlaybackDiagnostics()
        assertEquals(0, probe.sampleDrops(0, true) { 100 })
        assertEquals(0, probe.sampleDrops(9_999, true) { error("early read") })
        assertEquals(3, probe.sampleDrops(10_000, true) { 103 })
        assertEquals(0, probe.sampleDrops(20_000, true) { 1 })
        assertEquals(0, probe.sampleDrops(30_000, false) { error("paused read") })
        assertEquals(0, probe.sampleDrops(40_000, true) { 50 })
        probe.resetDecoder()
        assertEquals(0, probe.sampleDrops(40_100, true) { 100 })
        probe.action(AndroidDiagnosticAction.seek, 41_000)
        assertEquals(0, probe.sampleDrops(50_100, true) { 130 })
        assertEquals(0, probe.sampleDrops(60_100, true) { null })
        assertEquals(0, probe.sampleDrops(70_100, true) { 148 })
        assertEquals(2, probe.sampleDrops(80_100, true) { 150 })
    }

    @Test
    fun trackReloadKeepsTheTrackActionUntilItExpires() {
        val probe = AndroidPlaybackDiagnostics()
        probe.action(AndroidDiagnosticAction.subtitle, 10)
        probe.action(AndroidDiagnosticAction.seek, 20)
        assertEquals(AndroidDiagnosticAction.subtitle, probe.currentAction(21))
        assertEquals(AndroidDiagnosticAction.play, probe.currentAction(10_010))
        probe.action(AndroidDiagnosticAction.audio, 10_010)
        probe.reset()
        assertEquals(AndroidDiagnosticAction.play, probe.currentAction(10_011))
    }

    @Test
    fun codecNamesAreMappedToFixedCategories() {
        assertEquals("off", AndroidPlaybackDiagnostics.subtitle(-1, "ASS"))
        assertEquals("ass", AndroidPlaybackDiagnostics.subtitle(0, "sSa"))
        assertEquals("srt", AndroidPlaybackDiagnostics.subtitle(1, "SubRip"))
        assertEquals("other", AndroidPlaybackDiagnostics.subtitle(2, "private file name"))
        assertEquals("unknown", AndroidPlaybackDiagnostics.subtitle(3, null))
    }
}
