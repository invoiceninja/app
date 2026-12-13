package com.invoiceninja.admin.wear.tile

import android.content.Context
import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.DeviceParametersBuilders.DeviceParameters
import androidx.wear.protolayout.DimensionBuilders
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.protolayout.LayoutElementBuilders.LayoutElement
import androidx.wear.protolayout.ModifiersBuilders
import androidx.wear.protolayout.TypeBuilders
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicInstant
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicInt32
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicString
import androidx.wear.protolayout.material3.ButtonColors
import androidx.wear.protolayout.material3.ButtonDefaults
import androidx.wear.protolayout.material3.MaterialScope
import androidx.wear.protolayout.material3.Typography
import androidx.wear.protolayout.material3.button
import androidx.wear.protolayout.material3.materialScope
import androidx.wear.protolayout.material3.primaryLayout
import androidx.wear.protolayout.material3.text
import androidx.wear.protolayout.material3.textEdgeButton
import androidx.wear.protolayout.modifiers.clickable
import androidx.wear.protolayout.types.LayoutColor
import androidx.wear.protolayout.types.LayoutString
import com.invoiceninja.admin.wear.MainActivity
import com.invoiceninja.admin.wear.R
import com.invoiceninja.admin.wear.contract.Durations
import com.invoiceninja.admin.wear.model.StartRow
import com.invoiceninja.admin.wear.model.TimerView
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.ui.NinjaPainter.Look
import com.invoiceninja.admin.wear.ui.Texts
import java.time.Instant

/**
 * The tile (DESIGN § the Wear tile): opened on purpose and never in
 * ambient, so it follows the app's names rule (names unless App Lock).
 * Running: the session as a dynamic expression (no refresh to count),
 * "⇄ Switch in the app", Stop on the edge; idle: two one-tap starts, More
 * tasks; Still on it?: amber, Keep going, Stop now; several: the newest
 * clock and "+1 more · 12m", Open timers. Its taps are queued commands
 * ([TileClicks]); Undo after a Stop takes taps only from 800 ms.
 */
class TimerTile(private val context: Context) {
  companion object {
    const val NINJA_AWAKE = "ninja_awake"
    const val NINJA_DOZE = "ninja_doze"
    const val NINJA_WARY = "ninja_wary"
    const val NINJA_STAMPED = "ninja_stamped"

    fun imageId(look: Look): String =
        when (look) {
          Look.AWAKE -> NINJA_AWAKE
          Look.DOZE -> NINJA_DOZE
          Look.WARY -> NINJA_WARY
          Look.STAMPED -> NINJA_STAMPED
        }

    private const val BLUE = 0xFF7AB4E8.toInt()
    private const val AMBER = 0xFFF0A63A.toInt()
    private const val MUTED = 0xFFB8BCC4.toInt()
    private const val STOP = 0xFFF2B8B5.toInt()
    private const val ON_STOP = 0xFF601410.toInt()
  }

  fun layout(device: DeviceParameters, state: WristState, now: Long): LayoutElement =
      materialScope(context, device) {
        when (state) {
          is WristState.Ready -> {
            val asking = state.stillOnIt(now)
            when {
              asking != null -> stillOnIt(state, asking, now)
              state.running.size == 1 -> running(state, state.running.single(), now)
              state.running.size > 1 -> several(state, now)
              else -> idle(state, now)
            }
          }
          else -> message(context.getString(R.string.looking_body))
        }
      }

  private fun MaterialScope.running(state: WristState.Ready, timer: TimerView, now: Long): LayoutElement {
    val texts = Texts(context, state.words)
    val firstSeconds = timer.wristStart?.let { now - it.at in 0 until com.invoiceninja.admin.wear.model.NextChange.WRONG_TASK_MS } == true
    return primaryLayout(
        titleSlot = { header(Look.AWAKE, texts.today(state.todaySeconds)) },
        mainSlot = {
          column(
              clock(timer.runningSince, now, BLUE),
              line(timer.title.ifEmpty { state.words["timer_running"] }, Typography.TITLE_MEDIUM, 0xFFFFFFFF.toInt(), 2),
              line(timer.subtitle(state.multiCompany), Typography.BODY_SMALL, MUTED, 1),
              line(context.getString(R.string.switch_hint).replace(": turn the crown", " in the app"), Typography.LABEL_SMALL, MUTED, 1),
          )
        },
        bottomSlot = {
          if (firstSeconds) {
            edge(context.getString(R.string.cancel), TileClicks.cancel(timer, now), stop = true)
          } else if (timer.canStop) {
            edge(state.words["stop"], TileClicks.stop(timer, now), stop = true)
          } else {
            edge(context.getString(R.string.open_on_phone), null, stop = false)
          }
        },
    )
  }

