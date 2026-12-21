package com.invoiceninja.admin.homewidgets

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.Icon
import com.invoiceninja.admin.R
import android.icu.text.BreakIterator

/**
 * Pinned timers as launcher shortcuts (docs/pinned-timers.md): long-press the
 * app icon, tap a pin, and its timer starts; tap it while it runs and it
 * stops.
 *
 * Published from the snapshot each time Dart writes it, so a pin change, a
 * timer started or stopped, a company switch, App Lock and every session end
 * reach the launcher with no hook of their own. A shortcut never carries a
 * start URL: its intent names the non-exported [WidgetStartActivity], which
 * queues the start or the stop (with the pin) for the app to apply, then
 * opens it.
 *
 * A dynamic shortcut goes when it is no longer published, but one the user
 * dragged to the home screen stays: the app may only relabel or disable it.
 * Signed out or under App Lock it stays enabled but is relabelled "Pinned
 * timer", so no task name stays on screen; a tap opens sign-in or the lock
 * screen, and the app starts the pin after (only for the same user and a
 * company of theirs). A pin since removed, or one of a company that isn't
 * active, keeps its name and is disabled with a message saying why.
 */
object PinShortcuts {
  /** On since 5.1.49; false hides every pin shortcut from the next write
   * (tests turn it off to check that). */
  @JvmStatic var shipped = true

  /**
   * The pins published. Pixel's Launcher3 shows four shortcuts and keeps two
   * dynamic ones over the manifest's last (PopupPopulator.NUM_DYNAMIC), so
   * there it shows New Task, New Invoice, pin 1, pin 2.
   */
  const val MAX = 2

  /** Every pin shortcut's id starts so: `pin:<companyId>:<pinId>`. */
  const val PREFIX = "pin:"

  /** The longest long label a launcher is asked to show. */
  const val LONG_LABEL_MAX = 25

  /** The brand blue of the other shortcut icons. */
  private const val BRAND = 0xFF2F7DC3.toInt()

  private const val PREFS = "pin_shortcuts"
  private const val PUBLISHED = "published"

  /** Why a home-screen shortcut is no longer offered. */
  enum class Off { SIGNED_OUT, APP_LOCK, OTHER_COMPANY, REMOVED }

  /** What a pin shortcut's icon draws. */
  enum class Glyph { PLAY, STOP, INITIAL }

  /** The icon of a pin shortcut: [glyph] in [color], with [initial] for
   * [Glyph.INITIAL]. */
  data class Look(val glyph: Glyph, val color: Int, val initial: String = "")

  fun id(pin: TimerBlock.Pin): String = id(pin.companyId, pin.pin)

  fun id(companyId: String, pinId: String): String = "$PREFIX$companyId:$pinId"

  /** The company a pin shortcut's [id] belongs to, or null for any other id. */
  fun companyOf(id: String): String? =
      if (!id.startsWith(PREFIX)) null else id.removePrefix(PREFIX).substringBefore(':', "").ifEmpty { null }

  /** Every pin the snapshot offers now, in the user's order: none signed
   * out, under App Lock or without names. A home-screen copy of any of them
   * stays enabled and named; the first [MAX] are also in the long-press
   * menu. */
  fun offered(snapshot: WidgetSnapshot?): List<TimerBlock.Pin> {
    if (snapshot == null || nameless(snapshot)) return emptyList()
    val timer = snapshot.timer ?: return emptyList()
    if (!timer.names) return emptyList()
    return timer.pins.filter { it.companyId == snapshot.activeCompanyId }
  }

  /** The pins in the long-press menu: the first [MAX] offered. */
  fun published(snapshot: WidgetSnapshot?): List<TimerBlock.Pin> = offered(snapshot).take(MAX)

  /** Signed out, under App Lock, or a snapshot this build can't read: no pin
   * shortcut may show a name, so each on the home screen reads "Pinned
   * timer" and stays enabled (a tap starts it after sign-in or unlock). */
  fun nameless(snapshot: WidgetSnapshot?): Boolean =
      snapshot == null || !snapshot.signedIn || snapshot.appLock || snapshot.tooNew

  /** Why the home-screen shortcut [id] is off when it isn't offered. */
  fun offReason(snapshot: WidgetSnapshot?, id: String): Off =
      when {
        snapshot == null || !snapshot.signedIn -> Off.SIGNED_OUT
        snapshot.appLock || snapshot.tooNew -> Off.APP_LOCK
        companyOf(id) != snapshot.activeCompanyId -> Off.OTHER_COMPANY
        else -> Off.REMOVED
      }

