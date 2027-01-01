package com.jim608.jms.composables.controls

import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeContentPadding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.movableContentOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.key
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.R as MediaStrings
import io.github.rabehx.iconsax.Iconsax
import io.github.rabehx.iconsax.filled.AudioSquare
import io.github.rabehx.iconsax.filled.Backward
import io.github.rabehx.iconsax.filled.Check
import io.github.rabehx.iconsax.filled.Flash
import io.github.rabehx.iconsax.filled.Forward
import io.github.rabehx.iconsax.filled.Pause
import io.github.rabehx.iconsax.filled.Play
import io.github.rabehx.iconsax.filled.SliderVertical
import io.github.rabehx.iconsax.filled.Subtitle
import io.github.rabehx.iconsax.outline.CloseSquare
import io.github.rabehx.iconsax.outline.Refresh
import kotlinx.coroutines.delay
import com.jim608.jms.R
import com.jim608.jms.composables.dialogs.AudioPicker
import com.jim608.jms.composables.dialogs.ChapterSelectionSheet
import com.jim608.jms.composables.dialogs.PlaybackSpeedPicker
import com.jim608.jms.composables.dialogs.SubtitlePicker
import com.jim608.jms.composables.shared.CurrentTime
import com.jim608.jms.objects.PlayerSettingsObject
import com.jim608.jms.objects.VideoPlayerObject
import com.jim608.jms.utility.ImmersiveSystemBars
import com.jim608.jms.utility.defaultSelected
import com.jim608.jms.utility.keyEvent
import com.jim608.jms.utility.leanBackEnabled
import com.jim608.jms.utility.visible
import com.jim608.jms.utility.chapterTarget
import kotlin.time.Duration.Companion.seconds


