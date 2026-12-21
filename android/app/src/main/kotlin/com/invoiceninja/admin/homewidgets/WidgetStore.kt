package com.invoiceninja.admin.homewidgets

import android.content.Context
import java.io.File
import java.util.UUID
import org.json.JSONObject

/**
 * Where the home-screen widgets' files live: the snapshot the app writes, and
 * the commands a widget queues for the app (docs/home-screen-widgets.md).
 *
 * Under `noBackupFilesDir`, never `filesDir`: the app's backup rules exclude
 * nothing in `filesDir`, so anything there is auto-backed up — a plaintext
 * copy of the user's figures restored onto another device.
 */
object WidgetStore {
  private const val FOLDER = "home_widgets"
  private const val SNAPSHOT = "snapshot.json"
  private const val COMMANDS = "commands"
  private const val TIMER_STATE = "timer_notification.json"
  private const val WATCH_STATE = "watch.json"
  private const val WATCH_RELAY = "watch_relay.json"
  private const val WATCH_INSTALLED = "watch_installed"
  private const val TILE_ADDED = "tile_added"

  /** A command file name: a UUID and `.json`, nothing a caller can path out of. */
  private val COMMAND_NAME = Regex("^[A-Za-z0-9-]{1,64}\\.json$")

  private fun root(context: Context): File = File(context.noBackupFilesDir, FOLDER)

  private fun commandsDir(context: Context): File = File(root(context), COMMANDS)

  /** Replaces the snapshot. Write-then-rename, so a widget never reads half a file. */
  @Synchronized
  fun writeSnapshot(context: Context, json: String) {
    val dir = root(context).apply { mkdirs() }
    val tmp = File(dir, "$SNAPSHOT.tmp")
    tmp.writeText(json)
    if (!tmp.renameTo(File(dir, SNAPSHOT))) {
      File(dir, SNAPSHOT).writeText(json)
      tmp.delete()
    }
  }

  /** The snapshot, or null when the app has never written one or it won't parse. */
  fun readSnapshot(context: Context): WidgetSnapshot? {
    val file = File(root(context), SNAPSHOT)
    if (!file.exists()) return null
    return runCatching { WidgetSnapshot.parse(JSONObject(file.readText())) }.getOrNull()
  }

  /** The watch projection Dart last wrote (docs/watch-apps.md), or null. */
  fun readWatchState(context: Context): String? =
      runCatching { File(root(context), WATCH_STATE).takeIf { it.exists() }?.readText() }.getOrNull()

  @Synchronized
  fun writeWatchState(context: Context, json: String) {
    val dir = root(context).apply { mkdirs() }
    val tmp = File(dir, "$WATCH_STATE.tmp")
    tmp.writeText(json)
    if (!tmp.renameTo(File(dir, WATCH_STATE))) {
      File(dir, WATCH_STATE).writeText(json)
      tmp.delete()
    }
  }

  /** The ids the watch relay took, oldest first. */
  fun readWatchRelaySeen(context: Context): List<String> =
      runCatching {
            val seen = JSONObject(File(root(context), WATCH_RELAY).readText()).optJSONArray("seen")
            List(seen?.length() ?: 0) { seen!!.optString(it) }.filter { it.isNotEmpty() }
          }
          .getOrDefault(emptyList())

  @Synchronized
  fun writeWatchRelaySeen(context: Context, seen: List<String>) {
    val dir = root(context).apply { mkdirs() }
    File(dir, WATCH_RELAY).writeText(JSONObject().put("seen", org.json.JSONArray(seen)).toString())
  }

  /** Whether the store build's Wear relay last found the watch app installed. */
  fun watchInstalled(context: Context): Boolean = File(root(context), WATCH_INSTALLED).exists()

  fun setWatchInstalled(context: Context, installed: Boolean) {
    val file = File(root(context).apply { mkdirs() }, WATCH_INSTALLED)
    if (installed) file.writeText("1") else file.delete()
  }

  /**
   * Queues a command for the app. Returns its file id: the command's `id`
   * when that makes a command name, else a fresh UUID — a file [commands]
   * would never list could never be applied or deleted.
   */
  fun queueCommand(context: Context, command: JSONObject): String =
      queueCommand(commandsDir(context), command)

