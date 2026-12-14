package com.invoiceninja.admin.wear.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.TransformingLazyColumnScope
import androidx.wear.compose.foundation.lazy.rememberTransformingLazyColumnState
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.ButtonDefaults
import androidx.wear.compose.material3.CompactButton
import androidx.wear.compose.material3.FilledIconButton
import androidx.wear.compose.material3.IconButtonDefaults
import androidx.wear.compose.material3.LinearProgressIndicator
import androidx.wear.compose.material3.ListHeader
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.Text
import com.invoiceninja.admin.wear.R
import com.invoiceninja.admin.wear.contract.Answer
import com.invoiceninja.admin.wear.contract.Durations
import com.invoiceninja.admin.wear.contract.RecentTask
import com.invoiceninja.admin.wear.model.NextChange
import com.invoiceninja.admin.wear.model.StartRow
import com.invoiceninja.admin.wear.model.StoppedItem
import com.invoiceninja.admin.wear.model.StoppedView
import com.invoiceninja.admin.wear.model.TimerView
import com.invoiceninja.admin.wear.model.Where
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.ui.NinjaPainter.Look
import kotlinx.coroutines.delay

/** What a screen can ask for; the activity turns each into a tap, stamped now. */
interface WristCallbacks {
  fun stop(timer: TimerView, stopAt: Long? = null)

  fun stopAll(timers: List<TimerView>)

  fun start(task: RecentTask)

  fun startBooked(task: RecentTask, answer: Answer)

  fun switchTo(from: TimerView, to: RecentTask, answer: Answer? = null, switchAt: Long? = null)

  fun cancel(timer: TimerView)

  fun wrongTask(timer: TimerView, to: RecentTask)

  fun undo(stopped: StoppedView)

  fun changeEndTime(stopped: StoppedView, item: StoppedItem, stopAt: Long)

  fun keepGoing(timer: TimerView)

  /** Open on phone: the task, or the task list. */
  fun openOnPhone(companyId: String? = null, taskId: String? = null)

  /** Play's listing, on the phone. */
  fun installOnPhone()

  fun firstRunDone()

  /** Navigation. */
  fun pickStopTime(timer: TimerView)

  fun pickSwitchTime(from: TimerView)

  fun pickEndTime(stopped: StoppedView, item: StoppedItem)

  fun booked(task: RecentTask, from: TimerView?)

  /** The in-app Not recorded notices were read (notifications off). */
  fun noticesSeen(actionIds: Set<String>)
}

/** Everything a root screen draws from. */
data class Frame(
    val state: WristState,
    val now: Long,
    val ambient: Boolean = false,
    val burnIn: Boolean = false,
    val talkBack: Boolean = false,
    val firstRunDone: Boolean = true,
    /** "Switched at…": the time the next switch is made at, or now. */
    val switchAt: Long? = null,
)

@Composable
fun RootScreen(frame: Frame, on: WristCallbacks) {
  val state = frame.state
  if (frame.ambient) {
    AmbientScreen(frame)
    return
  }
  when (state) {
    is WristState.Looking ->
        if (state.stillLooking) {
          Message(Look.DOZE, stringResource(R.string.still_looking_title), stringResource(R.string.still_looking_body), null)
        } else {
          Message(Look.DOZE, stringResource(R.string.looking_title), stringResource(R.string.looking_body), null)
        }
    WristState.NoPhoneApp ->
        Message(
            Look.AWAKE,
            stringResource(R.string.install_title),
            stringResource(R.string.install_body),
            Edge(stringResource(R.string.open_on_phone), on::installOnPhone),
        )
    WristState.UpdatePhone ->
        Message(
            Look.DOZE,
            stringResource(R.string.update_title),
            stringResource(R.string.update_body),
            Edge(stringResource(R.string.open_on_phone), on::installOnPhone),
        )
    WristState.SignedOut ->
        Message(
            Look.DOZE,
            stringResource(R.string.signed_out_title),
            stringResource(R.string.signed_out_body),
            Edge(stringResource(R.string.open_on_phone), { on.openOnPhone() }),
        )
    is WristState.Ready ->
        when {
          !frame.firstRunDone -> FirstRunScreen(on)
          state.notices.isNotEmpty() -> NoticeScreen(state, on)
          state.stillOnIt(frame.now) != null -> StillOnItScreen(frame, state, state.stillOnIt(frame.now)!!, on)
          state.running.size == 1 -> RunningScreen(frame, state, state.running.single(), on)
          state.running.size > 1 -> SeveralScreen(frame, state, on)
          else -> IdleScreen(frame, state, on)
        }
  }
}

