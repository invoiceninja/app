package com.invoiceninja.admin.wear.ui

import android.content.SharedPreferences
import android.view.accessibility.AccessibilityManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.navigation.NavHostController
import androidx.wear.compose.material3.AppScaffold
import androidx.wear.compose.material3.TimeText
import androidx.wear.compose.navigation.SwipeDismissableNavHost
import androidx.wear.compose.navigation.composable
import androidx.wear.compose.navigation.rememberSwipeDismissableNavController
import com.invoiceninja.admin.wear.R
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.contract.Answer
import com.invoiceninja.admin.wear.contract.RecentTask
import com.invoiceninja.admin.wear.link.RemotePhone
import com.invoiceninja.admin.wear.model.Effect
import com.invoiceninja.admin.wear.model.StartRow
import com.invoiceninja.admin.wear.model.StoppedItem
import com.invoiceninja.admin.wear.model.StoppedView
import com.invoiceninja.admin.wear.model.TimerInfo
import com.invoiceninja.admin.wear.model.TimerView
import com.invoiceninja.admin.wear.model.WristState
import kotlinx.coroutines.delay

/** Ambient mode, from the activity's AmbientLifecycleObserver. */
data class Ambient(val on: Boolean = false, val burnIn: Boolean = false, val tick: Int = 0)

private const val ROOT = "root"
private const val BOOKED = "booked"
private const val PICK = "pick"
private const val PHONE = "phone"

/** The app: one scrolling root per state, and the few screens it pushes. */
@Composable
fun WristApp(wrist: Wrist, ambient: Ambient) {
  val context = LocalContext.current
  val view = LocalView.current
  val version = remember { mutableIntStateOf(0) }
  DisposableEffect(wrist) {
    val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, _ -> version.intValue++ }
    wrist.store.listen(listener)
    onDispose { wrist.store.unlisten(listener) }
  }
  var now by remember { mutableLongStateOf(wrist.now()) }
  LaunchedEffect(ambient.on, ambient.tick) {
    now = wrist.now()
    // The session clock ticks seconds only while the screen is fully on.
    while (!ambient.on) {
      delay(1000 - now % 1000)
      now = wrist.now()
    }
  }
  val state = remember(version.intValue, now) { wrist.state(now) }
  val talkBack =
      remember { context.getSystemService(AccessibilityManager::class.java)?.isTouchExplorationEnabled == true }
  val nav = rememberSwipeDismissableNavController()
  val switchAt = remember { mutableStateOf<Long?>(null) }
  val pick = remember { mutableStateOf<PickRequest?>(null) }
  val booked = remember { mutableStateOf<Pair<RecentTask, TimerView?>?>(null) }
  val stoppedAtTitle = stringResource(R.string.stopped_at)
  val switchedAtTitle = stringResource(R.string.switched_at)
  val endTimeTitle = stringResource(R.string.change_end_time)

  val on =
      remember(wrist) {
        AppCallbacks(wrist, nav, switchAt, pick, booked, { Haptics.play(context, it, view) }, stoppedAtTitle, switchedAtTitle, endTimeTitle)
      }

  // The destinations read the frame through a State: the nav graph keeps the
  // lambdas it was first built with, so a value captured in them would stay
  // the first one (the app stuck on its first screen).
  val frame =
      rememberUpdatedState(
          Frame(
              state = state,
              now = now,
              ambient = ambient.on,
              burnIn = ambient.burnIn,
              talkBack = talkBack,
              firstRunDone = wrist.store.firstRunDone,
              switchAt = switchAt.value,
          ),
      )

  CompositionLocalProvider(LocalClock provides wrist::now) {
  WristTheme {
    AppScaffold(timeText = { if (!ambient.on) TimeText() }) {
      SwipeDismissableNavHost(navController = nav, startDestination = ROOT) {
        composable(ROOT) { RootScreen(frame.value, on) }
        composable(BOOKED) {
          val now = frame.value.now
          val ready = frame.value.state as? WristState.Ready
          val (task, from) = booked.value ?: return@composable
          val answers =
              ready?.starts?.filterIsInstance<StartRow.Booked>()?.firstOrNull { it.recent.taskId == task.taskId }?.answers
                  ?: emptyList()
          BookedScreen(task, answers, ready?.words ?: com.invoiceninja.admin.wear.model.Words(), now) { answer ->
            if (from != null) on.switchTo(from, task, answer, switchAt.value) else on.startBooked(task, answer)
          }
        }
        composable(PICK) {
          val request = pick.value ?: return@composable
          PickTimeScreen(request, (frame.value.state as? WristState.Ready)?.words ?: com.invoiceninja.admin.wear.model.Words())
        }
        composable(PHONE) {
          Message(
              NinjaPainter.Look.AWAKE,
              stringResource(R.string.check_your_phone),
              null,
              Edge(stringResource(R.string.done), { nav.popBackStack(ROOT, false) }),
          )
        }
      }
    }
  }
  }
}