  /** [queueCommand] into [commandsDir] (docs/native-tests.md). */
  @Synchronized
  internal fun queueCommand(commandsDir: File, command: JSONObject): String {
    val dir = commandsDir.apply { mkdirs() }
    val id =
        command.optString("id").takeIf { COMMAND_NAME.matches("$it.json") }
            ?: UUID.randomUUID().toString()
    val name = "$id.json"
    val tmp = File(dir, "$name.tmp")
    tmp.writeText(command.toString())
    if (!tmp.renameTo(File(dir, name))) {
      // Never lose a Stop the user tapped: write it in place instead.
      File(dir, name).writeText(command.toString())
      tmp.delete()
    }
    return name
  }

  /** Every queued command as `{fileId, json}`, oldest tap first (by `at`, as iOS). */
  fun commands(context: Context): List<Map<String, String>> = commands(commandsDir(context))

  internal fun commands(commandsDir: File): List<Map<String, String>> {
    val files = commandsDir.listFiles { f -> COMMAND_NAME.matches(f.name) } ?: return emptyList()
    return files
        .mapNotNull { f ->
          runCatching {
                val text = f.readText()
                val at = runCatching { JSONObject(text).optLong("at") }.getOrDefault(0L)
                at to mapOf("fileId" to f.name, "json" to text)
              }
              .getOrNull()
        }
        .sortedBy { it.first }
        .map { it.second }
  }

  /**
   * `taskId|runningSince` → tap time, for every queued Stop — the widget shows
   * that session as stopped already. Keyed by the session, not the task: a
   * stop still waiting (deferred for another company) must not mark a later,
   * restarted session of the same task as stopped.
   */
  fun pendingStops(context: Context): Map<String, Long> = pendingStops(commandsDir(context))

  internal fun pendingStops(commandsDir: File): Map<String, Long> {
    val out = mutableMapOf<String, Long>()
    for (entry in commands(commandsDir)) {
      val json = runCatching { JSONObject(entry["json"] ?: "") }.getOrNull() ?: continue
      if (json.optString("kind") != "stop") continue
      out[stopKey(json.optString("taskId"), json.optLong("runningSince"))] = json.optLong("at")
    }
    return out
  }

  fun stopKey(taskId: String, runningSince: Long) = "$taskId|$runningSince"

  /** The `id` of every queued command: a tile's Resume shows while its own is queued. */
  fun queuedIds(context: Context): Set<String> = queuedIds(commandsDir(context))

  internal fun queuedIds(commandsDir: File): Set<String> =
      commands(commandsDir)
          .mapNotNull { entry ->
            runCatching { JSONObject(entry["json"] ?: "").optString("id", "") }.getOrNull()?.takeIf { it.isNotEmpty() }
          }
          .toSet()

  /** Whether the Quick Settings tile is in the user's tiles (`TimerQuickSettingsTile`). */
  fun tileAdded(context: Context): Boolean = File(root(context), TILE_ADDED).exists()

  /** Whether it changed. */
  fun setTileAdded(context: Context, added: Boolean): Boolean {
    val file = File(root(context).apply { mkdirs() }, TILE_ADDED)
    if (file.exists() == added) return false
    if (added) file.writeText("1") else file.delete()
    return true
  }

  /**
   * [pendingStops]' keys plus the sessions every queued Stop all names — what
   * the timer notification hides as stopped already, whoever queued it.
   */
  fun pendingStoppedSessions(context: Context): Set<String> =
      pendingStoppedSessions(commandsDir(context))

  internal fun pendingStoppedSessions(commandsDir: File): Set<String> {
    val out = mutableSetOf<String>()
    for (entry in commands(commandsDir)) {
      val json = runCatching { JSONObject(entry["json"] ?: "") }.getOrNull() ?: continue
      when (json.optString("kind")) {
        "stop" -> out += stopKey(json.optString("taskId"), json.optLong("runningSince"))
        "stopAll" ->
            json.optJSONArray("timers")?.let { a ->
              for (i in 0 until a.length()) {
                val t = a.optJSONObject(i) ?: continue
                out += stopKey(t.optString("taskId"), t.optLong("runningSince"))
              }
            }
      }
    }
    return out
  }