@Composable
fun Message(look: Look, title: String, body: String?, edge: Edge?) {
  EdgeScreen(edge = edge) {
    item { MessageBody(look, title, body, animate = true) }
    if (edge != null) edgeRoom()
  }
}

/**
 * A refused command the watch couldn't post as a notification (notifications
 * off): said in the app instead, until it is read.
 */
@Composable
fun NoticeScreen(state: WristState.Ready, on: WristCallbacks) {
  val context = LocalContext.current
  val texts = remember(state.words) { Texts(context, state.words) }
  val notice = state.notices.first()
  EdgeScreen(edge = Edge(stringResource(R.string.done), { on.noticesSeen(state.notices.map { it.actionId }.toSet()) })) {
    item { MessageBody(Look.WARY, stringResource(R.string.not_recorded_title), texts.notice(notice, state.names), animate = false) }
    item {
      CompactButton(
          onClick = { on.openOnPhone(notice.companyId, notice.taskId) },
          colors = neutralColors(),
          label = { Text(stringResource(R.string.open_on_phone)) },
      )
    }
    edgeRoom()
  }
}

/** Wear's first run: no API adds a tile, so it says where the tile lives. */
@Composable
fun FirstRunScreen(on: WristCallbacks) {
  EdgeScreen(edge = Edge(stringResource(R.string.done), on::firstRunDone)) {
    item {
      MessageBody(Look.AWAKE, stringResource(R.string.first_run_title), stringResource(R.string.first_run_body), true)
    }
    edgeRoom()
  }
}

