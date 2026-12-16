package com.jim608.jms.player

import PlaybackType
import android.media.MediaCodecList
import android.os.Build
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DecoderCounters
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import com.jim608.jms.objects.VideoPlayerObject
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * One-way, opt-in connection to the existing Flutter reporter. The player never
 * receives an endpoint, account or token. All channel callbacks run on main.
 */
internal object AndroidDiagnosticsChannel : EventChannel.StreamHandler, FlutterEngine.EngineLifecycleListener {
    private var owner: FlutterEngine? = null
    private var channel: EventChannel? = null
    private var sink: EventChannel.EventSink? = null
    private var generation = 0L
    var active: AndroidPlaybackDiagnostics? = null
        private set

    fun attach(engine: FlutterEngine) {
        if (owner === engine) return
        owner?.removeEngineLifecycleListener(this)
        onEngineWillDestroy()
        owner = engine
        engine.addEngineLifecycleListener(this)
        channel = EventChannel(engine.dartExecutor.binaryMessenger, "com.jim608.jms/android_playback_diagnostics").also {
            it.setStreamHandler(this)
        }
    }

    override fun onPreEngineRestart() = onCancel(null)

    override fun onEngineWillDestroy() {
        channel?.setStreamHandler(null)
        channel = null
        owner = null
        onCancel(null)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        generation = when (arguments) {
            is Int -> arguments.toLong()
            is Long -> arguments
            else -> return
        }
        if (generation <= 0) return
        sink = events
        active = AndroidPlaybackDiagnostics()
    }

    override fun onCancel(arguments: Any?) {
        active = null
        sink = null
        generation = 0L
    }

    // A player created in an earlier consent scope can never use a new sink.
    fun emit(probe: AndroidPlaybackDiagnostics, signal: Map<String, Any>) {
        if (active !== probe) return
        runCatching { sink?.success(signal + ("generation" to generation)) }
    }
}

/**
 * Bind only players opened during the current opt-in. Revoking or replacing
 * consent invalidates all outstanding callbacks until the next player opens.
 */
@OptIn(UnstableApi::class)
@Composable
internal fun rememberPlaybackDiagnostics(player: ExoPlayer): AndroidPlaybackDiagnostics? {
    val probe = remember(player) { AndroidDiagnosticsChannel.active?.also { it.reset() } } ?: return null
    val scope = rememberCoroutineScope()
    DisposableEffect(player, probe) {
        var decoderJob: Job? = null
        val listener = object : AnalyticsListener {
            override fun onVideoDecoderInitialized(
                eventTime: AnalyticsListener.EventTime,
                decoderName: String,
                initializedTimestampMs: Long,
                initializationDurationMs: Long,
            ) {
                decoderJob?.cancel()
                decoderJob = scope.launch { probe.decoderChanged(decoderName) }
            }

            override fun onVideoDisabled(
                eventTime: AnalyticsListener.EventTime,
                decoderCounters: DecoderCounters,
            ) {
                decoderJob?.cancel()
                probe.resetDecoder()
            }

            override fun onPlayerError(eventTime: AnalyticsListener.EventTime, error: PlaybackException) {
                probe.error(player)
            }

            override fun onPositionDiscontinuity(
                eventTime: AnalyticsListener.EventTime,
                oldPosition: Player.PositionInfo,
                newPosition: Player.PositionInfo,
                reason: Int,
            ) {
                if (reason == Player.DISCONTINUITY_REASON_SEEK) probe.action(AndroidDiagnosticAction.seek)
            }
        }
        player.addAnalyticsListener(listener)
        onDispose {
            decoderJob?.cancel()
            player.removeAnalyticsListener(listener)
        }
    }
    return probe
}

internal enum class AndroidDiagnosticAction { play, subtitle, audio, seek }

/** Use the existing player update tick. No separate timer or log collection. */
internal class AndroidPlaybackDiagnostics {
    private var action = AndroidDiagnosticAction.play
    private var actionUntil = 0L
    private var bufferingSince: Long? = null
    private var stallReported = false
    private var lastSample: Long? = null
    private var previousDrops: Int? = null
    private var started = false
    private var decoder = "unknown"

    fun action(value: AndroidDiagnosticAction, now: Long = SystemClock.elapsedRealtime()) {
        previousDrops = null
        // The automatic resume seek during a track reload is secondary to the track change.
        if (value == AndroidDiagnosticAction.seek && currentAction(now) in trackChanges) return
        action = value
        actionUntil = now + 10_000
    }

