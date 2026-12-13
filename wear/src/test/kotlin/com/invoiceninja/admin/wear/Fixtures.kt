package com.invoiceninja.admin.wear

import com.invoiceninja.admin.wear.contract.Decoded
import com.invoiceninja.admin.wear.contract.Projection
import com.invoiceninja.admin.wear.contract.ProjectionCodec
import java.io.File

/** The phone's golden fixtures (test/fixtures/home_widgets), the ones its own tests write against. */
object Fixtures {
  private val dir: File =
      File(System.getProperty("wear.fixtures") ?: "../test/fixtures/home_widgets").also {
        check(it.isDirectory) { "fixtures not found at $it" }
      }

  fun text(name: String): String = File(dir, name).readText()

  fun projection(name: String = "v1_watch.json"): Projection =
      (ProjectionCodec.decode(text(name)) as Decoded.Ok).projection

  /** `writtenAt` of v1_watch.json: 2026-10-14 11:30 UTC, inside the band every time zone shares a day. */
  const val NOW = 1791977400000L
}