/** One timer: the hero, Stop on the edge; the crown reaches Stopped earlier? and Switch to. */
@Composable
fun RunningScreen(frame: Frame, state: WristState.Ready, timer: TimerView, on: WristCallbacks) {
  val context = LocalContext.current
  val texts = remember(state.words) { Texts(context, state.words) }
  val now = frame.now
  val start = timer.wristStart
  val window = if (frame.talkBack) NextChange.WRONG_TASK_TALKBACK_MS else NextChange.WRONG_TASK_MS
  val firstSeconds = start != null && now - start.at in 0 until window
  val listState = rememberTransformingLazyColumnState()
  val name = timer.title.ifEmpty { state.words["timer_running"] }
  val edge =
      when {
        firstSeconds ->
            Edge(
                stringResource(R.string.cancel),
                { on.cancel(timer) },
                stop = true,
                description = stringResource(R.string.cd_cancel_start, name),
            )
        timer.canStop ->
            Edge(state.words["stop"], { on.stop(timer) }, stop = true, description = stringResource(R.string.cd_stop, name))
        else -> Edge(stringResource(R.string.open_on_phone), { on.openOnPhone(timer.companyId, timer.taskId) })
      }
  val ring = if (firstSeconds) 1f - (now - start!!.at).toFloat() / window else null
  val minutes = timer.sessionSeconds(now) / 60
  val switchLabel = stringResource(R.string.switch_task)
  val hero =
      stringResource(R.string.cd_running, name, Durations.short(minutes * 60, false), texts.since(timer.runningSince, now))
  EdgeScreen(edge = edge, state = listState, ring = ring) {
    item {
      Header(
          Look.AWAKE,
          when {
            start != null && start.where == Where.WAITING_FOR_PHONE -> texts.where(Where.WAITING_FOR_PHONE)
            else -> texts.today(state.todaySeconds)
          },
          animate = true,
      )
    }
    item {
      Column(
          horizontalAlignment = Alignment.CenterHorizontally,
          modifier =
              Modifier.fillMaxWidth().testTag("hero").semantics(mergeDescendants = true) {
                contentDescription = hero
                customActions = listOf(CustomAccessibilityAction(switchLabel) { true })
              },
      ) {
        Text(Durations.clock(timer.sessionSeconds(now)), style = ClockStyle, maxLines = 1)
        Centered(name, style = MaterialTheme.typography.titleSmall)
        val subtitle = timer.subtitle(state.multiCompany)
        if (subtitle.isNotEmpty()) Centered(subtitle, style = MaterialTheme.typography.labelSmall, color = WristColors.muted, maxLines = 1)
        if (start?.answer == "booking" && start.bookedStart != null) {
          Centered(
              stringResource(R.string.from_the_booking_at, texts.time(start.bookedStart)),
              style = MaterialTheme.typography.labelSmall,
              color = WristColors.muted,
              maxLines = 1,
          )
        }
        Centered(
            stringResource(if (firstSeconds) R.string.wrong_task_hint else R.string.switch_hint),
            style = MaterialTheme.typography.labelSmall,
            color = WristColors.muted,
            maxLines = 1,
        )
      }
    }
    edgeRoom()
    // Task of its estimate: under the crown, so nothing crowds the edge.
    item {
      Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
        timer.estimate?.let { estimate ->
          LinearProgressIndicator(
              progress = { (timer.taskSeconds(now).toFloat() / estimate).coerceIn(0f, 1f) },
              modifier = Modifier.fillMaxWidth(0.7f),
          )
        }
        Centered(texts.task(timer, now), style = MaterialTheme.typography.labelSmall, color = WristColors.muted, maxLines = 1)
      }
    }
    if (firstSeconds) {
      // Only a task offered for the original tap: Wrong task? keeps that time.
      val offered =
          state.starts.filterIsInstance<StartRow.Plain>().filter { it.wristUntil > start!!.at }
      if (offered.isNotEmpty()) {
        item { ListHeader { Text(stringResource(R.string.wrong_task), modifier = Modifier.semantics { heading() }) } }
      }
      items(offered.size) { i ->
        val row = offered[i]
        TaskButton(row.recent, state, onClick = { on.wrongTask(timer, row.recent) }, cue = "▶")
      }
    } else {
      item {
        Button(
            onClick = { on.pickStopTime(timer) },
            modifier = Modifier.fillMaxWidth(),
            colors = neutralColors(),
            label = { Text(stringResource(R.string.stopped_earlier)) },
            secondaryLabel = { Text(stringResource(R.string.stopped_earlier_sub)) },
        )
      }
      switchRows(frame, state, timer, on, texts)
    }
  }
}

/** Switch to: "Then stops …", the Now chip (Switched at…), the rows. */
private fun TransformingLazyColumnScope.switchRows(
    frame: Frame,
    state: WristState.Ready,
    from: TimerView,
    on: WristCallbacks,
    texts: Texts,
) {
  item {
    ListHeader {
      Text(
          androidx.compose.ui.res.stringResource(R.string.switch_to),
          modifier = Modifier.semantics { heading() },
      )
    }
  }
  item {
    Centered(
        androidx.compose.ui.res.stringResource(R.string.then_stops, from.title.ifEmpty { state.words["timer_running"] }),
        style = MaterialTheme.typography.labelSmall,
        color = WristColors.muted,
    )
  }
  item {
    Button(
        onClick = { on.pickSwitchTime(from) },
        colors = neutralColors(),
        label = {
          Text(frame.switchAt?.let { texts.time(it) } ?: androidx.compose.ui.res.stringResource(R.string.switch_now))
        },
        secondaryLabel = { Text(androidx.compose.ui.res.stringResource(R.string.switched_at)) },
    )
  }
  val rows = state.starts
  items(rows.size) { i ->
    val row = rows[i]
    when (row) {
      is StartRow.Plain -> TaskButton(row.recent, state, onClick = { on.switchTo(from, row.recent, null, frame.switchAt) }, cue = "⇄")
      is StartRow.Booked -> TaskButton(row.recent, state, onClick = { on.booked(row.recent, from) }, cue = "⇄", booked = true)
      is StartRow.ResumeLast ->
          if (row.startable) {
            TaskButton(row.recent, state, onClick = { on.switchTo(from, row.recent, null, frame.switchAt) }, cue = "⇄")
          } else {
            PhoneRow(row.recent, state, on)
          }
      is StartRow.NeedsPhone -> PhoneRow(row.recent, state, on)
    }
  }
}

