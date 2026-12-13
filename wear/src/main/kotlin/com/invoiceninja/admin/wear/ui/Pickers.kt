package com.invoiceninja.admin.wear.ui

import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.rotary.onRotaryScrollEvent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.EdgeButton
import androidx.wear.compose.material3.FilledTonalIconButton
import androidx.wear.compose.material3.ListHeader
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import com.invoiceninja.admin.wear.R
import com.invoiceninja.admin.wear.contract.Answer
import com.invoiceninja.admin.wear.contract.Durations
import com.invoiceninja.admin.wear.contract.RecentTask
import com.invoiceninja.admin.wear.model.Words
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/** Stopped at…, Switched at…, Change end time: the moment, between the session's start and the tap. */
data class PickRequest(
    val title: String,
    /** The session's start: nothing earlier. */
    val min: Long,
    /** The tap (or the stop's tap): nothing later. */
    val max: Long,
    /** What a pick bills from. */
    val billFrom: Long,
    val onPick: (Long) -> Unit,
)

object PickTimes {
  const val STEP_MS = 5 * 60_000L
  const val FAST_STEP_MS = 15 * 60_000L

  /** The presets (D14): the last full hour, 30 minutes ago, an hour ago, inside the session. */
  fun presets(min: Long, max: Long, zone: ZoneId = ZoneId.systemDefault()): List<Long> {
    val hour = Instant.ofEpochMilli(max).atZone(zone).truncatedTo(ChronoUnit.HOURS).toInstant().toEpochMilli()
    return listOf(hour, max - 30 * 60_000L, max - 60 * 60_000L)
        .filter { it > min && it <= max - STEP_MS }
        .distinct()
        .sortedDescending()
  }

  /** A crown detent from [value]: 5 minutes, 15 spun fast, kept inside the session. */
  fun step(value: Long, detents: Int, fast: Boolean, min: Long, max: Long): Long {
    val step = if (fast) FAST_STEP_MS else STEP_MS
    val floor = value - Math.floorMod(value, STEP_MS)
    val next = if (detents < 0 && floor != value) floor + (detents + 1) * step else floor + detents * step
    return next.coerceIn(min, max)
  }
}

@Composable
fun PickTimeScreen(request: PickRequest, words: Words) {
  val context = LocalContext.current
  val texts = remember(words) { Texts(context, words) }
  var fine by remember { mutableStateOf(false) }
  if (fine) {
    FinePicker(request, texts)
    return
  }
  val presets = remember(request) { PickTimes.presets(request.min, request.max) }
  EdgeScreen(edge = null) {
    item { ListHeader { Text(request.title) } }
    items(presets.size) { i ->
      val at = presets[i]
      val bills = Durations.short((at - request.billFrom) / 1000, false)
      Button(
          onClick = { request.onPick(at) },
          modifier = Modifier.fillMaxWidth(),
          colors = neutralColors(),
          label = { Text(texts.time(at)) },
          secondaryLabel = { Text(bills) },
      )
    }
    item {
      Button(
          onClick = { fine = true },
          modifier = Modifier.fillMaxWidth(),
          colors = neutralColors(),
          label = { Text(stringResource(R.string.pick)) },
      )
    }
  }
}

/** The crown in 5-minute steps (15 spun fast), each showing what it bills: "12:25 PM · 2h 43m". */
@Composable
private fun FinePicker(request: PickRequest, texts: Texts) {
  var value by remember {
    mutableLongStateOf(PickTimes.step(request.max, 0, false, request.min, request.max))
  }
  var travel by remember { mutableFloatStateOf(0f) }
  val focus = remember { FocusRequester() }
  LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
  val bills = Durations.short((value - request.billFrom) / 1000, false)
  ScreenScaffold {
    Column(
        modifier =
            Modifier.fillMaxSize()
                .testTag("fine")
                .onRotaryScrollEvent { e ->
                  travel += e.verticalScrollPixels
                  val detents = (travel / 48f).toInt()
                  if (detents != 0) {
                    travel -= detents * 48f
                    value = PickTimes.step(value, detents, kotlin.math.abs(e.verticalScrollPixels) > 120f, request.min, request.max)
                  }
                  true
                }
                .focusRequester(focus)
                .focusable(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
      Text(request.title, style = MaterialTheme.typography.labelMedium)
      Spacer(Modifier.height(4.dp))
      Text(texts.time(value), style = ClockStyle.copy(fontSize = 30.sp, color = MaterialTheme.colorScheme.onSurface))
      Text(bills, style = MaterialTheme.typography.labelSmall, color = WristColors.muted)
      Spacer(Modifier.height(6.dp))
      Row(horizontalArrangement = Arrangement.Center) {
        FilledTonalIconButton(
            onClick = { value = PickTimes.step(value, -1, false, request.min, request.max) },
            modifier = Modifier.size(48.dp).semantics { contentDescription = "−5m" },
        ) {
          Text("−")
        }
        Spacer(Modifier.width(12.dp))
        FilledTonalIconButton(
            onClick = { value = PickTimes.step(value, 1, false, request.min, request.max) },
            modifier = Modifier.size(48.dp).semantics { contentDescription = "+5m" },
        ) {
          Text("+")
        }
      }
      Spacer(Modifier.height(56.dp))
    }
    EdgeButton(
        onClick = { request.onPick(value) },
        colors = neutralColors(),
        modifier = Modifier.align(Alignment.BottomCenter).testTag("edge"),
    ) {
      Text(texts.time(value), maxLines = 1)
    }
  }
}

/** A booked job, asked on the wrist (D4): the answers the phone planned, each one tap. */
@Composable
fun BookedScreen(task: RecentTask, answers: List<Answer>, words: Words, now: Long, onAnswer: (Answer) -> Unit) {
  val context = LocalContext.current
  val texts = remember(words) { Texts(context, words) }
  val booking = task.booking
  EdgeScreen(edge = null) {
    item {
      Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
        Centered(task.title, style = MaterialTheme.typography.titleSmall)
        if (booking != null) {
          Centered(
              words.fill("booked_from_to", "start" to texts.time(booking.start), "end" to texts.time(booking.end)),
              style = MaterialTheme.typography.labelSmall,
              color = WristColors.muted,
          )
        }
      }
    }
    val live = answers.filter { now < it.wristUntil }
    items(live.size) { i ->
      val answer = live[i]
      val later = booking != null && booking.start > now
      val (label, secondary, description) =
          when {
            answer.answer == "booking" ->
                Triple(
                    words["start_from_booking"],
                    context.getString(R.string.since_time, texts.time(answer.startAt ?: booking?.start ?: now)),
                    context.getString(R.string.cd_start_from_booking, task.title),
                )
            later ->
                Triple(
                    context.getString(R.string.booked_later),
                    context.getString(R.string.booked_later_sub, texts.time(booking!!.start)),
                    context.getString(R.string.cd_start_from_now, task.title),
                )
            else ->
                Triple(
                    words["start_from_now"],
                    context.getString(R.string.starts_time, texts.time(now)),
                    context.getString(R.string.cd_start_from_now, task.title),
                )
          }
      Button(
          onClick = { onAnswer(answer) },
          modifier = Modifier.fillMaxWidth().semantics { contentDescription = description },
          colors = neutralColors(),
          label = { Text(label) },
          secondaryLabel = { Text(secondary) },
          icon = { Text("▶", color = WristColors.running) },
      )
    }
  }
}