  /** The disabled message of a shortcut off for [off] (another company's, or
   * removed), in the app's language. Shown by the launcher only up to
   * Android 11; later ones show their own. */
  fun message(context: Context, snapshot: WidgetSnapshot?, off: Off, id: String): String {
    val removed = snapshot.string("pin_shortcut_removed", context.getString(R.string.pin_shortcut_removed))
    if (off != Off.OTHER_COMPANY) return removed
    val name = snapshot?.companies?.firstOrNull { it.id == companyOf(id) }?.name.orEmpty()
    if (name.isEmpty()) return removed
    return HomeWidgets.fill(
        snapshot.string("pin_shortcut_other_company", context.getString(R.string.pin_shortcut_other_company)),
        mapOf("company" to name),
    )
  }

  /** Whether [pin]'s shortcut is a Stop: it runs, the user may stop it, and
   * it isn't open in its edit form — where the widget and the notification
   * offer Open task instead (TimerNotificationModel), the shortcut is the
   * plain pin and a tap only opens the app. Read from the pin, and from the
   * block's own timer for the task when it lists one. */
  fun stoppable(snapshot: WidgetSnapshot?, pin: TimerBlock.Pin): Boolean {
    if (!pin.running || pin.inForm) return false
    val timer = snapshot?.timer?.timers?.firstOrNull { it.companyId == pin.companyId && it.taskId == pin.taskId }
    return timer == null || (timer.canStop && !timer.inForm)
  }

  /** The pin's name: its title, and what tells it apart from a pin of the
   * same title when there is one. */
  fun name(pin: TimerBlock.Pin): String =
      if (pin.detail.isEmpty()) pin.title else "${pin.title} · ${pin.detail}"

  /** The home screen's label: the pin's name, which the launcher clips (a
   * pin's own label of ten characters or fewer shows whole). */
  fun shortLabel(context: Context, snapshot: WidgetSnapshot?, pin: TimerBlock.Pin): String =
      name(pin).ifEmpty { hiddenLabel(context, snapshot) }

  /** The long-press menu's label: "Start <name>", "Stop <name>" while it
   * runs, with its company when the user has more than one, cut back until
   * it fits [LONG_LABEL_MAX]: without the company, then the name alone. */
  fun longLabel(context: Context, snapshot: WidgetSnapshot?, pin: TimerBlock.Pin): String {
    val name = shortLabel(context, snapshot, pin)
    val verb =
        when {
          stoppable(snapshot, pin) ->
              snapshot.string("pin_shortcut_stop", context.getString(R.string.pin_shortcut_stop))
          // Running, but not to be stopped from here: the plain pin.
          pin.running -> ":name"
          else -> snapshot.string("pin_shortcut_start", context.getString(R.string.pin_shortcut_start))
        }
    val company =
        if ((snapshot?.companies?.size ?: 0) > 1) {
          snapshot?.companies?.firstOrNull { it.id == pin.companyId }?.name.orEmpty()
        } else {
          ""
        }
    val candidates =
        listOfNotNull(
            if (company.isEmpty()) null else HomeWidgets.fill(verb, mapOf("name" to "$name · $company")),
            HomeWidgets.fill(verb, mapOf("name" to name)),
        )
    return candidates.firstOrNull { it.length <= LONG_LABEL_MAX } ?: name
  }

  /** What [pin]'s icon draws; null is a nameless shortcut. Stop while it
   * is a Stop ([stop], [stoppable]); else play in its status colour, or its initial when the status has
   * none. Each in the brand blue when there is no colour. */
  fun look(pin: TimerBlock.Pin?, stop: Boolean = pin?.running == true): Look {
    if (pin == null) return Look(Glyph.PLAY, BRAND)
    val color = pin.color.takeIf { it.isNotEmpty() }?.let { runCatching { Color.parseColor(it) }.getOrNull() }
    if (stop) return Look(Glyph.STOP, color ?: BRAND)
    if (color != null) return Look(Glyph.PLAY, color)
    val initial = initial(pin.title)
    return if (initial.isEmpty()) Look(Glyph.PLAY, BRAND) else Look(Glyph.INITIAL, BRAND, initial)
  }

  /** [title]'s first character as a reader sees it (one grapheme), in
   * capitals. */
  fun initial(title: String): String {
    val text = title.trim()
    if (text.isEmpty()) return ""
    val breaks = BreakIterator.getCharacterInstance().apply { setText(text) }
    val end = breaks.next().takeIf { it != BreakIterator.DONE } ?: text.length
    return text.substring(0, end).uppercase()
  }