/** A task row: the whole row is the target (48 dp+), two-line names, a cue at the end. */
@Composable
fun TaskButton(task: RecentTask, state: WristState.Ready, onClick: () -> Unit, cue: String, booked: Boolean = false) {
  val context = LocalContext.current
  val texts = remember(state.words) { Texts(context, state.words) }
  val title = task.title.ifEmpty { stringResource(R.string.resume_last_task) }
  val secondary =
      when {
        booked && task.booking != null ->
            state.words.fill(
                "booked_from_to",
                "start" to texts.time(task.booking.start),
                "end" to texts.time(task.booking.end),
            )
        !state.names -> lastWorked(task, state, texts)
        else -> task.client
      }
  val description = stringResource(R.string.cd_start, title)
  Button(
      onClick = onClick,
      modifier = Modifier.fillMaxWidth().semantics { contentDescription = description },
      colors = neutralColors(),
      label = { Text(title, maxLines = 2, overflow = TextOverflow.Ellipsis) },
      secondaryLabel =
          if (secondary.isNotEmpty()) {
            { Text(secondary, maxLines = 1, overflow = TextOverflow.Ellipsis) }
          } else {
            null
          },
      icon = { Text(cue, color = WristColors.running) },
  )
}

@Composable
private fun lastWorked(task: RecentTask, state: WristState.Ready, texts: Texts): String {
  val company = state.let { s -> s.activeCompanyName.takeIf { task.companyId.isNotEmpty() } }.orEmpty()
  val at = task.lastWorked ?: return company
  return stringResource(R.string.company_stopped, company, texts.dayTime(at))
}

/** A task the phone didn't offer for now: Open on phone. */
@Composable
fun PhoneRow(task: RecentTask, state: WristState.Ready, on: WristCallbacks) {
  val title = task.title.ifEmpty { stringResource(R.string.resume_last_task) }
  val description = stringResource(R.string.cd_open_on_phone, title)
  Button(
      onClick = { on.openOnPhone(task.companyId, task.taskId) },
      modifier = Modifier.fillMaxWidth().semantics { contentDescription = description },
      colors = neutralColors(),
      label = { Text(title, maxLines = 2, overflow = TextOverflow.Ellipsis) },
      secondaryLabel = { Text(stringResource(R.string.needs_your_phone), maxLines = 1) },
      icon = { Text("↗", color = WristColors.muted) },
  )
}

