package com.invoiceninja.admin.homewidgets

import org.junit.Assert.assertEquals
import org.junit.Test

/** What gives way when a widget's text is too long — the pure half, at 1dp a character per sp / 10. */
class WidgetTextFitTest {
  private fun wide(text: String, sp: Float) = text.length * sp

  private fun fit(vararg texts: String, sp: Float = 20f, width: Float) =
      BaseWidgetProvider.fitAmount(texts.toList(), sp, width, ::wide)

  @Test
  fun aFigureIsWholeCompactShrunkOrADash() {
    assertEquals(WidgetAmount("$1,234.00", 20f), fit("$1,234.00", "$1.2K", width = 200f))
    assertEquals(WidgetAmount("$1.2K", 20f), fit("$1,234.00", "$1.2K", width = 110f))
    assertEquals(WidgetAmount("$1.2K", 11f), fit("$1,234.00", "$1.2K", width = 60f))
    assertEquals("—", fit("$1,234.00", "$1.2K", width = 30f).text)
  }

  private fun footer(room: Int, twoLines: Boolean, company: String? = "Oakridge", hint: String? = null) =
      BaseWidgetProvider.footer(company, "Updated 9:41", hint, twoLines) { it.length <= room }

  @Test
  fun theFootersTimeIsNeverWhatIsCut() {
    assertEquals(null to "Oakridge · Updated 9:41", footer(40, twoLines = true))
    assertEquals("Oakridge" to "Updated 9:41", footer(15, twoLines = true))
    assertEquals(null to "Updated 9:41", footer(15, twoLines = false))
    // Stale: the hint is what the footer is for.
    assertEquals("Oakridge" to "Updated 9:41 · Tap", footer(20, twoLines = true, hint = "Tap"))
    assertEquals("Updated 9:41" to "Tap to refresh", footer(14, twoLines = true, company = null, hint = "Tap to refresh"))
    assertEquals(null to "Tap to refresh", footer(14, twoLines = false, hint = "Tap to refresh"))
  }

  private val late = listOf("4 unpaid" to "2 past due · $3.1K", "4 unpaid" to "2 past due", "" to "2 past due")

  private fun caption(room: Int, twoLines: Boolean) =
      SnapshotWidgetProvider.caption(late, twoLines) { it.length <= room }

  @Test
  fun theCaptionDropsWholePartsNeverTheEndOfOne() {
    assertEquals(SnapshotWidgetProvider.Caption("4 unpaid", "2 past due · $3.1K", false), caption(40, false))
    assertEquals(SnapshotWidgetProvider.Caption("4 unpaid", "2 past due · $3.1K", true), caption(20, true))
    assertEquals(SnapshotWidgetProvider.Caption("4 unpaid", "2 past due", true), caption(12, true))
    assertEquals(SnapshotWidgetProvider.Caption("", "2 past due", false), caption(12, false))
    assertEquals(0, SnapshotWidgetProvider.caption(emptyList(), true) { true }.lines)
  }
}
