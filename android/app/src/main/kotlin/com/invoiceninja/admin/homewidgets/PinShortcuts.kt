package com.invoiceninja.admin.homewidgets

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import com.invoiceninja.admin.R

/**
 * Pinned timers as launcher shortcuts (docs/pinned-timers.md): long-press the
 * app icon, tap a pin, and its timer starts.
 *
 * Published from the snapshot each time Dart writes it, so a pin change, a
 * company switch, App Lock and every session end reach the launcher with no
 * hook of their own. A shortcut never carries a start URL: its intent names
 * the non-exported [WidgetStartActivity], which queues the start (with the
 * pin) for the app to apply, then opens it.
 *
 * A dynamic shortcut goes when it is no longer published, but one the user
 * dragged to the home screen stays: the app may only disable it. So before it
 * is disabled it is relabelled "Pinned timer", and no task name stays on
 * screen after a sign-out or under App Lock. It is enabled, with its name,
 * when it is offered again.
 */
object PinShortcuts {
  /**
   * Off until Tasks R3a ships: the mockups are in review and the device spike
   * (a launcher reaching the private start activity, the disable) is to come.
   * Tests turn it on.
   */
  @JvmStatic var shipped = false

  /** The pins published: most launchers show four or five shortcuts in all. */
  const val MAX = 2

  /** Every pin shortcut's id starts so: `pin:<companyId>:<pinId>`. */
  const val PREFIX = "pin:"

  /** The longest long label a launcher is asked to show. */
  const val LONG_LABEL_MAX = 25

  private const val PREFS = "pin_shortcuts"
  private const val PUBLISHED = "published"

  /** Why a shortcut on the home screen is turned off. */
  enum class Off { SIGNED_OUT, APP_LOCK, OTHER_COMPANY, REMOVED }

  fun id(pin: TimerBlock.Pin): String = "$PREFIX${pin.companyId}:${pin.pin}"

  /** The company a pin shortcut's [id] belongs to, or null for any other id. */
  fun companyOf(id: String): String? =
      if (!id.startsWith(PREFIX)) null else id.removePrefix(PREFIX).substringBefore(':', "").ifEmpty { null }

  /** Every pin the snapshot offers now, in the user's order: none signed
   * out, under App Lock or without names. A home-screen copy of any of them
   * stays enabled; the first [MAX] are also in the long-press menu. */
  fun offered(snapshot: WidgetSnapshot?): List<TimerBlock.Pin> {
    if (snapshot == null || !snapshot.signedIn || snapshot.appLock || snapshot.tooNew) return emptyList()
    val timer = snapshot.timer ?: return emptyList()
    if (!timer.names) return emptyList()
    return timer.pins.filter { it.companyId == snapshot.activeCompanyId }
  }

  /** The pins in the long-press menu: the first [MAX] offered. */
  fun published(snapshot: WidgetSnapshot?): List<TimerBlock.Pin> = offered(snapshot).take(MAX)

  /** Why the home-screen shortcut [id] is off when it isn't published. */
  fun offReason(snapshot: WidgetSnapshot?, id: String): Off =
      when {
        snapshot == null || !snapshot.signedIn -> Off.SIGNED_OUT
        snapshot.appLock -> Off.APP_LOCK
        companyOf(id) != snapshot.activeCompanyId -> Off.OTHER_COMPANY
        else -> Off.REMOVED
      }

  /** The disabled message for [off], in the app's language. Shown by the
   * launcher only up to Android 11; later ones show their own. */
  fun message(context: Context, snapshot: WidgetSnapshot?, off: Off, id: String): String =
      when (off) {
        Off.SIGNED_OUT ->
            snapshot.string("pin_shortcut_signed_out", context.getString(R.string.pin_shortcut_signed_out))
        Off.APP_LOCK ->
            snapshot.string("pin_shortcut_app_lock", context.getString(R.string.pin_shortcut_app_lock))
        Off.REMOVED ->
            snapshot.string("pin_shortcut_removed", context.getString(R.string.pin_shortcut_removed))
        Off.OTHER_COMPANY -> {
          val name = snapshot?.companies?.firstOrNull { it.id == companyOf(id) }?.name.orEmpty()
          if (name.isEmpty()) {
            snapshot.string("pin_shortcut_removed", context.getString(R.string.pin_shortcut_removed))
          } else {
            HomeWidgets.fill(
                snapshot.string(
                    "pin_shortcut_other_company", context.getString(R.string.pin_shortcut_other_company)),
                mapOf("company" to name),
            )
          }
        }
      }

  /** "Start Morning standup" when it fits, else the pin's own title. */
  fun longLabel(context: Context, snapshot: WidgetSnapshot?, title: String): String {
    val start =
        HomeWidgets.fill(
            snapshot.string("pin_shortcut_start", context.getString(R.string.pin_shortcut_start)),
            mapOf("name" to title),
        )
    return if (start.length <= LONG_LABEL_MAX) start else title
  }

  /** The snapshot strings a shortcut shows. */
  private val WORDS =
      listOf(
          "pin_shortcut_start",
          "pin_shortcut_hidden_label",
          "pin_shortcut_signed_out",
          "pin_shortcut_other_company",
          "pin_shortcut_app_lock",
          "pin_shortcut_removed",
      )