/** Several timers: a card each with its own 48 dp Stop, then Stop both. No edge button. */
@Composable
fun SeveralScreen(frame: Frame, state: WristState.Ready, on: WristCallbacks) {
  val now = frame.now
  EdgeScreen(edge = null) {
    item {
      Header(
          Look.AWAKE,
          LocalContext.current.getString(R.string.timers_count, state.running.size),
          animate = true,
      )
    }
    items(state.running.size) { i ->
      val timer = state.running[i]
      val name = timer.title.ifEmpty { state.words["timer_running"] }
      Row(
          modifier =
              Modifier.fillMaxWidth()
                  .padding(vertical = 2.dp)
                  .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(20.dp))
                  .padding(start = 12.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
          verticalAlignment = Alignment.CenterVertically,
      ) {
        Column(Modifier.weight(1f)) {
          Text(Durations.clock(timer.sessionSeconds(now)), style = ClockStyle.copy(fontSize = 22.sp), maxLines = 1)
          Text(name, style = MaterialTheme.typography.labelMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
          val subtitle = timer.subtitle(state.multiCompany)
          if (subtitle.isNotEmpty()) {
            Text(subtitle, style = MaterialTheme.typography.labelSmall, color = WristColors.muted, maxLines = 1)
          }
        }
        if (timer.canStop) {
          val description = stringResource(R.string.cd_stop, name)
          FilledIconButton(
              onClick = { on.stop(timer) },
              modifier = Modifier.size(48.dp).semantics { contentDescription = description },
              colors = IconButtonDefaults.filledIconButtonColors(containerColor = WristColors.stop, contentColor = WristColors.onStop),
          ) {
            Text("■", color = WristColors.onStop)
          }
        }
      }
    }
    val stopped = state.stopped
    if (stopped != null) {
      items(stopped.items.size) { i -> StoppedRow(stopped, stopped.items[i], frame, state, on) }
    }
    item {
      val label = if (state.running.size == 2) stringResource(R.string.stop_both) else state.words["stop_all"]
      Button(
          onClick = { on.stopAll(state.running.filter { it.canStop }) },
          modifier = Modifier.fillMaxWidth(),
          colors = ButtonDefaults.buttonColors(containerColor = WristColors.stopAllContainer, contentColor = WristColors.stopAllInk),
          label = { Text(label) },
      )
    }
  }
}

/** One of two stopped, in place: its name in full, then "Stopped · 12m" and Undo. */
@Composable
private fun StoppedRow(stopped: StoppedView, item: StoppedItem, frame: Frame, state: WristState.Ready, on: WristCallbacks) {
  val armed = undoArmed(stopped, frame.now)
  Button(
      onClick = { if (armed) on.undo(stopped) },
      enabled = armed,
      modifier = Modifier.fillMaxWidth(),
      colors = neutralColors(),
      label = { Text(item.title.ifEmpty { state.words["timer_running"] }, maxLines = 2) },
      secondaryLabel = {
        Text(
            LocalContext.current.getString(R.string.stopped_duration, Durations.short(item.seconds, false)) +
                " · " + state.words["undo"],
        )
      },
  )
}

/** Undo takes taps only from 800 ms after the Stop (D13), exactly, not at the next tick. */
@Composable
fun undoArmed(stopped: StoppedView, now: Long): Boolean {
  var armed by remember(stopped.actionId) { mutableStateOf(now >= stopped.undoArmedAt) }
  val clock = LocalClock.current
  LaunchedEffect(stopped.actionId) {
    val wait = stopped.undoArmedAt - clock()
    if (wait > 0) delay(wait)
    armed = true
  }
  return armed || now >= stopped.undoArmedAt
}

/** Nothing running: the doze face, the stop on top while Undo lasts, then the start list. */
@Composable
fun IdleScreen(frame: Frame, state: WristState.Ready, on: WristCallbacks) {
  val context = LocalContext.current
  val texts = remember(state.words) { Texts(context, state.words) }
  val stopped = state.stopped
  val armed = stopped?.let { undoArmed(it, frame.now) } ?: false
  val edge =
      if (stopped != null) {
        val name = stopped.items.firstOrNull()?.title.orEmpty().ifEmpty { state.words["timer_running"] }
        Edge(
            state.words["timer_undo_stop"],
            { if (armed) on.undo(stopped) },
            enabled = armed,
            description = stringResource(R.string.cd_undo_stop, name),
        )
      } else {
        Edge(stringResource(R.string.more_tasks), { on.openOnPhone() })
      }
  EdgeScreen(edge = edge) {
    if (stopped != null) {
      item { StoppedCard(stopped, state, texts, on) }
    } else {
      item {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
          Header(Look.DOZE, stringResource(R.string.nothing_running), animate = true)
          val today = Durations.short(state.todaySeconds, withSeconds = false)
          Text(
              if (state.severalCompanies) stringResource(R.string.today_value_all, today) else stringResource(R.string.today_value, today),
              style = MaterialTheme.typography.labelSmall,
              color = WristColors.muted,
          )
        }
      }
    }
    if (stopped != null) {
      edgeRoom()
      // Under the crown: nothing tappable sits just above Undo Stop.
      stopped.items.singleOrNull()?.let { single ->
        item {
          CompactButton(
              onClick = { on.pickEndTime(stopped, single) },
              colors = neutralColors(),
              label = { Text(stringResource(R.string.change_end_time)) },
          )
        }
      }
    }
    if (state.waiting > 0) {
      item { StatusChip(pluralStringResource(R.plurals.changes_waiting, state.waiting, state.waiting)) }
    }
    state.asOf?.let { asOf ->
      item {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
          Centered(stringResource(R.string.as_of, texts.dayTime(asOf, frame.now)), style = MaterialTheme.typography.labelSmall, color = WristColors.muted)
          Centered(stringResource(R.string.open_phone_to_start), style = MaterialTheme.typography.labelSmall, color = WristColors.muted, maxLines = 3)
        }
      }
    }
    if (state.severalCompanies && state.activeCompanyName.isNotEmpty() && state.starts.isNotEmpty()) {
      item {
        Centered(
            stringResource(R.string.starts_in, state.activeCompanyName),
            modifier = Modifier.semantics { heading() },
            style = MaterialTheme.typography.labelMedium,
            maxLines = 1,
        )
      }
    }
    // Nothing stopped: the first start sits above the edge, the rest under the crown.
    startRows(state, on, edgeAfterFirst = stopped == null)
    if (stopped == null && state.starts.isEmpty()) edgeRoom()
  }
}