/** Every screen's taps, stamped now, with their haptic at commit. */
private class AppCallbacks(
    private val wrist: Wrist,
    private val nav: NavHostController,
    private val switchAt: MutableState<Long?>,
    private val pick: MutableState<PickRequest?>,
    private val booked: MutableState<Pair<RecentTask, TimerView?>?>,
    private val buzz: (Haptics.Kind) -> Unit,
    private val stoppedAtTitle: String,
    private val switchedAtTitle: String,
    private val endTimeTitle: String,
) : WristCallbacks {
  private fun ready(): WristState.Ready? = wrist.state() as? WristState.Ready

  /** A tap's command built and kept; a bad one is logged, never a crash under the finger. */
  private fun safely(what: String, block: () -> Unit) {
    try {
      block()
    } catch (e: Exception) {
      android.util.Log.w("WristApp", "Tap not made: $what", e)
    }
  }

  private fun home() {
    if (nav.currentDestination?.route != ROOT) nav.popBackStack(ROOT, false)
  }

  override fun stop(timer: TimerView, stopAt: Long?) {
    val user = ready()?.userId ?: return
    buzz(Haptics.Kind.STOP)
    safely("tap") { wrist.tap(wrist.taps.stop(user, wrist.now(), timer, stopAt)) }
    home()
  }

  override fun stopAll(timers: List<TimerView>) {
    val user = ready()?.userId ?: return
    if (timers.isEmpty()) return
    buzz(Haptics.Kind.STOP)
    safely("tap") { wrist.tap(wrist.taps.stopAll(user, wrist.now(), timers)) }
  }

  override fun start(task: RecentTask) {
    val user = ready()?.userId ?: return
    buzz(Haptics.Kind.START)
    safely("tap") { wrist.tap(wrist.taps.start(user, wrist.now(), task)) }
  }

  override fun startBooked(task: RecentTask, answer: Answer) {
    val user = ready()?.userId ?: return
    buzz(Haptics.Kind.START)
    safely("tap") { wrist.tap(wrist.taps.startBooked(user, wrist.now(), task, answer)) }
    home()
  }

  override fun switchTo(from: TimerView, to: RecentTask, answer: Answer?, switchAt: Long?) {
    val user = ready()?.userId ?: return
    buzz(Haptics.Kind.SWITCH)
    safely("tap") { wrist.tap(wrist.taps.switch(user, wrist.now(), from, to, answer, switchAt)) }
    this.switchAt.value = null
    home()
  }

  override fun cancel(timer: TimerView) {
    val user = ready()?.userId ?: return
    buzz(Haptics.Kind.STOP)
    safely("tap") { wrist.tap(wrist.taps.cancel(user, wrist.now(), timer)) }
  }

  override fun wrongTask(timer: TimerView, to: RecentTask) {
    val user = ready()?.userId ?: return
    buzz(Haptics.Kind.SWITCH)
    safely("tap") { wrist.tap(wrist.taps.wrongTask(user, wrist.now(), timer, to)) }
  }

  override fun undo(stopped: StoppedView) {
    val user = ready()?.userId ?: return
    if (wrist.now() < stopped.undoArmedAt) return
    buzz(Haptics.Kind.UNDO)
    safely("tap") { wrist.tap(wrist.taps.undoStop(user, wrist.now(), stopped) { info(stopped, it) }) }
  }

  override fun changeEndTime(stopped: StoppedView, item: StoppedItem, stopAt: Long) {
    val user = ready()?.userId ?: return
    buzz(Haptics.Kind.STOP)
    safely("tap") { wrist.tap(wrist.taps.changeEndTime(user, wrist.now(), stopped, item, stopAt, info(stopped, item))) }
    home()
  }

  override fun keepGoing(timer: TimerView) {
    val user = ready()?.userId ?: return
    safely("tap") { wrist.tap(wrist.taps.keepGoing(user, wrist.now(), timer)) }
  }

  override fun openOnPhone(companyId: String?, taskId: String?) {
    RemotePhone.open(wrist.context, RemotePhone.taskLink(companyId, taskId))
    nav.navigate(PHONE)
  }

  override fun installOnPhone() {
    RemotePhone.open(wrist.context, RemotePhone.PLAY_LISTING)
    nav.navigate(PHONE)
  }

  override fun firstRunDone() {
    wrist.store.firstRunDone = true
  }

  override fun pickStopTime(timer: TimerView) {
    val now = wrist.now()
    pick.value = PickRequest(stoppedAtTitle, timer.runningSince, now, timer.runningSince) { stop(timer, it) }
    nav.navigate(PICK)
  }

  override fun pickSwitchTime(from: TimerView) {
    val now = wrist.now()
    pick.value =
        PickRequest(switchedAtTitle, from.runningSince, now, from.runningSince) {
          switchAt.value = it
          home()
        }
    nav.navigate(PICK)
  }

  override fun pickEndTime(stopped: StoppedView, item: StoppedItem) {
    pick.value =
        PickRequest(endTimeTitle, item.runningSince, stopped.at, item.runningSince) {
          changeEndTime(stopped, item, it)
        }
    nav.navigate(PICK)
  }

  override fun noticesSeen(actionIds: Set<String>) {
    wrist.markNotified(actionIds)
  }

  override fun booked(task: RecentTask, from: TimerView?) {
    booked.value = task to from
    nav.navigate(BOOKED)
  }

  /** The stopped timer's figures, from the stop that stopped it. */
  private fun info(stopped: StoppedView, item: StoppedItem): TimerInfo =
      wrist.store.actions
          .firstOrNull { it.id == stopped.actionId }
          ?.effects
          ?.filterIsInstance<Effect.Stop>()
          ?.firstOrNull { it.task.taskId == item.taskId && it.task.companyId == item.companyId }
          ?.info ?: TimerInfo(item.title, item.client)
}