    internal fun currentAction(now: Long) = if (now < actionUntil) action else AndroidDiagnosticAction.play

    fun reset() {
        started = false
        bufferingSince = null
        stallReported = false
        resetDecoder()
        action = AndroidDiagnosticAction.play
    }

    fun resetDecoder() {
        lastSample = null
        previousDrops = null
        decoder = "unknown"
    }

    suspend fun decoderChanged(name: String) {
        resetDecoder()
        if (AndroidDiagnosticsChannel.active !== this) return
        decoder = withContext(Dispatchers.Default) {
            // Resolve once per decoder, off the player thread. Never forward its name.
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return@withContext "unknown"
            runCatching {
                val codec = MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.firstOrNull {
                    !it.isEncoder && (it.name == name || it.canonicalName == name)
                }
                when {
                    codec?.isSoftwareOnly == true -> "software"
                    codec?.isHardwareAccelerated == true -> "hardware"
                    else -> "unknown"
                }
            }.getOrDefault("unknown")
        }
    }

    internal fun stall(now: Long, playing: Boolean, waiting: Boolean): Boolean {
        if (playing) started = true
        if (!waiting) {
            bufferingSince = null
            stallReported = false
            return false
        }
        val since = bufferingSince ?: now.also { bufferingSince = it }
        val limit = if (started) 2_000L else 5_000L
        if (stallReported || now - since < limit) return false
        stallReported = true
        return true
    }

    // Media3 may defer its drop notification until many frames are lost.
    // Compare cumulative counters in the same decoder session, never across
    // a seek, pause or decoder replacement. Read at most once per 10 seconds.
    internal fun sampleDrops(now: Long, playing: Boolean, read: () -> Int?): Int {
        if (!playing) {
            previousDrops = null
            return 0
        }
        if (lastSample?.let { now - it < 10_000 } == true) return 0
        lastSample = now
        val count = read()?.takeIf { it >= 0 }
        val previous = previousDrops
        previousDrops = count
        return if (previous != null && count != null && count > previous) count - previous else 0
    }

    @OptIn(UnstableApi::class)
    fun tick(player: ExoPlayer) {
        if (AndroidDiagnosticsChannel.active !== this) return
        val now = SystemClock.elapsedRealtime()
        val waiting = player.playWhenReady && player.playbackState == Player.STATE_BUFFERING
        if (stall(now, player.isPlaying, waiting)) send(player, "buffering")
        val dropped = sampleDrops(now, player.isPlaying) {
            runCatching {
                player.videoDecoderCounters?.let {
                    it.ensureUpdated()
                    it.droppedBufferCount
                }
            }.getOrNull()
        }
        if (dropped > 0) send(player, "droppedFrames", dropped)
    }

    fun error(player: Player) {
        if (AndroidDiagnosticsChannel.active === this) send(player, "playbackError")
    }

    private fun send(player: Player, issue: String, dropped: Int? = null) {
        val data = VideoPlayerObject.implementation.playbackData.value ?: return
        val index = VideoPlayerObject.currentSubtitleTrackIndex.value.toLong()
        val codec = data.subtitleTracks.firstOrNull { it.index == index }?.codec
        val method = when (data.mediaInfo.playbackType) {
            PlaybackType.DIRECT -> "direct"
            PlaybackType.TRANSCODED -> "transcode"
            else -> "unknown"
        }
        val signal = buildMap<String, Any> {
            put("issue", issue)
            put("action", currentAction(SystemClock.elapsedRealtime()).name)
            put("decoder", decoder)
            put("method", method)
            put("subtitle", subtitle(index, codec))
            put("bufferMs", player.totalBufferedDuration.coerceIn(0L, 600_000L))
            if (dropped != null) put("droppedFrames", dropped.coerceAtMost(100_000))
        }
        AndroidDiagnosticsChannel.emit(this, signal)
    }

    companion object {
        private val trackChanges = setOf(AndroidDiagnosticAction.audio, AndroidDiagnosticAction.subtitle)

        internal fun subtitle(index: Long, codec: String?): String = when {
            index < 0L -> "off"
            codec.isNullOrBlank() -> "unknown"
            else -> when (codec.lowercase()) {
                "ssa", "ass", "text/x-ssa", "text/x-ass" -> "ass"
                "srt", "subrip", "application/x-subrip" -> "srt"
                else -> "other"
            }
        }
    }
}