private fun TransformingLazyColumnScope.startRows(state: WristState.Ready, on: WristCallbacks, edgeAfterFirst: Boolean) {
  val rows = state.starts
  for (i in rows.indices) {
    if (edgeAfterFirst && i == 1) edgeRoom()
    item { StartRowButton(rows[i], state, on) }
  }
  if (edgeAfterFirst && rows.size == 1) edgeRoom()
}

@Composable
private fun StartRowButton(row: StartRow, state: WristState.Ready, on: WristCallbacks) {
  when (row) {
      is StartRow.Plain -> TaskButton(row.recent, state, onClick = { on.start(row.recent) }, cue = "▶")
      is StartRow.Booked -> TaskButton(row.recent, state, onClick = { on.booked(row.recent, null) }, cue = "▶", booked = true)
      is StartRow.ResumeLast ->
          if (row.startable) TaskButton(row.recent, state, onClick = { on.start(row.recent) }, cue = "▶") else PhoneRow(row.recent, state, on)
      is StartRow.NeedsPhone -> PhoneRow(row.recent, state, on)
  }
}

/** The stamped card: the frozen time, the task, the span, where the time is (Change end time follows, under the crown). */
@Composable
private fun StoppedCard(stopped: StoppedView, state: WristState.Ready, texts: Texts, on: WristCallbacks) {
  Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth().testTag("stopped")) {
    Ninja(Look.STAMPED, 20.dp)
    if (stopped.items.size == 1) {
      val item = stopped.items.single()
      Text(Durations.clock(item.seconds), style = ClockStyle.copy(color = WristColors.frozen, fontSize = 26.sp), maxLines = 1)
      Centered(item.title.ifEmpty { state.words["timer_running"] }, style = MaterialTheme.typography.labelMedium, maxLines = 1)
      Centered(
          texts.span(item.runningSince, item.stopAt).substringBefore(" ("),
          style = MaterialTheme.typography.labelSmall,
          color = WristColors.muted,
          maxLines = 1,
      )
      Spacer(Modifier.height(2.dp))
      StatusChip(texts.where(stopped.where))
    } else {
      Centered(
          stringResource(if (stopped.items.size == 2) R.string.both_stopped else R.string.all_stopped),
          style = MaterialTheme.typography.titleSmall,
      )
      for (item in stopped.items) {
        Centered(
            "${item.title.ifEmpty { state.words["timer_running"] }} · ${Durations.short(item.seconds, false)}",
            style = MaterialTheme.typography.labelSmall,
            color = WristColors.muted,
        )
      }
      Spacer(Modifier.height(4.dp))
      StatusChip(texts.where(stopped.where))
    }
  }
}

