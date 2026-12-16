package com.jim608.jms.objects

import PlaybackState
import VideoPlayerListenerCallback
import io.flutter.plugin.common.BinaryMessenger
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Test

class NativeRemoteStateTest {
    @Test
    fun playerEventsKeepIntentSeparateFromPlaybackAndVisibilityOnTheWire() {
        val messenger = RecordingMessenger()
        val listener = VideoPlayerListenerCallback(messenger)
        val previous = VideoPlayerObject.videoPlayerListener
        val waiting = PlaybackState(1200L, 1300L, 9000L, false, true, false, false, true)
        val paused = waiting.copy(playWhenReady = false)
        val playing = waiting.copy(playing = true, buffering = false)
        try {
            VideoPlayerObject.videoPlayerListener = listener
            listener.onActivityForegroundChanged(true) {}
            for (state in listOf(waiting, paused, playing)) {
                VideoPlayerObject.setPlaybackState(state)
            }
            listener.onActivityForegroundChanged(false) {}
        } finally {
            VideoPlayerObject.videoPlayerListener = previous
        }

        assertEquals(
            listOf(
                "onActivityForegroundChanged" to true,
                "onPlaybackStateChanged" to waiting,
                "onPlaybackStateChanged" to paused,
                "onPlaybackStateChanged" to playing,
                "onActivityForegroundChanged" to false
            ),
            messenger.received
        )
    }

    private class RecordingMessenger : BinaryMessenger {
        val received = mutableListOf<Pair<String, Any?>>()

        override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)

        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
            val payload = requireNotNull(message).duplicate()
            payload.flip()
            val args = VideoPlayerListenerCallback.codec.decodeMessage(payload) as List<*>
            received.add(channel.substringAfterLast('.') to args.single())
        }

        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit
    }
}
