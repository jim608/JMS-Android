package com.jim608.jms.composables.controls

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.unit.dp
import io.github.rabehx.iconsax.Iconsax
import io.github.rabehx.iconsax.outline.Refresh
import kotlin.math.absoluteValue

@Composable
internal fun BoxScope.SeekOverlay(
    modifier: Modifier = Modifier,
    value: Long = 0L,
    lowResource: Boolean = false,
) {
    if (lowResource) {
        if (value != 0L) SeekBadge(value, modifier.align(Alignment.Center))
        return
    }
    // Repeated presses update a single badge. Only visibility changes animate,
    // and exit retains the last direction and amount instead of flashing zero.
    AnimatedContent(
        targetState = value,
        contentKey = { it != 0L },
        modifier = modifier.align(Alignment.Center),
        contentAlignment = Alignment.Center,
        transitionSpec = {
            val enter = fadeIn(tween(140)) + scaleIn(tween(140, easing = LinearOutSlowInEasing), initialScale = 0.95f)
            (enter togetherWith fadeOut(tween(140))).using(null)
        },
        label = "seekFeedback",
    ) { amount ->
        if (amount != 0L) SeekBadge(amount)
    }
}

@Composable
private fun SeekBadge(amount: Long, modifier: Modifier = Modifier) {
    val seconds = (amount / 1000L).absoluteValue.coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
    val description = if (amount < 0L) {
        androidx.media3.ui.R.plurals.exo_controls_rewind_by_amount_description
    } else {
        androidx.media3.ui.R.plurals.exo_controls_fastforward_by_amount_description
    }
    Box(
        modifier = modifier
            .wrapContentSize()
            .background(color = Color.Black.copy(alpha = 0.85f), shape = CircleShape)
            .padding(12.dp),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            Iconsax.Outline.Refresh,
            modifier = Modifier
                .size(65.dp)
                .scale(scaleX = if (amount < 0L) 1f else -1f, scaleY = 1f),
            contentDescription = pluralStringResource(description, seconds, seconds),
            tint = Color.White,
        )
        Text(seconds.toString(), color = Color.White)
    }
}