/** Still on it?: amber; Stopped at… and Keep going as chips, Stop now on the edge. */
@Composable
fun StillOnItScreen(frame: Frame, state: WristState.Ready, timer: TimerView, on: WristCallbacks) {
  val context = LocalContext.current
  val texts = remember(state.words) { Texts(context, state.words) }
  val bills = Durations.short(timer.sessionSeconds(frame.now), false)
  EdgeScreen(
      edge =
          Edge(
              state.words["timer_stop_now"],
              { on.stop(timer) },
              stop = true,
              description = stringResource(R.string.stop_now_bills, bills),
          ),
  ) {
    item { Header(Look.WARY, state.words["timer_still_on_it"], animate = false, color = WristColors.amber) }
    item {
      Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Text(Durations.clock(timer.sessionSeconds(frame.now)), style = ClockStyle.copy(color = WristColors.amber, fontSize = 34.sp), maxLines = 1)
        Centered(texts.since(timer.runningSince, frame.now), style = MaterialTheme.typography.labelSmall, color = WristColors.muted, maxLines = 1)
      }
    }
    item {
      // Side by side, so both sit above Stop now.
      Row(horizontalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.fillMaxWidth(0.9f)) {
        CompactButton(
            onClick = { on.pickStopTime(timer) },
            modifier = Modifier.weight(1f),
            colors = neutralColors(),
            contentPadding = PaddingValues(horizontal = 6.dp),
            label = { Text(stringResource(R.string.stopped_at), maxLines = 1, style = MaterialTheme.typography.labelSmall) },
        )
        CompactButton(
            onClick = { on.keepGoing(timer) },
            modifier = Modifier.weight(1f),
            colors = neutralColors(),
            contentPadding = PaddingValues(horizontal = 6.dp),
            label = { Text(state.words["timer_keep_going"], maxLines = 1, style = MaterialTheme.typography.labelSmall) },
        )
      }
    }
    edgeRoom()
  }
}

/**
 * Always-On (ambient): minutes only ("1h 24m", never "1:24"), outlined
 * numerals and no fills, no names, the still ninja dimmed, shifted a little
 * each minute where the screen needs burn-in protection.
 */
@Composable
fun AmbientScreen(frame: Frame) {
  val context = LocalContext.current
  val state = frame.state as? WristState.Ready
  val shift = if (frame.burnIn) ((frame.now / 60_000) % 5 - 2).toInt() * 2 else 0
  Column(
      modifier = Modifier.fillMaxSize().offset(x = shift.dp, y = shift.dp).testTag("ambient"),
      horizontalAlignment = Alignment.CenterHorizontally,
      verticalArrangement = Arrangement.Center,
  ) {
    Ninja(Look.AWAKE, 24.dp, animate = false, dim = true)
    Spacer(Modifier.height(6.dp))
    val timer = state?.running?.firstOrNull()
    if (timer != null && state != null) {
      Text(
          Durations.short(timer.sessionSeconds(frame.now), withSeconds = false),
          style = TextStyle(fontSize = 38.sp, fontWeight = FontWeight.Light, drawStyle = Stroke(width = 2f), color = WristColors.muted),
      )
      Text(
          Texts(context, state.words).since(timer.runningSince, frame.now),
          style = MaterialTheme.typography.labelSmall,
          color = WristColors.muted,
      )
      if (state.running.size > 1) {
        Text(state.words.fill("timer_running_count", "count" to "${state.running.size}"), style = MaterialTheme.typography.labelSmall, color = WristColors.muted)
      }
    } else {
      Text(stringResource(R.string.nothing_running), style = MaterialTheme.typography.labelMedium, color = WristColors.muted)
    }
  }
}