@OptIn(UnstableApi::class)
@Composable
fun CustomVideoControls(
    exoPlayer: ExoPlayer,
) {
    var showControls by remember { mutableStateOf(false) }
    var skipPromptFocused by remember { mutableStateOf(false) }
    val lastInteraction = remember { mutableLongStateOf(System.currentTimeMillis()) }

    val showAudioDialog = remember { mutableStateOf(false) }
    val showSubDialog = remember { mutableStateOf(false) }
    var showChapterDialog by remember { mutableStateOf(false) }
    var showSpeedDialog by remember { mutableStateOf(false) }

    val interactionSource = remember { MutableInteractionSource() }

    val isTVMode by VideoPlayerObject.implementation.isTVMode.collectAsState(false)

    val activity = LocalActivity.current

    val buffering by VideoPlayerObject.buffering.collectAsState(true)
    val playing by VideoPlayerObject.playing.collectAsState(false)
    val handheld = !isTVMode && !leanBackEnabled(LocalContext.current)
    val controlsPadding = if (handheld) 16.dp else 32.dp
    val configuration = LocalConfiguration.current
    val compact = handheld && configuration.screenHeightDp < 500 &&
        configuration.screenWidthDp >= 400 && configuration.screenWidthDp > configuration.screenHeightDp
    // Keep a single segment listener and decision as the transport controls fade.
    // On short screens the header can make room without covering seek or the timeline.
    val inlineSkip = compact && showControls
    val skipPrompt = remember {
        movableContentOf<Boolean, Boolean> { onHandset, inline ->
            Box(modifier = if (inline) Modifier else Modifier.fillMaxSize()) {
                SegmentSkipOverlay(handheld = onHandset, inline = inline, onFocused = { skipPromptFocused = it })
            }
        }
    }
    val headerInsets = if (compact) {
        Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
    } else {
        Modifier.safeContentPadding()
    }

    ImmersiveSystemBars(isImmersive = !showControls)

    val bottomControlFocusRequester = remember { FocusRequester() }

    fun hideControls() {
        showControls = false
        bottomControlFocusRequester.requestFocus()
    }

    BackHandler(
        enabled = true
    ) {
        if (showControls) {
            hideControls()
        } else {
            activity?.finish()
        }
    }

    // Restart the hide timer whenever `lastInteraction` changes.
    LaunchedEffect(lastInteraction.longValue, skipPromptFocused) {
        delay(5.seconds)
        if (!skipPromptFocused) hideControls()
    }

    fun updateLastInteraction() {
        showControls = true
        lastInteraction.longValue = System.currentTimeMillis()
    }

    val settings by PlayerSettingsObject.settings.collectAsState()
    val forwardSpeed by PlayerSettingsObject.forwardSpeed.collectAsState(30.seconds)
    val backwardSpeed by PlayerSettingsObject.backwardSpeed.collectAsState(15.seconds)

    val player = VideoPlayerObject.implementation.player
    val lastSeekInteraction = remember { mutableLongStateOf(System.currentTimeMillis()) }

    var currentSkipTime by remember { mutableLongStateOf(0L) }

    // Restart the multiplier
    LaunchedEffect(lastSeekInteraction.longValue) {
        delay(1.seconds)
        if (currentSkipTime == 0L) return@LaunchedEffect
        player?.let { it.seekTo(it.currentPosition + currentSkipTime) }
        currentSkipTime = 0L
    }

    fun updateSeekInteraction() {
        lastSeekInteraction.longValue = System.currentTimeMillis()
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .focusable(enabled = false)
            .onFocusChanged { focusState ->
                if (focusState.isFocused) {
                    bottomControlFocusRequester.requestFocus()
                }
            }
            .keyEvent { keyEvent: KeyEvent ->
                when (keyEvent.key) {
                    Key.MediaStop, Key.X -> {
                        activity?.finish()
                        return@keyEvent true
                    }

                    Key.MediaPlay -> {
                        player?.play()
                        return@keyEvent true
                    }

                    Key.MediaPlayPause -> {
                        player?.let {
                            if (it.isPlaying) {
                                it.pause()
                                updateLastInteraction()
                            } else {
                                it.play()
                            }
                        }
                        return@keyEvent true

                    }

                    Key.MediaPause, Key.P -> {
                        player?.pause()
                        updateLastInteraction()
                        return@keyEvent true
                    }

                    Key.Back, Key.Escape, Key.ButtonB, Key.Backspace -> {
                        if (showControls) {
                            hideControls()
                            return@keyEvent true
                        } else {
                            activity?.finish()
                            return@keyEvent true
                        }
                    }
                }

                if (!showControls && !isTVMode) {
                    when (keyEvent.key) {
                        Key.DirectionLeft -> {
                            currentSkipTime -= backwardSpeed.inWholeMilliseconds
                            updateSeekInteraction()
                            return@keyEvent true
                        }

                        Key.DirectionRight -> {
                            currentSkipTime += forwardSpeed.inWholeMilliseconds
                            updateSeekInteraction()
                            return@keyEvent true
                        }
                    }
                    bottomControlFocusRequester.requestFocus()
                    updateLastInteraction()
                    return@keyEvent true
                } else {
                    updateLastInteraction()
                    return@keyEvent false
                }
            }
            .clickable(
                indication = null,
                interactionSource = interactionSource,
            ) {
                showControls = !showControls
                if (showControls) lastInteraction.longValue = System.currentTimeMillis()
            },
        contentAlignment = Alignment.BottomCenter
    ) {
        Box(
            modifier = Modifier.visible(
                visible = showControls,
            )
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.SpaceBetween,
                modifier = Modifier
                    .fillMaxWidth()
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .wrapContentHeight()
                        .background(
                            brush = Brush.linearGradient(
                                colors = listOf(
                                    Color.Black.copy(alpha = 0.90f),
                                    Color.Black.copy(alpha = if (compact) 0.55f else 0f),
                                ),
                                start = Offset(0f, 0f),
                                end = Offset(0f, Float.POSITIVE_INFINITY)
                            ),
                        )
                        .then(headerInsets),
                    horizontalArrangement = Arrangement.spacedBy(12.dp, alignment = Alignment.Start)
                ) {
                    Column(
                        modifier = Modifier
                            .padding(horizontal = controlsPadding, vertical = if (compact) 4.dp else controlsPadding)
                            .weight(1f),
                    ) {
                        Row(
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            val state by VideoPlayerObject.implementation.playbackData.collectAsState(
                                null
                            )
                            state?.let {
                                ItemHeader(
                                    modifier = Modifier
                                        .weight(1f),
                                    it,
                                    compact = compact,
                                )
                            }
                            if (inlineSkip) skipPrompt(handheld, true)
                            if (!leanBackEnabled(LocalContext.current)) {
                                IconButton(
                                    {
                                        activity?.finish()
                                    }
                                ) {
                                    Icon(
                                        Iconsax.Outline.CloseSquare,
                                        modifier = Modifier
                                            .size(42.dp)
                                            .focusable(false),
                                        contentDescription = stringResource(R.string.jms_close_player),
                                        tint = Color.White,
                                    )
                                }
                            } else {
                                CurrentTime()
                            }
                        }
                    }
                }
                if (handheld) {
                    Box(
                        modifier = Modifier.weight(1f).fillMaxWidth().displayCutoutPadding(),
                        contentAlignment = Alignment.Center
                    ) {
                        PlaybackButtons(exoPlayer, bottomControlFocusRequester, handheld = true) {
                            updateLastInteraction()
                        }
                    }
                } else {
                    Spacer(modifier = Modifier.weight(1f))
                }
                // Progress Bar
                Column(
                    modifier = Modifier
                        .background(
                            brush = Brush.linearGradient(
                                colors = listOf(
                                    Color.Black.copy(alpha = if (compact) 0.55f else 0f),
                                    Color.Black.copy(alpha = 0.9f),
                                ),
                                start = Offset(0f, 0f),
                                end = Offset(0f, Float.POSITIVE_INFINITY)
                            ),
                        )
                        .padding(horizontal = controlsPadding)
                        .displayCutoutPadding()
                        .padding(top = 8.dp, bottom = controlsPadding)
                ) {
                    ProgressBar(
                        modifier = Modifier,
                        exoPlayer, bottomControlFocusRequester, ::updateLastInteraction
                    )
                    if (!compact) ChapterNavigation(exoPlayer, ::updateLastInteraction)
                    Row(
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .fillMaxWidth()
                    ) {
                        LeftButtons(
                            openChapterSelection = {
                                showChapterDialog = true
                            },
                            openPlaybackSpeedPicker = {
                                showSpeedDialog = true
                            }
                        )
                        if (compact) {
                            // A separate chapter row would squeeze the weighted play controls on short screens.
                            ChapterNavigation(exoPlayer, ::updateLastInteraction, compact = true)
                        } else if (!handheld) {
                            PlaybackButtons(exoPlayer, bottomControlFocusRequester) {
                                updateLastInteraction()
                            }
                        }
                        RightButtons(showAudioDialog, showSubDialog)
                    }
                }
            }
        }
        if (!inlineSkip) skipPrompt(handheld, false)
        SeekOverlay(value = currentSkipTime, lowResource = settings?.lowResourceMode == true)
        if (buffering && !playing) {
            CircularProgressIndicator(
                modifier = Modifier
                    .align(alignment = Alignment.Center)
                    .size(64.dp),
                strokeCap = StrokeCap.Round,
                strokeWidth = 10.dp
            )
        }
    }

    if (showAudioDialog.value) {
        AudioPicker(
            player = exoPlayer,
            onDismissRequest = {
                showAudioDialog.value = false
            }
        )
    }

    if (showSubDialog.value) {
        SubtitlePicker(
            player = exoPlayer,
            onDismissRequest = {
                showSubDialog.value = false
            }
        )
    }

    if (showChapterDialog) {
        ChapterSelectionSheet(
            onSelected = {
                exoPlayer.seekTo(it.time)
                showChapterDialog = false
            },
            onDismiss = {
                showChapterDialog = false
            }
        )
    }

    if (showSpeedDialog) {
        PlaybackSpeedPicker(
            player = exoPlayer,
            onDismissRequest = {
                showSpeedDialog = false
            }
        )
    }
}

