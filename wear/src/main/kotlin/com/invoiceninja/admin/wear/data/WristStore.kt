package com.invoiceninja.admin.wear.data

import android.content.Context
import android.content.SharedPreferences
import com.invoiceninja.admin.wear.model.PhoneStatus
import com.invoiceninja.admin.wear.model.WristAction
import org.json.JSONArray

/**
 * What the watch keeps (DESIGN § D1): the last projection and drain, the
 * outgoing taps in tap order, and a few flags. Credential-encrypted app
 * storage, so nothing is readable before the watch's first unlock. Every
 * read survives junk: a bad entry is dropped, never thrown.
 */
class WristStore(context: Context) {
  private val prefs: SharedPreferences =
      context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

  var projection: String?
    get() = prefs.getString(KEY_PROJECTION, null)
    set(value) = prefs.edit().putString(KEY_PROJECTION, value).apply()

  /** When the phone last said anything: names and recents go after seven days without. */
  var lastHeardAt: Long
    get() = prefs.getLong(KEY_LAST_HEARD, 0)
    set(value) = prefs.edit().putLong(KEY_LAST_HEARD, value).apply()

  /** The phone sent a newer contract than this app reads. */
  var tooNew: Boolean
    get() = prefs.getBoolean(KEY_TOO_NEW, false)
    set(value) = prefs.edit().putBoolean(KEY_TOO_NEW, value).apply()

  var phone: PhoneStatus
    get() = runCatching { PhoneStatus.valueOf(prefs.getString(KEY_PHONE, null) ?: "") }.getOrDefault(PhoneStatus.UNKNOWN)
    set(value) = prefs.edit().putString(KEY_PHONE, value.name).apply()

  /** The first time the app looked with nothing from the phone: "Still looking" a minute on. */
  var lookingSince: Long
    get() = prefs.getLong(KEY_LOOKING_SINCE, 0)
    set(value) = prefs.edit().putLong(KEY_LOOKING_SINCE, value).apply()

  var lastLookAt: Long
    get() = prefs.getLong(KEY_LAST_LOOK, 0)
    set(value) = prefs.edit().putLong(KEY_LAST_LOOK, value).apply()

  /** The first run's "Your timers are here" was dismissed. */
  var firstRunDone: Boolean
    get() = prefs.getBoolean(KEY_FIRST_RUN, false)
    set(value) = prefs.edit().putBoolean(KEY_FIRST_RUN, value).apply()

  /** The Still on it? already posted, as `companyId/taskId@stillOnItAt`. */
  var stillOnItPosted: String?
    get() = prefs.getString(KEY_STILL_ON_IT, null)
    set(value) = prefs.edit().putString(KEY_STILL_ON_IT, value).apply()

  /** The last tile click handled: the host reports it again on later requests. */
  var lastTileClick: String?
    get() = prefs.getString(KEY_TILE_CLICK, null)
    set(value) = prefs.edit().putString(KEY_TILE_CLICK, value).apply()

  var actions: List<WristAction>
    get() {
      val text = prefs.getString(KEY_ACTIONS, null) ?: return emptyList()
      return try {
        val array = JSONArray(text)
        (0 until array.length()).mapNotNull { i -> array.optJSONObject(i)?.let(WristAction::fromJson) }
      } catch (e: Exception) {
        emptyList()
      }
    }
    set(value) {
      val array = JSONArray()
      value.forEach { array.put(it.toJson()) }
      prefs.edit().putString(KEY_ACTIONS, array.toString()).apply()
    }

  fun listen(listener: SharedPreferences.OnSharedPreferenceChangeListener) =
      prefs.registerOnSharedPreferenceChangeListener(listener)

  fun unlisten(listener: SharedPreferences.OnSharedPreferenceChangeListener) =
      prefs.unregisterOnSharedPreferenceChangeListener(listener)

  /** Signed out or another user: everything but the first-run flag. */
  fun clearForSignOut() {
    prefs.edit().remove(KEY_STILL_ON_IT).apply()
  }

  companion object {
    const val FILE = "wrist"
    private const val KEY_PROJECTION = "projection"
    private const val KEY_LAST_HEARD = "lastHeardAt"
    private const val KEY_TOO_NEW = "tooNew"
    private const val KEY_PHONE = "phone"
    private const val KEY_LOOKING_SINCE = "lookingSince"
    private const val KEY_LAST_LOOK = "lastLookAt"
    private const val KEY_FIRST_RUN = "firstRunDone"
    private const val KEY_STILL_ON_IT = "stillOnItPosted"
    private const val KEY_ACTIONS = "actions"
    private const val KEY_TILE_CLICK = "lastTileClick"
  }
}