  /** The snapshot strings a shortcut shows. */
  private val WORDS =
      listOf(
          "pin_shortcut_start",
          "pin_shortcut_stop",
          "pin_shortcut_hidden_label",
          "pin_shortcut_other_company",
          "pin_shortcut_removed",
      )

  /** What was last applied, so an unchanged snapshot makes no call:
   * ShortcutManager rate-limits an app in the background. Everything a
   * shortcut shows is in it: the pins, their order, whether each runs, their
   * colours and details, the words and the company names. */
  fun signature(snapshot: WidgetSnapshot?, pins: List<TimerBlock.Pin>): String =
      listOf(
              snapshot?.signedIn ?: false,
              snapshot?.appLock ?: false,
              snapshot?.tooNew ?: false,
              snapshot?.activeCompanyId.orEmpty(),
              snapshot?.userId.orEmpty(),
              pins.joinToString("|") {
                "${id(it)}=${it.title}/${it.detail}/${it.color}/${it.runningSince ?: ""}/${stoppable(snapshot, it)}"
              },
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

  /** Whether ShortcutManager is refusing this app's calls now (in the
   * background); a seam for tests. */
  @JvmStatic var rateLimited: (ShortcutManager) -> Boolean = { it.isRateLimitingActive }

  /** The home-screen shortcut [shortcut] belongs to an identity no longer
   * here: its company isn't one of the signed-in user's, or it was drawn for
   * another user (or for no user it can name). Its name must go, whatever a
   * refused relabel at the sign-out left behind. */
  fun foreign(snapshot: WidgetSnapshot?, shortcut: ShortcutInfo): Boolean {
    if (snapshot == null || !snapshot.signedIn) return false
    if (snapshot.companies.none { it.id == companyOf(shortcut.id) }) return true
    val user = shortcut.intent?.getStringExtra(WidgetStartActivity.EXTRA_USER).orEmpty()
    return user.isEmpty() || user != snapshot.userId
  }

  private fun apply(context: Context) {
    val manager = context.getSystemService(ShortcutManager::class.java) ?: return
    val snapshot = WidgetStore.readSnapshot(context)
    val offered = offered(snapshot)
    val nameless = nameless(snapshot)
    val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    val signature = signature(snapshot, offered)
    if (prefs.getString(PUBLISHED, null) == signature) return

    val offeredIds = offered.map { id(it) }.toSet()
    val onHome = manager.pinnedShortcuts.filter { it.id.startsWith(PREFIX) }
    // A call refused (rate-limited in the background) returns false: then the
    // signature is not stored, and the next snapshot write tries again.
    var done = true

    // 1. Privacy first, before anything the rate limit may refuse: no task
    // name on screen signed out, under App Lock, or of another identity —
    // and no initial or colour hinting at one. Enabled first, since a
    // disabled shortcut can't be updated. Signed out or locked it stays
    // usable; another identity's is disabled once it is nameless (never
    // before: a disabled one could no longer lose its name).
    val hide = onHome.filter { it.id !in offeredIds && (nameless || foreign(snapshot, it)) }
    hide.filter { !it.isEnabled }.map { it.id }.takeIf { it.isNotEmpty() }?.let { manager.enableShortcuts(it) }
    if (hide.isNotEmpty()) {
      val hidden = manager.updateShortcuts(hide.map { hidden(context, snapshot, it.id) })
      done = hidden && done
      if (hidden && !nameless) {
        manager.disableShortcuts(
            hide.map { it.id },
            message(context, snapshot, Off.REMOVED, hide.first().id),
        )
      }
    }
    val hideIds = hide.map { it.id }.toSet()

    // 2. Calls the rate limit doesn't count: an offered copy enabled again,
    // the menu's stale pins removed, a removed or other company's copy
    // disabled with its name (and why, up to Android 11).
    val menu = offered.take(MAX).mapIndexed { rank, pin -> info(context, snapshot, pin, rank) }
    val menuIds = menu.map { it.id }.toSet()
    onHome.filter { !it.isEnabled && it.id in offeredIds }.map { it.id }
        .takeIf { it.isNotEmpty() }
        ?.let { manager.enableShortcuts(it) }
    manager.dynamicShortcuts
        .filter { it.id.startsWith(PREFIX) && it.id !in menuIds }
        .map { it.id }
        .takeIf { it.isNotEmpty() }
        ?.let { manager.removeDynamicShortcuts(it) }
    if (!nameless) {
      for (shortcut in onHome) {
        if (shortcut.id in offeredIds || shortcut.id in hideIds || !shortcut.isEnabled) continue
        manager.disableShortcuts(
            listOf(shortcut.id),
            message(context, snapshot, offReason(snapshot, shortcut.id), shortcut.id),
        )
      }
    }

    // 3. What the pins show (names, Start / Stop, colours, order): skipped
    // while the rate limit is on, so a background start or stop never spends
    // the calls a privacy relabel needs. The signature then stays unstored,
    // and the next snapshot write tries again.
    val homeOnly =
        offered.withIndex()
            .filter { (_, pin) -> id(pin) !in menuIds && onHome.any { it.id == id(pin) } }
            .map { (rank, pin) -> info(context, snapshot, pin, rank) }
    if (menu.isNotEmpty() || homeOnly.isNotEmpty()) {
      if (rateLimited(manager)) {
        done = false
      } else {
        // Also updates a home-screen copy of one, its name restored.
        if (menu.isNotEmpty()) done = manager.addDynamicShortcuts(menu) && done
        if (homeOnly.isNotEmpty()) done = manager.updateShortcuts(homeOnly) && done
      }
    }
    if (done) prefs.edit().putString(PUBLISHED, signature).apply()
  }

  /** [pin]'s shortcut at [rank]: a start, or while it runs a stop of that
   * session. */
  internal fun info(context: Context, snapshot: WidgetSnapshot?, pin: TimerBlock.Pin, rank: Int): ShortcutInfo =
      ShortcutInfo.Builder(context, id(pin))
          .setShortLabel(shortLabel(context, snapshot, pin))
          .setLongLabel(longLabel(context, snapshot, pin))
          .setIcon(icon(context, look(pin, stoppable(snapshot, pin))))
          .setRank(rank)
          .setIntent(
              Intent(context, WidgetStartActivity::class.java)
                  .setAction(Intent.ACTION_VIEW)
                  .putExtra(WidgetStartActivity.EXTRA_TASK, pin.taskId)
                  .putExtra(WidgetStartActivity.EXTRA_COMPANY, pin.companyId)
                  .putExtra(WidgetStartActivity.EXTRA_USER, snapshot?.userId.orEmpty())
                  .putExtra(WidgetStartActivity.EXTRA_PIN, pin.pin)
                  .apply {
                    if (stoppable(snapshot, pin)) {
                      pin.runningSince?.let { putExtra(WidgetStartActivity.EXTRA_STOP_SINCE, it) }
                    }
                  })
          .build()

  /** The same shortcut, named only "Pinned timer" with the plain icon. Its
   * intent is kept: a tap still names the pin, which the app checks. */
  internal fun hidden(context: Context, snapshot: WidgetSnapshot?, id: String): ShortcutInfo {
    val label = hiddenLabel(context, snapshot)
    return ShortcutInfo.Builder(context, id)
        .setShortLabel(label)
        .setLongLabel(label)
        .setIcon(icon(context, look(null)))
        .build()
  }

  /** An adaptive icon (its own white background layer, so the launcher
   * masks it to its shape, on the home screen too): [look]'s glyph in its
   * colour, inside the 72 of 108 dp every mask keeps. */
  internal fun icon(context: Context, look: Look): Icon {
    val density = context.resources.displayMetrics.density.coerceAtLeast(1f)
    val size = (108 * density).toInt()
    val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    canvas.drawColor(Color.WHITE)
    val c = size / 2f
    when (look.glyph) {
      Glyph.PLAY,
      Glyph.STOP -> {
        val res = if (look.glyph == Glyph.STOP) R.drawable.ic_shortcut_stop else R.drawable.ic_shortcut_pin
        val drawable = context.getDrawable(res)!!.mutate()
        drawable.setTint(look.color)
        val half = 28 * density
        drawable.setBounds((c - half).toInt(), (c - half).toInt(), (c + half).toInt(), (c + half).toInt())
        drawable.draw(canvas)
      }
      Glyph.INITIAL -> {
        val disc = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = look.color }
        canvas.drawCircle(c, c, 24 * density, disc)
        val text =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
              color = Color.WHITE
              textSize = 24 * density
              textAlign = Paint.Align.CENTER
              typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            }
        canvas.drawText(look.initial, c, c - (text.ascent() + text.descent()) / 2, text)
      }
    }
    return Icon.createWithAdaptiveBitmap(bitmap)
  }

  private fun hiddenLabel(context: Context, snapshot: WidgetSnapshot?): String =
      snapshot.string("pin_shortcut_hidden_label", context.getString(R.string.pin_shortcut_hidden_label))

  /** [key] in the app's language, else [fallback]; also with no snapshot. */
  private fun WidgetSnapshot?.string(key: String, fallback: String): String =
      this?.string(key, fallback) ?: fallback
}
