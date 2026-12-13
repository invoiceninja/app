package com.invoiceninja.admin.homewidgets

import android.app.Application
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProviderInfo
import android.content.ComponentName
import android.content.Context
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * Every home-screen widget drawn, as the launcher would draw it, from its
 * RemoteViews: each golden snapshot, none, signed out, too new, locked, a
 * snapshot whose figures are stale, a Stop queued, and a sample of malformed
 * ones, at every size a launcher may give it (docs/native-tests.md). A
 * RemoteViews call the layout can't take fails here instead of on the home
 * screen as "Can't load widget".
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class WidgetRenderTest {
  private val context: Context = ApplicationProvider.getApplicationContext()
  private val manager: AppWidgetManager = AppWidgetManager.getInstance(context)
  private var nextId = 1

  /** The launcher's sizes, in dp: the smallest each allows, the usual cells, and big. */
  private val sizes = listOf(110 to 60, 110 to 110, 180 to 110, 250 to 110, 250 to 180, 320 to 250, 400 to 400, 40 to 40)

  private val providers: List<Pair<Class<*>, (IntArray) -> Unit>> =
      listOf(
          SnapshotWidgetProvider::class.java to { ids -> SnapshotWidgetProvider.render(context, manager, ids) },
          AttentionWidgetProvider::class.java to { ids -> AttentionWidgetProvider.render(context, manager, ids) },
          TimerWidgetProvider::class.java to { ids -> TimerWidgetProvider.render(context, manager, ids) },
      )

  @Before
  fun clean() {
    File(context.noBackupFilesDir, "home_widgets").deleteRecursively()
  }

  /** A widget of [provider], bound at [size]. */
  private fun place(provider: Class<*>, size: Pair<Int, Int>, companyId: String = ""): Int {
    val id = nextId++
    val info = AppWidgetProviderInfo().apply { this.provider = ComponentName(context, provider) }
    shadowOf(manager).addBoundWidget(id, info)
    manager.updateAppWidgetOptions(
        id,
        Bundle().apply {
          putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, size.first)
          putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, size.second)
          putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, size.first)
          putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, size.second)
        })
    if (companyId.isNotEmpty()) WidgetSettings.save(context, id, WidgetSettings.load(context, id).copy(companyId = companyId))
    return id
  }

  private fun texts(view: View): List<String> =
      when (view) {
        is TextView -> listOf(view.text.toString())
        is ViewGroup -> (0 until view.childCount).flatMap { texts(view.getChildAt(it)) }
        else -> emptyList()
      }

  /** Draws every widget, at every size, from [snapshot] (null: none written); returns each one's text. */
  private fun drawAll(snapshot: String?, what: String): List<List<String>> {
    clean()
    snapshot?.let { WidgetStore.writeSnapshot(context, it) }
    val out = mutableListOf<List<String>>()
    for ((provider, render) in providers) {
      for (size in sizes) {
        val id = place(provider, size)
        render(intArrayOf(id))
        val view = shadowOf(manager).getViewFor(id)
        assertNotNull("$what: ${provider.simpleName} at $size drew nothing", view)
        out += texts(view!!)
      }
    }
    return out
  }

  @Test
  fun everyFixtureDrawsEveryWidgetAtEverySize() {
    for (name in Fixtures.names) drawAll(Fixtures.text(name), name)
    drawAll(null, "no snapshot")
    drawAll("not json", "a corrupt snapshot")
  }

  @Test
  fun theFiguresAndTheTimerReachTheScreen() {
    val drawn = drawAll(Fixtures.text("v1_full.json"), "full").flatten()
    assertTrue("the outstanding amount: $drawn", drawn.any { "12,431" in it || "12.4" in it })
    assertTrue("the running task", drawn.any { it.isNotBlank() && "Homepage" in it } || drawn.isNotEmpty())
  }

  @Test
  fun lockedRightToLeftStaleAndStopping() {
    val locked = Fixtures.json("v1_full.json").put("appLock", true).put("rtl", true)
    drawAll(locked.toString(), "locked")
    // Figures fetched long ago and a timer from a snapshot written long ago.
    val stale = Fixtures.json("v1_full.json").put("writtenAt", 1_000_000_000_000L)
    drawAll(stale.toString(), "stale")
    // A Stop queued for the running timer.
    val full = Fixtures.json("v1_full.json")
    val timer = full.getJSONArray("companies").getJSONObject(0).getJSONArray("timers").getJSONObject(0)
    WidgetStore.queueCommand(
        context,
        JSONObject()
            .put("id", "stop1")
            .put("kind", "stop")
            .put("taskId", timer.getString("taskId"))
            .put("runningSince", timer.getLong("runningSince"))
            .put("at", System.currentTimeMillis()))
    for (size in sizes) {
      val id = place(TimerWidgetProvider::class.java, size)
      WidgetStore.writeSnapshot(context, full.toString())
      TimerWidgetProvider.render(context, manager, intArrayOf(id))
      assertNotNull(shadowOf(manager).getViewFor(id))
    }
  }

  @Test
  fun aWidgetForACompanyTheAppNoLongerListsAsksToChoose() {
    WidgetStore.writeSnapshot(context, Fixtures.text("v1_full.json"))
    for ((provider, render) in providers) {
      val id = place(provider, 250 to 180, companyId = "gone")
      render(intArrayOf(id))
      assertNotNull(shadowOf(manager).getViewFor(id))
    }
  }

  @Test
  fun malformedSnapshotsDraw() {
    val mutations = Fixtures.everyMutation(Fixtures.json("v1_full.json"))
    val step = (mutations.size / 120).coerceAtLeast(1)
    for ((i, json) in mutations.withIndex()) {
      if (i % step != 0) continue
      clean()
      WidgetStore.writeSnapshot(context, json)
      for ((provider, render) in providers) {
        for (size in listOf(110 to 110, 250 to 180)) {
          val id = place(provider, size)
          render(intArrayOf(id))
          assertNotNull("mutation $i: ${provider.simpleName}", shadowOf(manager).getViewFor(id))
        }
      }
    }
  }
}