  /**
   * How many queued commands are for a company other than [companyId] — they
   * wait for a company switch, so a drain's `waiting` counts them however well
   * it went.
   */
  fun queuedElsewhere(context: Context, companyId: String): Int =
      queuedElsewhere(commandsDir(context), companyId)

  internal fun queuedElsewhere(commandsDir: File, companyId: String): Int =
      commands(commandsDir).count { entry ->
        val json = runCatching { JSONObject(entry["json"] ?: "") }.getOrNull() ?: return@count false
        val company =
            json.optString("companyId", "").ifEmpty {
              json.optJSONArray("timers")?.optJSONObject(0)?.optString("companyId", "") ?: ""
            }
        company.isNotEmpty() && company != companyId
      }

  /** The timer notification's own memory (`TimerNotificationState`). */
  fun readTimerState(context: Context): TimerNotificationState = readTimerState(root(context))

  @Synchronized
  internal fun readTimerState(root: File): TimerNotificationState {
    val file = File(root, TIMER_STATE)
    if (!file.exists()) return TimerNotificationState()
    return runCatching { TimerNotificationState.parse(JSONObject(file.readText())) }
        .getOrDefault(TimerNotificationState())
  }

  fun writeTimerState(context: Context, state: TimerNotificationState) =
      writeTimerState(root(context), state)

  @Synchronized
  internal fun writeTimerState(root: File, state: TimerNotificationState) {
    val dir = root.apply { mkdirs() }
    val tmp = File(dir, "$TIMER_STATE.tmp")
    val text = state.toJson().toString()
    tmp.writeText(text)
    if (!tmp.renameTo(File(dir, TIMER_STATE))) {
      File(dir, TIMER_STATE).writeText(text)
      tmp.delete()
    }
  }

  /** Forgets the timer notification's memory: the session it belonged to has ended. */
  @Synchronized
  fun clearTimerState(context: Context) {
    File(root(context), TIMER_STATE).delete()
  }

  /**
   * A queued Start, as the app reads it (`HomeWidgetCommand`): the same file
   * and id rules as a Stop, no `runningSince`. [kind] is `start` (the app opens on the task and starts it
   * there) or `quickStart` (one the snapshot offered, applied at [at]). [pin]
   * names a pinned timer, whose description and Billable the app reads from
   * its own store (docs/pinned-timers.md).
   */
  fun startCommand(
      id: String,
      userId: String,
      companyId: String,
      taskId: String,
      at: Long,
      kind: String = "start",
      pin: String = "",
      source: String = "",
  ): JSONObject =
      JSONObject()
          .put("v", 1)
          .put("id", id)
          .put("kind", kind)
          .put("userId", userId)
          .put("companyId", companyId)
          .put("taskId", taskId)
          .put("at", at)
          .apply { if (pin.isNotEmpty()) put("pin", pin) }
          .apply { if (source.isNotEmpty()) put("source", source) }

  /** A Stop of the session that began at [runningSince]: the Timer widget's
   * and a running pin's launcher shortcut. */
  fun stopCommand(
      id: String,
      userId: String,
      companyId: String,
      taskId: String,
      runningSince: Long,
      at: Long,
  ): JSONObject =
      JSONObject()
          .put("v", 1)
          .put("id", id)
          .put("kind", "stop")
          .put("userId", userId)
          .put("companyId", companyId)
          .put("taskId", taskId)
          .put("runningSince", runningSince)
          .put("at", at)

  fun deleteCommand(context: Context, fileId: String) = deleteCommand(commandsDir(context), fileId)

  internal fun deleteCommand(commandsDir: File, fileId: String) {
    if (!COMMAND_NAME.matches(fileId)) return
    File(commandsDir, fileId).delete()
  }

  fun deleteAllCommands(context: Context) {
    commandsDir(context).listFiles()?.forEach { it.delete() }
  }
}
