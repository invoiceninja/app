package com.invoiceninja.admin.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import androidx.wear.compose.material3.ButtonColors
import androidx.wear.compose.material3.ButtonDefaults
import androidx.wear.compose.material3.ColorScheme
import androidx.wear.compose.material3.MaterialTheme

/**
 * D19's colour roles on Wear: brand blue only for running clocks and
 * running cues, amber only for Still on it?, green only for the stamped
 * back; Stop is the brand's stop red with white ink, the same as the phone's
 * timer bar and the Apple Watch (Hillel, 2026-12-14: M3's pink dark `error`
 * read as soft, not as Stop); hand-off and navigation buttons are neutral.
 */
object WristColors {
  /** `runningOnInverse`, fixed: never the user's accent. */
  val running = Color(0xFF7AB4E8)
  val amber = Color(0xFFF0A63A)
  val green = Color(0xFF1F8A4E)
  val stop = Color(0xFFE34948)
  val onStop = Color(0xFFFFFFFF)
  val stopAllContainer = Color(0xFF3B1E1E)
  /** Stop all's ink on its dark container: the stop red, lightened to read there. */
  val stopAllInk = Color(0xFFFF9C97)
  val muted = Color(0xFFB8BCC4)
  val frozen = Color(0xFFD7D9DE)
}

/** The wrist's clock, for the few things timed to the millisecond (Undo's 800 ms). */
val LocalClock = staticCompositionLocalOf<() -> Long> { System::currentTimeMillis }

@Composable
fun WristTheme(content: @Composable () -> Unit) {
  MaterialTheme(
      colorScheme = ColorScheme(error = WristColors.stop, onError = WristColors.onStop),
      content = content,
  )
}

@Composable
fun stopColors(): ButtonColors =
    ButtonDefaults.buttonColors(containerColor = WristColors.stop, contentColor = WristColors.onStop, iconColor = WristColors.onStop)

@Composable
fun neutralColors(): ButtonColors = ButtonDefaults.filledTonalButtonColors()

/** The session clock: tabular digits, so it doesn't jitter as it ticks. */
val ClockStyle =
    TextStyle(fontSize = 40.sp, fontWeight = FontWeight.Medium, fontFeatureSettings = "tnum", color = WristColors.running)