@kotlin.OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ChapterNavigation(player: ExoPlayer, onInteraction: () -> Unit, compact: Boolean = false) {
    val chapters by VideoPlayerObject.chapters.collectAsState(emptyList())
    val position by VideoPlayerObject.position.collectAsState(0L)
    val duration by VideoPlayerObject.duration.collectAsState(0L)
    val timestamps = chapters.orEmpty().map { it.time }
    if (timestamps.none { it >= 0 && it < duration }) return
    val previous = chapterTarget(timestamps, position, duration, false)
    val next = chapterTarget(timestamps, position, duration, true)
    val previousLabel = stringResource(R.string.jms_previous_chapter)
    val nextLabel = stringResource(R.string.jms_next_chapter)
    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = if (compact) Modifier else Modifier.fillMaxWidth()) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            CustomButton(
                modifier = Modifier.semantics { contentDescription = previousLabel },
                enabled = previous != null,
                shape = androidx.compose.foundation.shape.RoundedCornerShape(8.dp),
                onClick = {
                    chapterTarget(timestamps, player.currentPosition, player.duration, false)?.let {
                        player.seekTo(it)
                        onInteraction()
                    }
                },
            ) {
                if (compact) Icon(Iconsax.Filled.Backward, contentDescription = null)
                else Text("‹│ $previousLabel", style = MaterialTheme.typography.labelLarge)
            }
            CustomButton(
                modifier = Modifier.semantics { contentDescription = nextLabel },
                enabled = next != null,
                shape = androidx.compose.foundation.shape.RoundedCornerShape(8.dp),
                onClick = {
                    chapterTarget(timestamps, player.currentPosition, player.duration, true)?.let {
                        player.seekTo(it)
                        onInteraction()
                    }
                },
            ) {
                if (compact) Icon(Iconsax.Filled.Forward, contentDescription = null)
                else Text("$nextLabel │›", style = MaterialTheme.typography.labelLarge)
            }
        }
        if (leanBackEnabled(LocalContext.current)) {
            Text(stringResource(R.string.jms_chapter_controller_hint), style = MaterialTheme.typography.labelSmall)
        }
    }
}

