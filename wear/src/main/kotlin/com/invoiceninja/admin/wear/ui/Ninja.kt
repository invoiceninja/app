package com.invoiceninja.admin.wear.ui

import android.provider.Settings
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Dp
import com.invoiceninja.admin.wear.ui.NinjaPainter.Look

/** Whether moves may play: not with the system's animations off (Reduce Motion's twin). */
@Composable
fun motionAllowed(): Boolean {
  val context = LocalContext.current
  return remember {
    runCatching {
          Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) != 0f
        }
        .getOrDefault(true)
  }
}

/**
 * The state's one picture. On Wear two moves play, only on an event and
 * only with the screen fully on (DESIGN § D13): the wake (eyes open) on a
 * start, and the wink then the stamp on a stop, landing by 450 ms. Any other
 * change, Always-On, or animations off: a cut to the new picture.
 */
@Composable
fun Ninja(look: Look, size: Dp, modifier: Modifier = Modifier, animate: Boolean = true, dim: Boolean = false) {
  val allowed = animate && motionAllowed()
  var shown by remember { mutableStateOf(look) }
  val eyes = remember { Animatable(NinjaPainter.defaultEyes(look)) }
  val turn = remember { Animatable(0f) }
  LaunchedEffect(look, allowed) {
    val from = shown
    if (!allowed || from == look) {
      shown = look
      eyes.snapTo(NinjaPainter.defaultEyes(look))
      turn.snapTo(0f)
      return@LaunchedEffect
    }
    when {
      look == Look.STAMPED -> {
        // The wink (100 ms), then turning over to the stamped back.
        eyes.animateTo(0.1f, tween(100))
        eyes.animateTo(1f, tween(80))
        turn.animateTo(90f, tween(130))
        shown = Look.STAMPED
        turn.snapTo(-90f)
        turn.animateTo(0f, tween(140))
      }
      look == Look.AWAKE -> {
        // The wake: eyes shut, then open on the clock.
        shown = Look.AWAKE
        eyes.snapTo(0.1f)
        eyes.animateTo(1f, tween(420))
      }
      else -> {
        shown = look
        eyes.snapTo(NinjaPainter.defaultEyes(look))
      }
    }
  }
  Canvas(
      modifier
          .size(size)
          .clearAndSetSemantics {}
          .graphicsLayer {
            rotationY = turn.value
            cameraDistance = 12f * density
            alpha = if (dim) 0.5f else 1f
          },
  ) {
    drawIntoCanvas {
      NinjaPainter.draw(
          it.nativeCanvas,
          0f,
          0f,
          this.size.minDimension,
          shown,
          paper = if (dim) 0xFF8A8A8A.toInt() else if (shown == Look.WARY) NinjaPainter.AMBER else NinjaPainter.PAPER,
          eyeOpen = eyes.value,
      )
    }
  }
}
