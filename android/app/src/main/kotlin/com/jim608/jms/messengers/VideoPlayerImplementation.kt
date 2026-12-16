package com.jim608.jms.messengers

import PlayableData
import SubtitleSettings
import TVGuideModel
import VideoPlayerApi
import android.os.Handler
import android.os.Looper
import androidx.core.net.toUri
import androidx.core.os.postDelayed
import androidx.lifecycle.lifecycleScope
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import com.jim608.jms.objects.PlayerSettingsObject
import com.jim608.jms.objects.VideoPlayerObject
import com.jim608.jms.utility.clearAudioTrack
import com.jim608.jms.utility.clearSubtitleTrack
import com.jim608.jms.utility.enableSubtitles
import com.jim608.jms.utility.getAudioTracks
import com.jim608.jms.utility.getSubtitleTracks
import com.jim608.jms.utility.setInternalAudioTrack
import com.jim608.jms.utility.setInternalSubtitleTrack
import com.jim608.jms.utility.SegmentSkipPolicy
import kotlin.time.Duration.Companion.seconds

class VideoPlayerImplementation(
) : VideoPlayerApi {
    var player: ExoPlayer? = null
    val playbackData: MutableStateFlow<PlayableData?> = MutableStateFlow(null)
    val playbackOccurrence = MutableStateFlow(0L)
    internal val segmentSkipPolicy = SegmentSkipPolicy()
    private var occurrenceItemId: String? = null
    private var occurrencePlayer: ExoPlayer? = null
    private var stoppedByUser = true
    private var openRequestId = 0L

    internal fun beginPlaybackOccurrence() {
        playbackOccurrence.value += 1
        segmentSkipPolicy.beginPlayback(playbackOccurrence.value)
    }

    var subsInitialized = false

    val isTVMode: Flow<Boolean> = playbackData.asStateFlow().map {
        it?.mediaInfo?.playbackType == PlaybackType.TV
    }

    override fun sendPlayableModel(
        playableData: PlayableData,
        callback: (Result<Boolean>) -> Unit
    ) {
        try {
            println("Send playable data")
            playbackData.value = playableData
            callback(Result.success(true))
            return
        } catch (e: Exception) {
            println("Error loading data $e")
            callback(Result.success(false))
            return
        }
    }

    override fun sendTVGuideModel(guide: TVGuideModel, callback: (Result<Boolean>) -> Unit) {
        try {
            VideoPlayerObject.tvGuide.value = guide
            callback(Result.success(true))
        } catch (e: Exception) {
            println("Error sending TV guide model: $e")
            callback(Result.success(false))
        }
    }

    override fun setSubtitleSettings(settings: SubtitleSettings) {
        try {
            PlayerSettingsObject.subtitleSettings.value = settings
        } catch (e: Exception) {
            println("Error setting subtitle settings: $e")
        }
    }

    override fun open(url: String, play: Boolean, callback: (Result<Boolean>) -> Unit) {
        val requestId = ++openRequestId
        Handler(Looper.getMainLooper()).postDelayed(delayInMillis = 1.seconds.inWholeMilliseconds) {
            // A stopped or replaced open must never install its old URL using a
            // newer title's metadata after the native activity startup delay.
            if (requestId != openRequestId) {
                callback(Result.success(false))
                return@postDelayed
            }
            try {
                playbackData.value?.let {
                    VideoPlayerObject.setAudioTrackIndex(it.defaultAudioTrack.toInt(), true)
                    VideoPlayerObject.setSubtitleTrackIndex(it.defaultSubtrack.toInt(), true)
                }

                val isHls = url.contains("streamMode=hls", ignoreCase = true) || url.endsWith(
                    ".m3u8",
                    ignoreCase = true
                )
                val offline = playbackData.value?.mediaInfo?.playbackType == PlaybackType.OFFLINE
                val subTitles = playbackData.value?.subtitleTracks ?: listOf()
                val mediaItemBuilder = MediaItem.Builder()
                    .setUri(nativePlaybackUri(url, offline))
                    .setTag(playbackData.value?.currentItem?.title)
                    .setMediaId(playbackData.value?.currentItem?.id ?: "")
                    .setSubtitleConfigurations(
                        subTitles.filter { it.external && !it.url.isNullOrEmpty() }.map { sub ->
                            val subtitleUri = nativePlaybackUri(sub.url!!, offline)
                            MediaItem.SubtitleConfiguration.Builder(subtitleUri.toUri())
                                .setMimeType(guessSubtitleMimeType(subtitleUri, sub.codec))
                                .setLanguage(sub.languageCode)
                                .setLabel(sub.name)
                                .build()
                        }
                    )

                if (isHls) {
                    mediaItemBuilder.setMimeType(MimeTypes.APPLICATION_M3U8)
                }

                val mediaItem = mediaItemBuilder.build()

                val itemId = playbackData.value?.currentItem?.id
                // Quality/track reloads resume the same item in the same player;
                // retain consumed segments instead of immediately skipping replay.
                val newOccurrence = player !== occurrencePlayer || itemId != occurrenceItemId ||
                    player?.playbackState == Player.STATE_ENDED ||
                    (stoppedByUser && (playbackData.value?.startPosition ?: 0L) == 0L)
                player?.playWhenReady = false
                player?.stop()
                player?.clearMediaItems()
                player?.setMediaItem(mediaItem)
                player?.prepare()
                if (player != null && newOccurrence) beginPlaybackOccurrence()
                occurrenceItemId = itemId
                occurrencePlayer = player
                stoppedByUser = false

                val startPosition = playbackData.value?.startPosition ?: 0L
                if (startPosition > 0L) {
                    player?.seekTo(startPosition)
                }
                callback(Result.success(true))
                subsInitialized = false

                // Apply refresh rate before starting playback so the mode switch doesn't interrupt video
                val activity = VideoPlayerObject.currentActivity
                if (PlayerSettingsObject.settings.value?.refreshRateSwitching == true && activity != null) {
                    val data = playbackData.value
                    val w = data?.videoWidth?.toInt()
                    val h = data?.videoHeight?.toInt()
                    val fps = data?.videoFrameRate?.toFloat()
                    if (w != null && w > 0 && h != null && h > 0 && fps != null && fps > 0f) {
                        val openingPlayer = player
                        activity.lifecycleScope.launch {
                            activity.applyVideoRefreshRate(w, h, fps)
                            if (requestId == openRequestId && player === openingPlayer && !stoppedByUser) {
                                openingPlayer?.playWhenReady = play
                            }
                        }
                        return@postDelayed
                    }
                }
                player?.playWhenReady = play
                return@postDelayed
            } catch (e: Exception) {
                println("Error playing video $e")
                callback(Result.success(false))
                return@postDelayed
            }
        }
    }


    override fun setLooping(looping: Boolean) {
        player?.repeatMode = if (looping) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
    }

    override fun setVolume(volume: Double) {
        player?.volume = volume.toFloat()
    }

    override fun setPlaybackSpeed(speed: Double) {
        player?.setPlaybackSpeed(speed.toFloat())
    }

    override fun play() {
        player?.play()
    }

    override fun pause() {
        player?.pause()
    }

    override fun seekTo(position: Long) {
        player?.seekTo(position)
    }

    override fun stop() {
        openRequestId++
        stoppedByUser = true
        player?.stop()
    }

    fun init(exoPlayer: ExoPlayer?) {
        player = exoPlayer
        subsInitialized = false
        //exoPlayer initializes after the playbackData is set for the first load
        playbackData.value?.let { playData ->
            VideoPlayerObject.setAudioTrackIndex(playData.defaultAudioTrack.toInt(), true)
            VideoPlayerObject.setSubtitleTrackIndex(playData.defaultSubtrack.toInt(), true)
            open(playData.url, true, callback = {})
        }
    }
}

