package com.invoiceninja.admin.homewidgets

import android.app.Application
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProviderInfo
import android.content.ComponentName
import android.content.Context
import android.os.Bundle
import android.util.SizeF
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.RemoteViews
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import com.invoiceninja.admin.R
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The widgets laid out for the size they really have, with the device's own
 * text drawing: no amount is ever cut, whatever the size or the user's text
 * size; portrait and landscape each get a layout; and on the lock screen
 * neither money nor a client's name shows
 * (docs/home-screen-widgets.md § Platform notes).
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class WidgetSizesTest {
  private val context: Context = ApplicationProvider.getApplicationContext()
  private val manager: AppWidgetManager = AppWidgetManager.getInstance(context)
  private val density
    get() = context.resources.displayMetrics.density

  private val widths = listOf(110, 180, 250, 374)
  private val heights = listOf(40, 60, 94, 110, 204, 320)
  private val scales = listOf(1f, 1.5f, 2f)

  private val amounts =
      listOf(
          R.id.hero, R.id.line_amount, R.id.period_amount, R.id.outstanding_amount, //
          R.id.row1_amount, R.id.row2_amount, R.id.row3_amount, R.id.row4_amount, R.id.row5_amount,
      )

  @Before
  fun clean() {
    File(context.noBackupFilesDir, "home_widgets").deleteRecursively()
    RuntimeEnvironment.setFontScale(1f)
  }

  private fun snapshot(edit: JSONObject.() -> Unit = {}): WidgetSnapshot {
    val json = Fixtures.json("v1_full.json")
    // The fixture's words are their keys, longer than any real ones.
    json.getJSONObject("strings").apply {
      put("outstanding", "Outstanding")
      put("unpaid_count_label", ":count unpaid")
      put("past_due_count_label", ":count past due")
      put("past_due", "Past Due")
      put("days_late_count_plural", ":count days late")
      put("updated", "Updated")
      put("widget_tap_to_refresh", "Tap to refresh")
      put("widget_running_count", "+:count running")
    }
    WidgetStore.writeSnapshot(context, json.apply(edit).toString())
    return WidgetStore.readSnapshot(context)!!
  }

  /** [views] as the launcher shows them, [width] by [height] dp. */
  private fun show(views: RemoteViews, width: Int, height: Int): View {
    val parent = FrameLayout(context)
    val view = views.apply(context, parent)
    parent.addView(view, FrameLayout.LayoutParams(-1, -1))
    fun exactly(dp: Int) = View.MeasureSpec.makeMeasureSpec((dp * density).toInt(), View.MeasureSpec.EXACTLY)
    parent.measure(exactly(width), exactly(height))
    parent.layout(0, 0, parent.measuredWidth, parent.measuredHeight)
    return parent
  }

  private fun shown(view: View): List<TextView> =
      when {
        view.visibility != View.VISIBLE -> emptyList()
        view is TextView -> listOf(view)
        view is ViewGroup -> (0 until view.childCount).flatMap { shown(view.getChildAt(it)) }
        else -> emptyList()
      }

  private fun words(view: View) = shown(view).joinToString(" | ") { it.text }

  /** Whether all of [v]'s text is drawn: not ended in "…", nor wider than its room. */
  private fun whole(v: TextView): Boolean {
    val layout = v.layout ?: return false
    val room = v.width - v.compoundPaddingLeft - v.compoundPaddingRight
    return (0 until layout.lineCount).all { layout.getEllipsisCount(it) == 0 } &&
        layout.lineCount <= 1 &&
        layout.getLineWidth(0) <= room + 1
  }

  private fun everySize(check: (Int, Int, String) -> Unit) {
    for (scale in scales) {
      RuntimeEnvironment.setFontScale(scale)
      for (w in widths) for (h in heights) check(w, h, "${w}x$h at ${scale}x text")
    }
  }

  @Test
  fun anAmountIsNeverCut() {
    val s = snapshot()
    everySize { w, h, at ->
      for ((name, views) in
          listOf(
              "snapshot" to SnapshotWidgetProvider.draw(context, s, WidgetSettings(), 1, w, h),
              "payments" to
                  SnapshotWidgetProvider.draw(
                      context, s, WidgetSettings(figure = WidgetSettings.FIGURE_PAYMENTS), 1, w, h),
              "attention" to AttentionWidgetProvider.draw(context, s, WidgetSettings(), 1, w, h),
          )) {
        val view = show(views, w, h)
        for (v in shown(view).filter { it.id in amounts }) {
          assertTrue("$name $at cut \"${v.text}\": ${words(view)}", whole(v))
        }
      }
    }
  }

  @Test
  fun theSnapshotAlwaysShowsItsFigure() {
    val s = snapshot()
    everySize { w, h, at ->
      val view = show(SnapshotWidgetProvider.draw(context, s, WidgetSettings(), 1, w, h), w, h)
      val figure = shown(view).single { it.id == R.id.hero || it.id == R.id.line_amount }
      assertTrue("$at: ${words(view)}", "12" in figure.text)
    }
  }

  /** The Business snapshot at 1.5x text on a phone in portrait read "Outstanding $1…". */
  @Test
  fun largeTextOnATallWidgetKeepsTheWholeLayout() {
    RuntimeEnvironment.setFontScale(1.5f)
    val view = show(SnapshotWidgetProvider.draw(context, snapshot(), WidgetSettings(), 1, 180, 204), 180, 204)
    assertEquals(View.GONE, view.findViewById<View>(R.id.line).visibility)
    assertEquals(View.VISIBLE, view.findViewById<View>(R.id.hero).visibility)
  }

  /** At 1.5x text it read "Outstanding · i…", and at 2x "Updated 11:0…". */
  @Test
  fun theLabelAndTheTimeAreWholeAtLargeText() {
    val s =
        snapshot {
          put("writtenAt", System.currentTimeMillis())
          getJSONObject("strings").put("widget_in_currency", "in :currency")
          getJSONArray("companies").getJSONObject(0).getJSONObject("figures")
              .put("inCurrency", "USD")
              .put("fetchedAt", System.currentTimeMillis())
        }
    everySize { w, h, at ->
      if (w < 180) return@everySize
      val view = show(SnapshotWidgetProvider.draw(context, s, WidgetSettings(), 1, w, h), w, h)
      for (v in shown(view).filter { it.id == R.id.label || it.id == R.id.footer }) {
        assertTrue("$at cut \"${v.text}\": ${words(view)}", whole(v))
      }
    }
    RuntimeEnvironment.setFontScale(1f)
    val usual = show(SnapshotWidgetProvider.draw(context, s, WidgetSettings(), 1, 180, 204), 180, 204)
    assertEquals("Outstanding · in USD", usual.findViewById<TextView>(R.id.label).text.toString())
  }

  @Test
  fun thePastDueCountIsWholeOnAUsualWidget() {
    val view = show(SnapshotWidgetProvider.draw(context, snapshot(), WidgetSettings(), 1, 180, 204), 180, 204)
    val late = shown(view).filter { HomeWidgets.PAST_DUE_GLYPH.trim() in it.text }
    assertEquals(words(view), 1, late.size)
    assertTrue(words(view), whole(late.single()))
  }

  @Test
  fun aTallerNeedsAttentionShowsMoreInvoices() {
    val s = snapshot()
    fun rows(h: Int): Int {
      val view = show(AttentionWidgetProvider.draw(context, s, WidgetSettings(), 1, 374, h), 374, h)
      return listOf(R.id.row1, R.id.row2, R.id.row3).count { view.findViewById<View>(it).visibility == View.VISIBLE }
    }
    assertEquals(1, rows(110))
    assertTrue(rows(204) >= 2)
  }

  private fun place(provider: Class<*>, options: Bundle): Int {
    val id = 40
    shadowOf(manager)
        .addBoundWidget(id, AppWidgetProviderInfo().apply { this.provider = ComponentName(context, provider) })
    manager.updateAppWidgetOptions(id, options)
    return id
  }

  private fun drawnSizes(id: Int): List<Pair<Int, Int>> {
    val drawn = mutableListOf<Pair<Int, Int>>()
    val snapshot = snapshot()
    BaseWidgetProvider.layouts(context, manager, id) { w, h ->
      drawn += w to h
      SnapshotWidgetProvider.draw(context, snapshot, WidgetSettings(), id, w, h)
    }
    return drawn
  }

  @Test
  fun portraitAndLandscapeEachGetTheirLayout() {
    val portrait = SizeF(180f, 204f)
    val landscape = SizeF(320f, 94f)
    val id =
        place(
            SnapshotWidgetProvider::class.java,
            Bundle().apply {
              putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 180)
              putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 94)
              putParcelableArrayList(
                  AppWidgetManager.OPTION_APPWIDGET_SIZES,
                  arrayListOf(portrait, landscape, portrait, SizeF(0f, 0f)),
              )
            },
        )
    assertEquals(listOf(180 to 204, 320 to 94), drawnSizes(id))
    SnapshotWidgetProvider.render(context, manager, intArrayOf(id))
    assertNotNull(shadowOf(manager).getViewFor(id))
  }

  @Test
  fun aLauncherThatListsNoSizesGetsOneThatFitsBothWays() {
    val id =
        place(
            SnapshotWidgetProvider::class.java,
            Bundle().apply {
              putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 180)
              putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 94)
              putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 204)
            },
        )
    assertEquals(listOf(180 to 94), drawnSizes(id))
  }

  @Test
  fun theLockScreenSaysSoInTheOptions() {
    val home = place(SnapshotWidgetProvider::class.java, Bundle())
    assertFalse(BaseWidgetProvider.onLockScreen(manager, home))
    val locked =
        place(
            SnapshotWidgetProvider::class.java,
            Bundle().apply {
              putInt(
                  AppWidgetManager.OPTION_APPWIDGET_HOST_CATEGORY,
                  AppWidgetProviderInfo.WIDGET_CATEGORY_KEYGUARD,
              )
            },
        )
    assertTrue(BaseWidgetProvider.onLockScreen(manager, locked))
  }

  /** Every amount and client name the fixture's snapshot could put on a widget. */
  private fun secrets(s: WidgetSnapshot): Pair<List<String>, List<String>> {
    val c = s.companies.first()
    val f = c.figures!!
    val rows = f.attention!!.let { it.pastDue + it.dueSoon + listOfNotNull(it.nextDue) }
    val money =
        listOfNotNull(f.outstanding?.amount, f.outstanding?.pastDueAmount) +
            rows.map { it.amount } +
            f.periods.values.flatMap { p -> listOfNotNull(p.payments, p.invoices, p.expenses).map { it.amount } }
    val names = rows.map { it.client } + c.timers.flatMap { listOf(it.client, it.description) } + c.recentTasks.map { it.description }
    return money.flatMap { listOf(it.text, it.compact) }.filter { it.isNotBlank() } to names.filter { it.isNotBlank() }
  }

  @Test
  fun theLockScreenShowsNoMoneyAndNoNames() {
    val s = snapshot()
    val (money, names) = secrets(s)
    assertTrue(money.isNotEmpty() && names.isNotEmpty())
    for (idle in listOf(false, true)) {
      val shown = if (idle) snapshot { getJSONArray("companies").getJSONObject(0).put("timers", org.json.JSONArray()) } else s
      for (h in heights) {
        val said =
            listOf(
                    SnapshotWidgetProvider.draw(context, shown, WidgetSettings(), 1, 374, h, lockScreen = true),
                    AttentionWidgetProvider.draw(context, shown, WidgetSettings(), 1, 374, h, lockScreen = true),
                    TimerWidgetProvider.draw(context, shown, WidgetSettings(), 1, 374, h, lockScreen = true),
                )
                .joinToString(" | ") { v -> show(v, 374, h).let { words(it) + descriptions(it) } }
        for (secret in money + names) assertFalse("$secret at $h: $said", secret in said)
      }
    }
  }

  private fun descriptions(view: View): String =
      (view.contentDescription ?: "").toString() +
          if (view is ViewGroup) (0 until view.childCount).joinToString("") { descriptions(view.getChildAt(it)) } else ""

  @Test
  fun hideAmountsOffShowsThemOnTheLockScreenToo() {
    val s = snapshot()
    val off = WidgetSettings(hideAmounts = WidgetSettings.HIDE_OFF)
    val said = words(show(AttentionWidgetProvider.draw(context, s, off, 1, 374, 204, lockScreen = true), 374, 204))
    assertTrue(said, s.companies.first().figures!!.attention!!.pastDue.first().client in said)
    assertFalse(said, BaseWidgetProvider.MASK in said)
  }

  @Test
  fun aTimersClockAndTotalsAreNeverCutOrBroken() {
    val now = System.currentTimeMillis()
    for (client in listOf("Acme", "")) {
      val s =
          snapshot {
            put("writtenAt", now)
            getJSONObject("strings").put("task", "Task").put("today", "Today")
            val company = getJSONArray("companies").getJSONObject(0)
            val first = company.getJSONArray("timers").getJSONObject(0)
            first.put("runningSince", now - 5_000_000).put("priorSeconds", 36_000).put("client", client)
            company.put("timers", org.json.JSONArray().put(first)).put("runningCount", 1)
            company.put("today", JSONObject().put("date", java.time.LocalDate.now().toString()).put("doneSeconds", 6_853))
          }
      everySize { w, h, at ->
        val view = show(TimerWidgetProvider.draw(context, s, WidgetSettings(), 1, w, h), w, h)
        val bottom = view.height
        for (id in listOf(R.id.timer1_clock, R.id.timer1_task, R.id.timer1_today)) {
          val clock = shown(view).firstOrNull { it.id == id } ?: continue
          assertTrue("$at cut or broke ${clock.text}", whole(clock))
          val spot = android.graphics.Rect(0, 0, clock.width, clock.height)
          (view as ViewGroup).offsetDescendantRectToMyCoords(clock, spot)
          assertTrue("$at ${clock.text} runs off the widget", spot.bottom <= bottom)
        }
      }
    }
  }

  @Test
  fun aOneRowTimerKeepsItsClockAndStop() {
    val now = System.currentTimeMillis()
    val s =
        snapshot {
          put("writtenAt", now)
          val timers = getJSONArray("companies").getJSONObject(0).getJSONArray("timers")
          for (i in 0 until timers.length()) timers.getJSONObject(i).put("runningSince", now - 5_000_000).put("canStop", true)
        }
    everySize { w, h, at ->
      if (h > 60) return@everySize
      val view = show(TimerWidgetProvider.draw(context, s, WidgetSettings(), 1, w, h), w, h)
      val clock = shown(view).firstOrNull { it.id == R.id.line_clock || it.id == R.id.timer1_clock }
      assertNotNull("$at has no clock: ${words(view)}", clock)
      if (clock!!.id == R.id.line_clock) assertTrue("$at cut ${clock.text}", whole(clock))
    }
    RuntimeEnvironment.setFontScale(1f)
    val view = show(TimerWidgetProvider.draw(context, s, WidgetSettings(), 1, 250, 40), 250, 40)
    assertEquals(View.VISIBLE, view.findViewById<View>(R.id.line_stop).visibility)
  }
}
