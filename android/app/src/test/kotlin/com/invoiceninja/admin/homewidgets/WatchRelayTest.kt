package com.invoiceninja.admin.homewidgets

import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The Wear OS relay's half that needs no Play services (docs/watch-apps.md):
 * the envelope check against the cases the Swift relay and the Dart parser
 * also run (`test/fixtures/home_widgets/watch_relay_cases.json`), the
 * decision that hands a command to the queue and the drain, the drain's reply,
 * and the names the store build's Data Layer relay must agree on. Run in CI's
 * Android jobs by `./gradlew :app:testDebugUnitTest`.
 */
class WatchRelayTest {
  private val dir = File("../../test/fixtures/home_widgets")

  private fun json(name: String) = JSONObject(File(dir, name).readText())

  private fun bytes(c: JSONObject): ByteArray {
    if (c.has("payloadText")) return c.getString("payloadText").toByteArray()
    val payload = JSONObject(c.getJSONObject("payload").toString())
    if (payload.optString("pad") == "PAD_TO_17000") payload.put("pad", "x".repeat(17_000))
    return payload.toString().toByteArray()
  }

  @Test
  fun theSharedCasesGetTheSameVerdicts() {
    val cases = json("watch_relay_cases.json")
    val state = File(dir, cases.getString("state")).readText()
    val now = cases.getLong("now")
    val list = cases.getJSONArray("cases")
    var seen = emptyList<String>()
    for (i in 0 until list.length()) {
      val c = list.getJSONObject(i)
      val name = c.getString("name")
      val (verdict, next) = WatchRelay.decide(bytes(c), state, seen, now)
      assertEquals(name, c.getString("expect"), verdict.reason)
      if (verdict.queued) {
        val command = verdict.command!!
        assertEquals(name, "watch", command.getString("source"))
        if (c.has("queuedAt")) assertEquals(name, c.getLong("queuedAt"), command.getLong("at"))
        assertEquals(name, verdict.id, next.last())
      } else {
        assertEquals(name, seen, next)
      }
      val reply = verdict.reply()
      assertEquals(1, reply.getInt("v"))
      val ok = verdict.queued || verdict.reason == "duplicate"
      assertEquals(name, if (ok) "queued" else "refused", reply.getString("status"))
      seen = next
    }
    assertTrue("the cases ran", list.length() > 20)

    val out = cases.getJSONObject("signedOut")
    val signedOut = File(dir, out.getString("state")).readText()
    assertEquals(out.getString("expect"), WatchRelay.decide(bytes(out), signedOut, emptyList(), now).first.reason)
    assertEquals("wrongUser", WatchRelay.decide(bytes(out), null, emptyList(), now).first.reason)
    assertEquals("wrongUser", WatchRelay.decide(bytes(out), "not json", emptyList(), now).first.reason)
  }

  @Test
  fun junkIsRefusedNeverThrown() {
    val state = File(dir, "v1_watch.json").readText()
    val now = 1_791_977_400_000L
    for (junk in
        listOf(
            "null",
            "1",
            "\"x\"",
            "{\"v\":1e400}",
            "{\"v\":true,\"id\":\"a\"}",
            "{\"v\":1,\"id\":\"a\",\"kind\":\"stop\",\"at\":-1}",
            "{\"v\":1,\"id\":\"a\",\"kind\":\"stop\",\"userId\":\"u1\",\"at\":1e400}",
            "{\"v\":1,\"id\":\"a\",\"kind\":\"batch\",\"userId\":\"u1\",\"at\":1,\"commands\":[null]}",
            "{{{{",
        )) {
      val verdict = WatchRelay.decide(junk.toByteArray(), state, emptyList(), now).first
      assertFalse(junk, verdict.queued)
    }
    val random = java.util.Random(7)
    repeat(200) {
      val noise = ByteArray(random.nextInt(64)).also(random::nextBytes)
      assertFalse(WatchRelay.decide(noise, state, emptyList(), now).first.queued)
    }
  }

  @Test
  fun theSeenIdsAreCapped() {
    var seen = emptyList<String>()
    repeat(WatchRelayCheck.SEEN_KEPT + 10) { seen = WatchRelayCheck.remember("id$it", seen) }
    assertEquals(WatchRelayCheck.SEEN_KEPT, seen.size)
    assertEquals("id${WatchRelayCheck.SEEN_KEPT + 9}", seen.last())
    assertEquals(listOf("a", "b"), WatchRelayCheck.remember("b", listOf("b", "a")))
  }

  @Test
  fun theDrainReplyCarriesTheResults() {
    val reply =
        JSONObject(
            WatchRelay.drainReply(
                mapOf(
                    "signedIn" to true,
                    "synced" to false,
                    "waiting" to 0,
                    "unsent" to 1,
                    "results" to listOf(mapOf("id" to "c1", "outcome" to "applied", "saved" to false)),
                )))
    assertEquals("drain", reply.getString("kind"))
    assertEquals(1, reply.getInt("v"))
    assertEquals(1, reply.getInt("unsent"))
    val results = reply.getJSONArray("results")
    assertEquals("c1", results.getJSONObject(0).getString("id"))
    val unknown = JSONObject(WatchRelay.drainReply(null))
    assertTrue(unknown.getBoolean("unknown"))
  }

  /**
   * The store plugin can't link the app module (the F-Droid build has no
   * plugin), so the broadcast actions and the receiver names are strings on
   * both sides: they must match. Skipped where the plugin's source is gone
   * (the FOSS tree, after tools/prepare_foss.sh).
   */
  @Test
  fun theStorePluginNamesTheSameActions() {
    val plugin =
        File(
            "../../packages/store_services/android/src/main/kotlin/com/invoiceninja/store_services/WearRelay.kt")
    if (!plugin.exists()) return
    val source = plugin.readText()
    for (name in
        listOf(
            WatchRelay.ACTION_PUBLISH,
            WatchRelay.ACTION_REPLY,
            WatchRelay.ACTION_COMMAND,
            WatchRelay.ACTION_LOOK,
            WatchRelay.ACTION_CHANGED,
            WatchRelay.APP_RECEIVER,
            "\"${WatchRelay.EXTRA_PAYLOAD}\"",
            "\"${WatchRelay.EXTRA_NODE}\"",
            "\"${WatchRelay.EXTRA_INSTALLED}\"",
        )) {
      assertTrue(name, source.contains(name))
    }
    assertTrue(source.contains("class WearRelayReceiver"))
    assertEquals(
        "com.invoiceninja.store_services.WearRelayReceiver", WatchRelay.PLUGIN_RECEIVER)
    assertEquals(
        WatchCommandReceiver::class.java.name, WatchRelay.APP_RECEIVER)
  }

  @Test
  fun theProjectionDecodesForTheNotificationToo() {
    // The timer block in the watch projection is the same block the timer
    // notification reads: an old reader sees `enabled` and nothing new.
    val state = json("v1_watch.json")
    val block = state.getJSONObject("timer")
    assertTrue(block.getBoolean("watch"))
    val recent: JSONArray = block.getJSONArray("recent")
    assertEquals(2, recent.getJSONObject(0).getJSONArray("answers").length())
    assertTrue(File(dir, "v1_watch.json").readBytes().size < WatchRelayCheck.STATE_MAX_BYTES)
  }
}