@Composable
private fun SeekIcon(seconds: Long, forward: Boolean, handheld: Boolean) {
    val amount = seconds.coerceIn(0L, Int.MAX_VALUE.toLong()).toInt()
    val description = pluralStringResource(
        if (forward) MediaStrings.plurals.exo_controls_fastforward_by_amount_description
        else MediaStrings.plurals.exo_controls_rewind_by_amount_description,
        amount, amount,
    )
    val diameter = if (handheld) 30.dp else 42.dp
    val digits = amount.toString()
    // The number is part of the glyph. Keep it inside the arrow at large font scales.
    val glyphSize = with(LocalDensity.current) {
        (diameter * minOf(0.39f, 0.85f / digits.length)).toSp()
    }
    Box(
        modifier = Modifier.size(diameter).clearAndSetSemantics { contentDescription = description },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            Iconsax.Outline.Refresh,
            modifier = Modifier.fillMaxSize().scale(scaleX = if (forward) -1f else 1f, scaleY = 1f),
            contentDescription = null,
        )
        Text(
            digits,
            style = MaterialTheme.typography.bodySmall.copy(
                fontSize = glyphSize, lineHeight = glyphSize, letterSpacing = 0.sp,
            ),
            maxLines = 1,
        )
    }
}

// Control Buttons
@Composable
fun PlaybackButtons(
    player: ExoPlayer,
    bottomControlFocusRequester: FocusRequester,
    handheld: Boolean = false,
    onPause: () -> Unit,
) {
    val state by VideoPlayerObject.videoPlayerState.collectAsState(null)

    val forwardSpeed by PlayerSettingsObject.forwardSpeed.collectAsState(30.seconds)
    val backwardSpeed by PlayerSettingsObject.backwardSpeed.collectAsState(15.seconds)

    val playbackData by VideoPlayerObject.implementation.playbackData.collectAsState(null)
    val nextVideo = playbackData?.nextVideo
    val previousVideo = playbackData?.previousVideo

    val showEpisodes = !handheld || previousVideo != null || nextVideo != null
    // Unlike the TV row, the handheld transport buttons sit over unshaded frames.
    val transportBackground = if (handheld) Color.Black.copy(alpha = 0.60f) else Color.White.copy(alpha = 0.1f)
    val isPlaying = state?.playing ?: false

    val isTVMode by VideoPlayerObject.implementation.isTVMode.collectAsState(false)

    Row(
        modifier = Modifier
            .padding(horizontal = 4.dp, vertical = 6.dp)
            .wrapContentWidth(),
        horizontalArrangement = Arrangement.spacedBy(
            if (handheld) (if (showEpisodes) 8.dp else 24.dp) else 12.dp,
            alignment = Alignment.CenterHorizontally
        ),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (!isTVMode) {
            if (showEpisodes) {
                CustomButton(
                    backgroundColor = transportBackground,
                    onClick = { VideoPlayerObject.videoPlayerControls?.loadPreviousVideo {} },
                    enabled = previousVideo != null,
                ) {
                    Icon(
                        Iconsax.Filled.Backward,
                        contentDescription = previousVideo?.title,
                    )
                }
            }
            CustomButton(
                backgroundColor = transportBackground,
                onClick = {
                    player.seekTo(
                        player.currentPosition - backwardSpeed.inWholeMilliseconds
                    )
                },
            ) {
                SeekIcon(backwardSpeed.inWholeSeconds, forward = false, handheld = handheld)
            }
        }
        CustomButton(
            modifier = Modifier
                .focusRequester(bottomControlFocusRequester)
                .defaultSelected(true),
            padding = if (handheld) 16.dp else 12.dp,
            enableScaledFocus = true,
            backgroundColor = if (handheld) Color.White else Color.White.copy(alpha = 0.1f),
            foreGroundColor = if (handheld) Color(0xFF090B0F) else Color.White,
            onClick = {
                if (player.isPlaying) {
                    player.pause()
                    onPause()
                } else {
                    player.play()
                }
            },
        ) {
            Icon(
                if (isPlaying) Iconsax.Filled.Pause else Iconsax.Filled.Play,
                modifier = Modifier.size(if (handheld) 38.dp else 45.dp),
                contentDescription = stringResource(
                    if (isPlaying) MediaStrings.string.exo_controls_pause_description
                    else MediaStrings.string.exo_controls_play_description,
                ),
            )
        }
        if (!isTVMode) {
            CustomButton(
                backgroundColor = transportBackground,
                onClick = {
                    player.seekTo(
                        player.currentPosition + forwardSpeed.inWholeMilliseconds
                    )
                },
            ) {
                SeekIcon(forwardSpeed.inWholeSeconds, forward = true, handheld = handheld)
            }

            if (showEpisodes) {
                CustomButton(
                    backgroundColor = transportBackground,
                    onClick = { VideoPlayerObject.videoPlayerControls?.loadNextVideo {} },
                    enabled = nextVideo != null,
                ) {
                    Icon(
                        Iconsax.Filled.Forward,
                        contentDescription = nextVideo?.title,
                    )
                }
            }
        }
    }
}

