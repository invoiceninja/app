package com.invoiceninja.admin.wear.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.wear.compose.foundation.lazy.TransformingLazyColumn
import androidx.wear.compose.foundation.lazy.TransformingLazyColumnScope
import androidx.wear.compose.foundation.lazy.TransformingLazyColumnState
import androidx.wear.compose.foundation.lazy.rememberTransformingLazyColumnState
import androidx.wear.compose.material3.ButtonColors
import androidx.wear.compose.material3.CircularProgressIndicator
import androidx.wear.compose.material3.EdgeButton
import androidx.wear.compose.material3.EdgeButtonSize
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import com.invoiceninja.admin.wear.ui.NinjaPainter.Look

/** The bottom edge's one action: never Stop all, never Undo within 800 ms of a Stop. */
data class Edge(
    val label: String,
    val onClick: () -> Unit,
    val stop: Boolean = false,
    val enabled: Boolean = true,
    val description: String? = null,
)

/**
 * One scrolling root per state (DESIGN § Navigation): the hero first, with
 * the edge button under it, and the crown scrolling on to the rest. The edge
 * belongs to the hero, so it fades out as the list scrolls away from it and
 * nothing tappable sits just above it.
 */
@Composable
fun EdgeScreen(
    edge: Edge?,
    modifier: Modifier = Modifier,
    state: TransformingLazyColumnState = rememberTransformingLazyColumnState(),
    ring: Float? = null,
    content: TransformingLazyColumnScope.() -> Unit,
) {
  ScreenScaffold(scrollState = state, modifier = modifier) { padding ->
    Box(Modifier.fillMaxSize()) {
      TransformingLazyColumn(
          state = state,
          contentPadding = padding,
          modifier = Modifier.fillMaxSize().testTag("root"),
          horizontalAlignment = Alignment.CenterHorizontally,
      ) {
        content()
      }
      if (edge != null) {
        val atTop = !state.canScrollBackward
        val alpha by animateFloatAsState(if (atTop) 1f else 0f, label = "edge")
        if (alpha > 0.01f) {
          val colors: ButtonColors = if (edge.stop) stopColors() else neutralColors()
          EdgeButton(
              onClick = edge.onClick,
              enabled = edge.enabled && atTop,
              buttonSize = if (edge.label.length > 10) EdgeButtonSize.Medium else EdgeButtonSize.Small,
              colors = colors,
              modifier =
                  Modifier.align(Alignment.BottomCenter)
                      .graphicsLayer { this.alpha = alpha * if (edge.enabled) 1f else 0.4f }
                      .testTag("edge")
                      .semantics { edge.description?.let { contentDescription = it } },
          ) {
            if (edge.label.length > 10) {
              Text(edge.label, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelSmall)
            } else {
              Text(edge.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
          }
        }
      }
      if (ring != null) {
        CircularProgressIndicator(progress = { ring }, modifier = Modifier.fillMaxSize().testTag("ring"))
      }
    }
  }
}

/** Room for the edge button under the hero, so nothing sits behind it at the top. */
fun TransformingLazyColumnScope.edgeRoom() {
  item { Spacer(Modifier.height(64.dp)) }
}

@Composable
fun Header(look: Look, text: String, animate: Boolean, color: Color = MaterialTheme.colorScheme.onSurface) {
  Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
    Ninja(look, 22.dp, animate = animate)
    Spacer(Modifier.width(6.dp))
    Text(text, style = MaterialTheme.typography.labelMedium, color = color, maxLines = 1)
  }
}

@Composable
fun Centered(
    text: String,
    modifier: Modifier = Modifier,
    style: androidx.compose.ui.text.TextStyle = MaterialTheme.typography.bodyMedium,
    color: Color = MaterialTheme.colorScheme.onSurface,
    maxLines: Int = 2,
) {
  Text(
      text,
      modifier = modifier.fillMaxWidth().padding(horizontal = 8.dp),
      style = style,
      color = color,
      textAlign = TextAlign.Center,
      maxLines = maxLines,
      overflow = TextOverflow.Ellipsis,
  )
}

/** Where the time is, in its own small box (DESIGN § Stopped). */
@Composable
fun StatusChip(text: String, modifier: Modifier = Modifier) {
  Box(
      modifier
          .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(12.dp))
          .padding(horizontal = 10.dp, vertical = 3.dp),
  ) {
    Text(text, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurface, maxLines = 2)
  }
}

@Composable
fun MessageBody(look: Look, title: String, body: String?, animate: Boolean) {
  Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
    Ninja(look, 36.dp, animate = animate)
    Spacer(Modifier.height(8.dp))
    Centered(title, style = MaterialTheme.typography.titleMedium, maxLines = 3)
    if (body != null) {
      Spacer(Modifier.height(4.dp))
      Centered(body, style = MaterialTheme.typography.bodySmall, color = WristColors.muted, maxLines = 5)
    }
  }
}