  /** What was last applied, so an unchanged snapshot makes no call:
   * ShortcutManager rate-limits an app in the background. Everything a
   * shortcut shows is in it: the pins, their order, the words and the
   * company names. */
  fun signature(snapshot: WidgetSnapshot?, pins: List<TimerBlock.Pin>): String =
      listOf(
              snapshot?.signedIn ?: false,
              snapshot?.appLock ?: false,
              snapshot?.activeCompanyId.orEmpty(),
              snapshot?.userId.orEmpty(),
              pins.joinToString("|") { "${id(it)}=${it.title}" },
              WORDS.joinToString("|") { snapshot?.strings?.get(it).orEmpty() },
              snapshot?.companies?.joinToString("|") { "${it.id}=${it.name}" }.orEmpty(),
          )
          .joinToString("\n")

  /** Brings the launcher in line with the snapshot just written. Never
   * throws: a launcher that refuses costs the shortcuts, never the write. */
  fun update(context: Context) {
    if (!shipped) return
    runCatching { apply(context) }
        .onFailure { android.util.Log.w("HomeWidgets", "Pin shortcuts not updated", it) }
  }

  private fun apply(context: Context) {
    val manager = context.getSystemService(ShortcutManager::class.java) ?: return
    val snapshot = WidgetStore.readSnapshot(context)
    val offered = offered(snapshot)
    val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    val signature = signature(snapshot, offered)
    if (prefs.getString(PUBLISHED, null) == signature) return

    val menu = offered.take(MAX).mapIndexed { rank, pin -> info(context, snapshot, pin, rank) }
    val menuIds = menu.map { it.id }.toSet()
    val offeredIds = offered.map { id(it) }.toSet()
    val onHome = manager.pinnedShortcuts.filter { it.id.startsWith(PREFIX) }
    // A call refused (rate-limited in the background) returns false: then the
    // signature is not stored, and the next snapshot write tries again.
    var done = true
    // One offered again: enabled first, since a disabled one can't be
    // republished.
    val back = onHome.filter { !it.isEnabled && it.id in offeredIds }.map { it.id }
    if (back.isNotEmpty()) manager.enableShortcuts(back)
    manager.dynamicShortcuts
        .filter { it.id.startsWith(PREFIX) && it.id !in menuIds }
        .map { it.id }
        .takeIf { it.isNotEmpty() }
        ?.let { manager.removeDynamicShortcuts(it) }
    // Also updates a home-screen copy of one, its name restored.
    if (menu.isNotEmpty()) done = manager.addDynamicShortcuts(menu) && done
    // A home-screen copy of a pin offered but not in the menu (past the first
    // two): its name and order kept current.
    val homeOnly =
        offered.withIndex()
            .filter { (_, pin) -> id(pin) !in menuIds && onHome.any { it.id == id(pin) } }
            .map { (rank, pin) -> info(context, snapshot, pin, rank) }
    if (homeOnly.isNotEmpty()) done = manager.updateShortcuts(homeOnly) && done
    for (shortcut in onHome) {
      if (shortcut.id in offeredIds || !shortcut.isEnabled) continue
      // Relabelled first, so no task name stays on screen; disabled even when
      // the relabel is refused, and then tried again on the next write.
      done = manager.updateShortcuts(listOf(hidden(context, snapshot, shortcut.id))) && done
      manager.disableShortcuts(
          listOf(shortcut.id),
          message(context, snapshot, offReason(snapshot, shortcut.id), shortcut.id),
      )
    }
    if (done) prefs.edit().putString(PUBLISHED, signature).apply()
  }

  private fun info(context: Context, snapshot: WidgetSnapshot?, pin: TimerBlock.Pin, rank: Int): ShortcutInfo =
      ShortcutInfo.Builder(context, id(pin))
          .setShortLabel(pin.title.ifEmpty { hiddenLabel(context, snapshot) })
          .setLongLabel(longLabel(context, snapshot, pin.title.ifEmpty { hiddenLabel(context, snapshot) }))
          .setIcon(Icon.createWithResource(context, R.drawable.ic_shortcut_pin))
          .setRank(rank)
          .setIntent(
              Intent(context, WidgetStartActivity::class.java)
                  .setAction(Intent.ACTION_VIEW)
                  .putExtra(WidgetStartActivity.EXTRA_TASK, pin.taskId)
                  .putExtra(WidgetStartActivity.EXTRA_COMPANY, pin.companyId)
                  .putExtra(WidgetStartActivity.EXTRA_USER, snapshot?.userId.orEmpty())
                  .putExtra(WidgetStartActivity.EXTRA_PIN, pin.pin))
          .build()

  /** The same shortcut, named only "Pinned timer", before it is disabled. */
  private fun hidden(context: Context, snapshot: WidgetSnapshot?, id: String): ShortcutInfo {
    val label = hiddenLabel(context, snapshot)
    return ShortcutInfo.Builder(context, id).setShortLabel(label).setLongLabel(label).build()
  }

  private fun hiddenLabel(context: Context, snapshot: WidgetSnapshot?): String =
      snapshot.string("pin_shortcut_hidden_label", context.getString(R.string.pin_shortcut_hidden_label))

  /** [key] in the app's language, else [fallback]; also with no snapshot. */
  private fun WidgetSnapshot?.string(key: String, fallback: String): String =
      this?.string(key, fallback) ?: fallback
}