@Composable
internal fun RowScope.LeftButtons(
    openChapterSelection: () -> Unit,
    openPlaybackSpeedPicker: () -> Unit,
) {
    val chapters by VideoPlayerObject.chapters.collectAsState(emptyList())
    val isTVMode by VideoPlayerObject.implementation.isTVMode.collectAsState(false)


    Row(
        modifier = Modifier.weight(1f),
        horizontalArrangement = Arrangement.spacedBy(12.dp, alignment = Alignment.Start)
    ) {
        if (!isTVMode) {
            CustomButton(
                onClick = openChapterSelection,
                enabled = chapters?.isNotEmpty() == true
            ) {
                Icon(
                    Iconsax.Filled.Check,
                    contentDescription = stringResource(R.string.jms_chapters),
                )
            }

            CustomButton(
                onClick = openPlaybackSpeedPicker,
                enabled = true
            ) {
                Icon(
                    Iconsax.Filled.Flash,
                    contentDescription = stringResource(MediaStrings.string.exo_controls_playback_speed),
                )
            }
        }
    }
}

@Composable
internal fun RowScope.RightButtons(
    showAudioDialog: MutableState<Boolean>,
    showSubDialog: MutableState<Boolean>
) {
    val hasSubtitles by VideoPlayerObject.hasSubtracks.collectAsState(false)
    val hasAudioTracks by VideoPlayerObject.hasAudioTracks.collectAsState(false)

    val isTVMode by VideoPlayerObject.implementation.isTVMode.collectAsState(false)

    Row(
        modifier = Modifier.weight(1f),
        horizontalArrangement = Arrangement.spacedBy(12.dp, alignment = Alignment.End)
    ) {
        if (isTVMode) {
            CustomButton(
                onClick = {
                    VideoPlayerObject.toggleGuideVisibility()
                },
            ) {
                Icon(
                    Iconsax.Filled.SliderVertical,
                    contentDescription = stringResource(R.string.jms_tv_guide),
                )
            }
        } else {
            CustomButton(
                enabled = hasAudioTracks,
                onClick = {
                    showAudioDialog.value = true
                },
            ) {
                Icon(
                    Iconsax.Filled.AudioSquare,
                    contentDescription = stringResource(MediaStrings.string.exo_track_selection_title_audio),
                )
            }
            CustomButton(
                enabled = hasSubtitles,
                onClick = {
                    showSubDialog.value = true
                },
            ) {
                Icon(
                    Iconsax.Filled.Subtitle,
                    contentDescription = stringResource(R.string.jms_subtitles),
                )
            }
        }
    }
}