  private fun MaterialScope.several(state: WristState.Ready, now: Long): LayoutElement {
    val newest = state.running.first()
    val others = state.running.drop(1)
    val more = others.maxOf { it.sessionSeconds(now) }
    return primaryLayout(
        titleSlot = { header(Look.AWAKE, context.getString(R.string.timers_count, state.running.size)) },
        mainSlot = {
          column(
              clock(newest.runningSince, now, BLUE),
              line(context.getString(R.string.plus_more, others.size, Durations.short(more, false)), Typography.BODY_SMALL, MUTED, 1),
          )
        },
        bottomSlot = { edge(context.getString(R.string.open_timers), null, stop = false) },
    )
  }

  private fun MaterialScope.stillOnIt(state: WristState.Ready, timer: TimerView, now: Long): LayoutElement {
    val texts = Texts(context, state.words)
    return primaryLayout(
        titleSlot = { header(Look.WARY, state.words["timer_still_on_it"], AMBER) },
        mainSlot = {
          column(
              clock(timer.runningSince, now, AMBER),
              line(texts.since(timer.runningSince, now), Typography.BODY_SMALL, MUTED, 1),
              button(
                  onClick = TileClicks.keepGoing(timer, now),
                  labelContent = { text(LayoutString(state.words["timer_keep_going"])) },
                  width = DimensionBuilders.expand(),
                  colors = with(ButtonDefaults) { filledTonalButtonColors() },
              ),
          )
        },
        bottomSlot = { edge(state.words["timer_stop_now"], TileClicks.stop(timer, now), stop = true) },
    )
  }

  private fun MaterialScope.idle(state: WristState.Ready, now: Long): LayoutElement {
    val stopped = state.stopped
    val rows = state.starts.take(if (stopped != null) 1 else 2)
    val contents = mutableListOf<LayoutElement>()
    if (stopped != null) {
      val armed = now >= stopped.undoArmedAt
      contents +=
          button(
              onClick = if (armed) TileClicks.undo(stopped, now) else TileClicks.refresh(now),
              labelContent = { text(LayoutString(state.words["timer_undo_stop"])) },
              secondaryLabelContent = {
                text(
                    LayoutString(
                        context.getString(
                            R.string.stopped_duration,
                            Durations.short(stopped.items.sumOf { it.seconds }, false),
                        ),
                    ),
                )
              },
              width = DimensionBuilders.expand(),
              colors = with(ButtonDefaults) { filledTonalButtonColors() },
          )
    }
    for (row in rows) {
      val title =
          when (row) {
            is StartRow.ResumeLast -> context.getString(R.string.resume_last_task)
            else -> row.recent.title
          }
      val secondary =
          when (row) {
            is StartRow.Booked ->
                row.recent.booking?.let {
                  val texts = Texts(context, state.words)
                  state.words.fill("booked_from_to", "start" to texts.time(it.start), "end" to texts.time(it.end))
                }.orEmpty()
            is StartRow.ResumeLast ->
                context.getString(
                    R.string.company_stopped,
                    row.companyName,
                    row.recent.lastWorked?.let { Texts(context, state.words).dayTime(it, now) }.orEmpty(),
                )
            else -> row.recent.client
          }
      val onClick =
          when (row) {
            is StartRow.Plain -> TileClicks.start(row.recent, now)
            is StartRow.ResumeLast -> if (row.startable) TileClicks.start(row.recent, now) else openApp()
            else -> openApp()
          }
      contents +=
          button(
              onClick = onClick,
              labelContent = { text(LayoutString(title), maxLines = 2) },
              secondaryLabelContent =
                  if (secondary.isNotEmpty()) {
                    { text(LayoutString(secondary)) }
                  } else {
                    null
                  },
              width = DimensionBuilders.expand(),
              colors = with(ButtonDefaults) { filledTonalButtonColors() },
          )
    }
    if (contents.isEmpty()) {
      contents += line(context.getString(R.string.open_phone_to_start), Typography.BODY_SMALL, MUTED, 3)
    }
    return primaryLayout(
        titleSlot = {
          header(
              if (stopped != null) Look.STAMPED else Look.DOZE,
              state.words["today"] + " " + Durations.short(state.todaySeconds),
          )
        },
        mainSlot = { column(*contents.toTypedArray()) },
        bottomSlot = { edge(context.getString(R.string.more_tasks), null, stop = false) },
    )
  }

