package com.invoiceninja.admin.homewidgets

import java.io.File
import org.json.JSONArray
import org.json.JSONObject

/**
 * The golden snapshots the Dart builder writes (`test/fixtures/home_widgets/`),
 * and every malformed variant of them, for the "never throws" sweeps
 * (docs/native-tests.md).
 */
object Fixtures {
  val names = listOf("v1_full.json", "v1_signed_out.json", "v1_timer.json", "v99_future.json")

  // Gradle runs unit tests from the module directory (android/app).
  fun text(name: String): String = File("../../test/fixtures/home_widgets/$name").readText()

  fun json(name: String): JSONObject = JSONObject(text(name))

  /** Every way a value can be wrong. */
  val wrongValues: List<Any> =
      listOf(
          JSONObject.NULL, "", "x", "1791972000000", 0, -1, 1.5, 1e300, -1e300, Long.MAX_VALUE,
          Long.MIN_VALUE, Int.MAX_VALUE.toLong() + 2, true, JSONArray(), JSONObject(),
          JSONArray(listOf("a", 1)), JSONObject(mapOf("k" to "v")), "Ω".repeat(10_000),
      )

  private object Removed

  /** [root] with the value at every path replaced, one at a time, by each wrong value (and removed). */
  fun everyMutation(root: JSONObject): List<String> {
    val out = mutableListOf<String>()
    fun visit(path: List<Any>) {
      when (val node = at(root, path)) {
        is JSONObject -> node.keys().asSequence().toList().sorted().forEach { visit(path + it) }
        is JSONArray -> for (i in 0 until node.length()) visit(path + i)
      }
      if (path.isEmpty()) return
      for (wrong in wrongValues + Removed) {
        val copy = JSONObject(root.toString())
        replace(copy, path, wrong)
        out += copy.toString()
      }
    }
    visit(emptyList())
    return out
  }

  private fun at(node: Any?, path: List<Any>): Any? {
    var n = node
    for (p in path) {
      n =
          when {
            n is JSONObject && p is String -> n.opt(p)
            n is JSONArray && p is Int -> n.opt(p)
            else -> return null
          }
    }
    return n
  }

  private fun replace(root: JSONObject, path: List<Any>, value: Any) {
    val parent = at(root, path.dropLast(1))
    when (val last = path.last()) {
      is String ->
          (parent as JSONObject).apply { if (value === Removed) remove(last) else put(last, value) }
      is Int ->
          (parent as JSONArray).apply { if (value === Removed) remove(last) else put(last, value) }
    }
  }

  /** [json] with every value under one of [keys], at any depth, set to [value]. */
  fun replacingAll(json: Any, keys: Set<String>, value: Any): Any =
      when (json) {
        is JSONObject ->
            JSONObject().also { out ->
              for (k in json.keys()) {
                out.put(k, if (k in keys) value else replacingAll(json.get(k), keys, value))
              }
            }
        is JSONArray -> JSONArray().also { out -> for (i in 0 until json.length()) out.put(replacingAll(json.get(i), keys, value)) }
        else -> json
      }
}