fun guessSubtitleMimeType(fileName: String, codec: String? = null): String {
    val extension = fileName.toUri().path?.substringAfterLast('.', "")?.lowercase()
    return when (extension) {
        "ass", "ssa" -> MimeTypes.TEXT_SSA
        "vtt" -> MimeTypes.TEXT_VTT
        "srt" -> MimeTypes.APPLICATION_SUBRIP
        else -> when (codec?.lowercase()) {
            "ass", "ssa" -> MimeTypes.TEXT_SSA
            "vtt", "webvtt" -> MimeTypes.TEXT_VTT
            else -> MimeTypes.APPLICATION_SUBRIP
        }
    }
}

fun ExoPlayer.properlySetSubAndAudioTracks(playableData: PlayableData) {
    if (playableData.mediaInfo.playbackType == PlaybackType.TV) {
        // In TV mode, do not set tracks here as they are handled differently
        return
    }
    try {
        val currentSubIndex = playableData.defaultSubtrack
        val indexOfSubtitleTrack =
            playableData.subtitleTracks.indexOfFirst { it.index == currentSubIndex }
        val internalSubTracks = this.getSubtitleTracks()

        val wantedSubIndex = indexOfSubtitleTrack - 1
        if (wantedSubIndex < 0) {
            clearSubtitleTrack()
        } else {
            enableSubtitles()
            setInternalSubtitleTrack(internalSubTracks[wantedSubIndex])
        }

        val currentAudioIndex = playableData.defaultAudioTrack
        val indexOfAudioTrack =
            playableData.audioTracks.indexOfFirst { it.index == currentAudioIndex }
        val internalAudioTracks = this.getAudioTracks()

        val wantedAudioIndex = indexOfAudioTrack - 1
        if (wantedAudioIndex < 0) {
            clearAudioTrack()
        } else {
            clearAudioTrack(false)
            setInternalAudioTrack(internalAudioTracks[wantedAudioIndex])
        }
    } catch (e: Exception) {
        e.printStackTrace()
    }
}