  private fun MaterialScope.message(body: String): LayoutElement =
      primaryLayout(
          titleSlot = { header(Look.DOZE, context.getString(R.string.app_name)) },
          mainSlot = { line(body, Typography.BODY_MEDIUM, 0xFFFFFFFF.toInt(), 4) },
          bottomSlot = { edge(context.getString(R.string.open_on_phone), null, stop = false) },
      )

  // ---- Pieces ----

  private fun MaterialScope.header(look: Look, label: String, color: Int = 0xFFFFFFFF.toInt()): LayoutElement =
      LayoutElementBuilders.Row.Builder()
          .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
          .addContent(
              LayoutElementBuilders.Image.Builder()
                  .setResourceId(imageId(look))
                  .setWidth(DimensionBuilders.dp(18f))
                  .setHeight(DimensionBuilders.dp(18f))
                  .build(),
          )
          .addContent(LayoutElementBuilders.Spacer.Builder().setWidth(DimensionBuilders.dp(4f)).build())
          .addContent(text(LayoutString(label), typography = Typography.LABEL_MEDIUM, color = LayoutColor(color), maxLines = 1))
          .build()

  /** The session, counted by the renderer from [since]: no tile refresh to tick it. */
  private fun MaterialScope.clock(since: Long, now: Long, color: Int): LayoutElement {
    val duration =
        DynamicInstant.withSecondsPrecision(Instant.ofEpochMilli(since))
            .durationUntil(DynamicInstant.platformTimeWithSecondsPrecision())
    val two = DynamicInt32.IntFormatter.Builder().setMinIntegerDigits(2).build()
    val dynamic =
        duration.toIntHours().format()
            .concat(DynamicString.constant(":"))
            .concat(duration.minutesPart.format(two))
            .concat(DynamicString.constant(":"))
            .concat(duration.secondsPart.format(two))
    val static = Durations.clock(((now - since) / 1000).coerceAtLeast(0))
    return text(
        LayoutString(static, dynamic, TypeBuilders.StringLayoutConstraint.Builder("00:00:00").build()),
        typography = Typography.NUMERAL_MEDIUM,
        color = LayoutColor(color),
        maxLines = 1,
    )
  }

  private fun MaterialScope.line(value: String, typography: Int, color: Int, maxLines: Int): LayoutElement =
      text(LayoutString(value), typography = typography, color = LayoutColor(color), maxLines = maxLines)

  private fun column(vararg items: LayoutElement): LayoutElement =
      LayoutElementBuilders.Column.Builder()
          .setWidth(DimensionBuilders.expand())
          .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
          .apply { items.forEach { addContent(it) } }
          .build()

  private fun MaterialScope.edge(label: String, onClick: ModifiersBuilders.Clickable?, stop: Boolean): LayoutElement =
      textEdgeButton(
          onClick = onClick ?: openApp(),
          colors =
              if (stop) {
                ButtonColors(LayoutColor(STOP), LayoutColor(ON_STOP), LayoutColor(ON_STOP), LayoutColor(ON_STOP))
              } else {
                with(ButtonDefaults) { filledTonalButtonColors() }
              },
          labelContent = { text(LayoutString(label)) },
      )

  fun openApp(): ModifiersBuilders.Clickable =
      clickable(
          ActionBuilders.LaunchAction.Builder()
              .setAndroidActivity(
                  ActionBuilders.AndroidActivity.Builder()
                      .setPackageName(context.packageName)
                      .setClassName(MainActivity::class.java.name)
                      .build(),
              )
              .build(),
          "open",
      )
}
