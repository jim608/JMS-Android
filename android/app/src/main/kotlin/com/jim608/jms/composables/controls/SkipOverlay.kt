package com.jim608.jms.composables.controls

import MediaSegment
import MediaSegmentType
import SegmentSkip
import SegmentType
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeContentPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import com.jim608.jms.R
import com.jim608.jms.objects.Localized
import com.jim608.jms.objects.PlayerSettingsObject
import com.jim608.jms.objects.Translate
import com.jim608.jms.objects.VideoPlayerObject
import com.jim608.jms.utility.SegmentSkipDecision
import com.jim608.jms.utility.SegmentSkipMode
import com.jim608.jms.utility.SegmentSkipRange
import com.jim608.jms.utility.SegmentSkipTimeline
import io.github.rabehx.iconsax.Iconsax
import io.github.rabehx.iconsax.filled.CloseCircle

@kotlin.OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun BoxScope.SegmentSkipOverlay(
    modifier: Modifier = Modifier,
    handheld: Boolean = false,
    inline: Boolean = false,
    onFocused: (Boolean) -> Unit = {},
) {
    val implementation = VideoPlayerObject.implementation
    val state by implementation.playbackData.collectAsState()
    // Snapshot the identity for callbacks. A delegated read inside onClick
    // would see the next occurrence even when the old card produced the click.
    val occurrence = implementation.playbackOccurrence.collectAsState().value
    val position by VideoPlayerObject.position.collectAsState(0L)
    val duration = VideoPlayerObject.duration.collectAsState(0L).value
    val playing by VideoPlayerObject.playing.collectAsState(false)
    val buffering by VideoPlayerObject.buffering.collectAsState(true)
    val skipMap = PlayerSettingsObject.skipMap.collectAsState(mapOf()).value
    val player = implementation.player
    val policy = implementation.segmentSkipPolicy
    val segments = state?.segments.orEmpty()
    val byRange = remember(segments) { segments.associateBy { it.skipRange } }
    val ranges = remember(byRange) { byRange.keys.toList() }
    val timeline = remember(ranges, duration) { SegmentSkipTimeline(ranges, duration) }
    val active by remember(timeline) { derivedStateOf { timeline.at(position) } }
    val currentRanges by rememberUpdatedState(ranges)
    var decision by remember(occurrence, timeline) { mutableStateOf<SegmentSkipDecision?>(null) }
    val clearDecision by rememberUpdatedState({ decision = null })
    var seekEpoch by remember(player) { mutableIntStateOf(0) }
    val itemId = state?.currentItem?.id

    // Reject a callback from the previous item, even if the next episode has
    // identical chapter times or the player instance was retained.
    fun isCurrent(): Boolean = player != null && player === implementation.player &&
        implementation.playbackOccurrence.value == occurrence &&
        itemId != null && player.currentMediaItem?.mediaId == itemId &&
        implementation.playbackData.value?.let { it.currentItem.id == itemId && it.segments == segments } == true &&
        player.duration == duration && PlayerSettingsObject.settings.value?.skipTypes.orEmpty() == skipMap

    // Explicit seek discontinuities include jumps normal position ticks miss.
    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onPositionDiscontinuity(
                oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int,
            ) {
                if (reason == Player.DISCONTINUITY_REASON_SEEK) {
                    policy.manualSeek(
                        implementation.playbackOccurrence.value, newPosition.positionMs, currentRanges, oldPosition.positionMs,
                    )
                    clearDecision()
                    seekEpoch++
                }
            }

            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_REPEAT) implementation.beginPlaybackOccurrence()
            }
        }
        player?.addListener(listener)
        onDispose { player?.removeListener(listener) }
    }

    LaunchedEffect(occurrence, itemId, timeline, active, playing, buffering, skipMap, player, seekEpoch) {
        if (player == null || !isCurrent()) {
            decision = null
            return@LaunchedEffect
        }
        val next = policy.evaluate(occurrence, timeline, player.currentPosition, playing && !buffering && player.isPlaying) { range ->
            val segment = byRange.getValue(range)
            when (skipMap[segment.type.toSegment] ?: SegmentSkip.ASK) {
                SegmentSkip.NONE -> SegmentSkipMode.OFF
                SegmentSkip.ASK -> SegmentSkipMode.PROMPT
                SegmentSkip.SKIP, SegmentSkip.SKIP_ONCE -> SegmentSkipMode.AUTO
            }
        }
        decision = next
        if (next?.automatic == true) player.seekTo(next.range.end)
    }

    val current = decision ?: return
    val segment = byRange[current.range] ?: return
    if (current.automatic || current.range != active) return
    DisposableEffect(current.range.key) {
        onDispose { onFocused(false) }
    }
    val dismissLabel = stringResource(R.string.jms_dismiss_skip)
    val fallbackLabel = when (segment.type) {
        MediaSegmentType.INTRO -> stringResource(R.string.jms_skip_opening)
        MediaSegmentType.OUTRO -> stringResource(R.string.jms_skip_ending)
        else -> "Skip ${segment.name}"
    }
    // Prompt lifetime is independent of the controls' touch/auto-hide timer.
    // Focus remains where the user left it; D-pad navigation can reach either action.
    // Leave room for pause and forward in the center of a portrait handset.
    val screen = LocalConfiguration.current
    val anchor = if (handheld && screen.screenHeightDp > screen.screenWidthDp) {
        BiasAlignment(1f, -0.30f)
    } else Alignment.CenterEnd
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = (if (inline) Modifier else Modifier.align(anchor).padding(16.dp).safeContentPadding())
            .onFocusChanged { onFocused(it.hasFocus) }.focusGroup(),
    ) {
        Translate({ callback -> Localized.skip(segment.name.lowercase(), callback) }, key = segment.type) { label ->
            val buttonLabel = label.ifBlank { fallbackLabel }
            CustomButton(
                modifier = modifier.then(if (inline) Modifier.widthIn(max = 176.dp).heightIn(min = 48.dp) else Modifier)
                    .semantics { contentDescription = buttonLabel },
                padding = if (inline) 8.dp else 12.dp,
                backgroundColor = Color.Black.copy(alpha = 0.65f),
                shape = RoundedCornerShape(8.dp),
                enableScaledFocus = true,
                onClick = {
                    if (player != null && decision == current && isCurrent() && skipMap[segment.type.toSegment] != SegmentSkip.NONE &&
                        current.range.contains(player.currentPosition)) {
                        policy.markSkipped(current.range)
                        decision = null
                        player.seekTo(current.range.end)
                    }
                },
            ) {
                Text(
                    buttonLabel,
                    style = if (inline) MaterialTheme.typography.labelLarge else MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold,
                    maxLines = if (inline) 1 else Int.MAX_VALUE,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        CustomButton(
            modifier = Modifier.semantics { contentDescription = dismissLabel },
            backgroundColor = Color.Black.copy(alpha = 0.65f),
            enableScaledFocus = true,
            onClick = {
                if (decision == current && isCurrent()) {
                    policy.cancel(current.range)
                    decision = null
                }
            },
        ) {
            if (inline) Icon(Iconsax.Filled.CloseCircle, contentDescription = null, modifier = Modifier.size(24.dp))
            else Text("×", style = MaterialTheme.typography.titleLarge)
        }
    }
}

private val MediaSegment.skipRange: SegmentSkipRange
    get() = SegmentSkipRange("$type-$start-$end", start, end,
        intro = type == MediaSegmentType.INTRO, chapterPrompt = chapterPrompt == true)

private val MediaSegmentType.toSegment: SegmentType
    get() = when (this) {
        MediaSegmentType.COMMERCIAL -> SegmentType.COMMERCIAL
        MediaSegmentType.PREVIEW -> SegmentType.PREVIEW
        MediaSegmentType.RECAP -> SegmentType.RECAP
        MediaSegmentType.INTRO -> SegmentType.INTRO
        MediaSegmentType.OUTRO -> SegmentType.OUTRO
    }
