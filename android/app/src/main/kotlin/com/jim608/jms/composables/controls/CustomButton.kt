package com.jim608.jms.composables.controls

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.LocalContentColor
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.jim608.jms.utility.conditional

@Composable
internal fun CustomButton(
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
    enabled: Boolean = true,
    enableScaledFocus: Boolean = false,
    clickAnimation: Boolean = true,
    backgroundColor: Color = Color.White.copy(alpha = 0.1f),
    foreGroundColor: Color = Color.White,
    backgroundFocusedColor: Color = Color.White,
    foreGroundFocusedColor: Color = Color.Black,
    shape: Shape = CircleShape,
    onFocused: ((Boolean) -> Unit)? = null,
    padding: Dp = 12.dp,
    icon: @Composable () -> Unit,
) {
    val interactionSource = remember { MutableInteractionSource() }
    var isFocused by remember { mutableStateOf(false) }

    // Clickable emits press and release for the remote as well as touch.
    // Guide cells opt out and should not run an invisible scale animation.
    val animatedScale = if (clickAnimation) {
        val isPressed by interactionSource.collectIsPressedAsState()
        animateFloatAsState(
            targetValue = when {
                !enabled -> 1f
                isPressed -> 0.94f
                isFocused && enableScaledFocus -> 1.05f
                else -> 1f
            },
            animationSpec = tween(if (isPressed) 90 else 140, easing = LinearOutSlowInEasing),
            label = "buttonScaleAnimation"
        )
    } else null

    val currentContentColor by animateColorAsState(
        if (isFocused) {
            foreGroundFocusedColor
        } else {
            foreGroundColor
        }, animationSpec = tween(140), label = "buttonContentColor"
    )

    val currentBackgroundColor by animateColorAsState(
        if (isFocused) {
            backgroundFocusedColor
        } else {
            backgroundColor
        }, animationSpec = tween(140), label = "buttonBackground"
    )

    Box(
        modifier = modifier
            .conditional(animatedScale != null) {
                graphicsLayer {
                    val scale = animatedScale?.value ?: 1f
                    scaleX = scale
                    scaleY = scale
                }
            }
            .background(currentBackgroundColor, shape = shape)
            .onFocusChanged {
                isFocused = it.isFocused
                onFocused?.invoke(it.isFocused)
            }
            .clickable(
                enabled = enabled,
                interactionSource = interactionSource,
                indication = null,
                onClick = onClick
            )
            .alpha(if (enabled) 1f else 0.15f),
        contentAlignment = Alignment.Center
    ) {
        CompositionLocalProvider(LocalContentColor provides currentContentColor) {
            Box(modifier = Modifier.padding(padding)) {
                icon()
            }
        }
    }
}
