package com.invoiceninja.admin.homewidgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Typeface
import android.widget.RemoteViews
import com.invoiceninja.admin.R

/**
 * Business snapshot. Small: one figure (Outstanding by default) with its
 * caption. Medium and up: Outstanding as the hero, its "4 unpaid · 2 past due"
 * line, and one plain period line with its trend. Each region opens its own
 * list.
 */
class SnapshotWidgetProvider : BaseWidgetProvider() {
  override val kind = HomeWidgets.KIND_SNAPSHOT

  /**
   * The caption's two parts ("4 unpaid", "⚠ 2 past due · $3.1K"): beside
   * each other when they fit on one line, one under the other when they
   * don't and [twoLines] says there is room. [options] run from the fullest
   * to the shortest, so what goes first is the least of it, whole — never
   * the end of whatever was longest.
   */
  internal data class Caption(val first: String, val second: String, val stacked: Boolean) {
    val lines
      get() = if (stacked) 2 else if (first.isEmpty() && second.isEmpty()) 0 else 1
  }

  companion object {
    /** At or above this width the widget shows the period row as well, when it is tall enough. */
    private const val MEDIUM_WIDTH_DP = 220

    /**
     * The hero's size range. Medium's floor keeps Outstanding half again the
     * size of the 16sp period amount, so it always reads as the figure; small
     * has nothing to compete with and may go lower on a short widget.
     */
    private const val HERO_MAX_SP = 30
    private const val HERO_MIN_MEDIUM_SP = 24
    private const val HERO_MIN_SMALL_SP = 20

    /** The past-due bar with its gap above (4dp + 4dp), and its resolution. */
    private const val BAR_DP = 8f
    private const val BAR_MAX = 1000

    /**
     * [share] of the bar, never rounded down to nothing: a sliver past due is
     * still past due, and an empty bar would say none is.
     */
    internal fun barProgress(share: Double): Int {
      val p = Math.round(share.coerceIn(0.0, 1.0) * BAR_MAX).toInt()
      return if (share > 0 && p == 0) 1 else p
    }

    internal fun caption(
        options: List<Pair<String, String>>,
        twoLines: Boolean,
        fits: (String) -> Boolean,
    ): Caption {
      for ((first, second) in options) {
        if (fits(listOf(first, second).filter { it.isNotEmpty() }.joinToString(SEPARATOR))) {
          return Caption(first, second, stacked = false)
        }
        if (twoLines && first.isNotEmpty() && second.isNotEmpty() && fits(first) && fits(second)) {
          return Caption(first, second, stacked = true)
        }
      }
      val (first, second) = options.lastOrNull() ?: ("" to "")
      return Caption(first, second, stacked = false)
    }

    /** Ends on a no-break space: a TextView may drop an ordinary one at its end. */
    private const val SEPARATOR = " ·\u00A0"

    fun render(context: Context, manager: AppWidgetManager, ids: IntArray) {
      val snapshot = WidgetStore.readSnapshot(context)
      for (id in ids) {
        val settings = WidgetSettings.load(context, id)
        val lockScreen = onLockScreen(manager, id)
        manager.updateAppWidget(
            id,
            layouts(context, manager, id) { width, height ->
              draw(context, snapshot, settings, id, width, height, lockScreen)
            },
        )
      }
    }

    /** The widget at one size, in dp. */
    internal fun draw(
        context: Context,
        snapshot: WidgetSnapshot?,
        settings: WidgetSettings,
        id: Int,
        width: Int,
        height: Int,
        lockScreen: Boolean = false,
    ): RemoteViews =
        message(context, snapshot, settings, id, needsFigures = true, width, height)
            ?: build(context, snapshot!!, settings, id, width, height, lockScreen)

    private fun build(
        context: Context,
        snapshot: WidgetSnapshot,
        settings: WidgetSettings,
        id: Int,
        width: Int,
        height: Int,
        lockScreen: Boolean,
    ): RemoteViews {
      val company = snapshot.company(settings.companyId)!!
      val figures = company.figures ?: return notLoaded(context, snapshot, company, id, width, height)
      val views = RemoteViews(context.packageName, R.layout.widget_snapshot)
      applyDirection(views, snapshot)
      val masked = settings.masks(snapshot.appLock, lockScreen)
      val period = figures.periods[settings.period]
      val contentWidth = width - 2 * paddingDp(context)
      val contentHeight = height - 2 * paddingDp(context)

      fun money(m: WidgetSnapshot.Money?, compact: Boolean): String =
          when {
            m == null -> "—"
            masked -> MASK
            compact -> m.compact
            else -> m.text
          }

      fun periodName(p: WidgetSnapshot.Period): String =
          if (HomeWidgets.periodEnded(p.endsOn)) p.name else p.label

      fun trend(f: WidgetSnapshot.Figure?): String {
        val pct = f?.deltaPct ?: return ""
        // Masked: the arrow says which way, the size would hint at the amount
        // (and a flat 0 says nothing) — as iOS.
        if (masked) return if (pct > 0) "▲" else if (pct < 0) "▼" else ""
        return when {
          pct > 0 -> "▲ $pct%"
          pct < 0 -> "▼ ${-pct}%"
          else -> "0%"
        }
      }

      fun trendColor(f: WidgetSnapshot.Figure?): Int =
          when (f?.good) {
            true -> R.color.widget_good
            false -> R.color.widget_bad
            null -> R.color.widget_ink_muted
          }

      // The period row, Payments by default: one line when it holds the label,
      // the amount and the trend; else the label on top, the rest under it.
      val periodFigure = period?.payments
      val periodLabel =
          period?.let {
            "${snapshot.string("payments", context.getString(R.string.widget_payments))} · ${periodName(it)}"
          }
      val periodFull = money(periodFigure?.amount, compact = false)
      val periodTrend = trend(periodFigure)
      val periodOneLine =
          periodLabel != null &&
              textWidthDp(context, periodLabel, 13f) + 8 +
                  textWidthDp(context, periodFull, 16f, MEDIUM) +
                  (if (periodTrend.isEmpty()) 0f else 6 + textWidthDp(context, periodTrend, 13f)) <=
                  contentWidth
      val periodRowDp =
          if (period == null) 0f
          else
              4 + 8 +
                  (if (periodOneLine) maxOf(lineDp(context, 13f), lineDp(context, 16f, typeface = MEDIUM))
                  else lineDp(context, 13f) + lineDp(context, 16f, typeface = MEDIUM))

      val labelDp = lineDp(context, 13f)
      val captionLineDp = lineDp(context, 13f)
      val footerDp = lineDp(context, 11f)
      fun heroDp(sp: Int) = lineDp(context, sp.toFloat(), fontPadding = false, typeface = Typeface.DEFAULT_BOLD)
      // Medium: the period row joins, and the hero keeps at least its medium
      // floor — narrower or shorter than that, the widget stays small.
      val medium =
          width >= MEDIUM_WIDTH_DP &&
              labelDp + 2 + heroDp(HERO_MIN_MEDIUM_SP) + captionLineDp + periodRowDp + footerDp <=
                  contentHeight

      // Small, a period figure chosen: the hero is that figure.
      val heroFigure =
          if (!medium && settings.figure != WidgetSettings.FIGURE_OUTSTANDING && period != null) {
            when (settings.figure) {
              WidgetSettings.FIGURE_INVOICES -> period.invoices to "invoices"
              WidgetSettings.FIGURE_EXPENSES -> period.expenses to "expenses"
              else -> period.payments to "payments"
            }
          } else null

      // One launcher row (the widget resizes down to 40dp): too short for the
      // small layout even with its padding squeezed, so the whole widget is
      // one line — label, amount, and the one thing that matters next.
      val smallNeedDp = labelDp + 2 + heroDp(HERO_MIN_SMALL_SP) + captionLineDp + footerDp
      val oneLine = !medium && smallNeedDp > height - 8

      val outstanding = figures.outstanding
      // The past-due bar: small, Outstanding hero, and only where it fits
      // without pushing the hero under its floor.
      val barShare =
          outstanding?.pastDueShare?.takeIf {
            !medium && !oneLine && heroFigure == null && smallNeedDp + BAR_DP <= height - 8
          }
      show(views, R.id.past_due_bar, barShare != null)
      if (barShare != null) {
        views.setProgressBar(R.id.past_due_bar, BAR_MAX, barProgress(barShare), false)
      }
      var heroFull: String
      var heroCompact: String
      // The caption's parts, fullest first, and the colour of each.
      val captions = mutableListOf<Pair<String, String>>()
      var firstColor = R.color.widget_ink_muted
      var secondColor = R.color.widget_ink_muted
      // The one-line form's parts: "Outstanding", "$12.4K", "⚠ 2 past due".
      var lineLabel: String
      var lineTail = ""
      var lineTailColor = R.color.widget_ink_muted
      var lineRoute: String

      if (heroFigure != null) {
        val (fig, key) = heroFigure
        val fallback =
            when (key) {
              "invoices" -> R.string.widget_invoices
              "expenses" -> R.string.widget_expenses
              else -> R.string.widget_payments
            }
        // Just the figure's name, so it never truncates; the period goes in
        // the caption, after the trend: "▲ 8% · This Month".
        lineLabel = snapshot.string(key, context.getString(fallback))
        views.setTextViewText(R.id.label, lineLabel)
        heroFull = money(fig?.amount, compact = true)
        heroCompact = heroFull
        val trendText = trend(fig)
        val name = periodName(period!!)
        captions += trendText to name
        captions += "" to name
        firstColor = trendColor(fig)
        lineTail = trendText.ifEmpty { name }
        if (trendText.isNotEmpty()) lineTailColor = firstColor
        lineRoute = "/$key"
        views.setOnClickPendingIntent(
            R.id.hero,
            HomeWidgets.link(context, "/$key", company.id, id * 100 + 1),
        )
      } else {
        // Converted from several currencies: say into which ("in USD").
        val inCurrency = figures.inCurrency
        val outstandingLabel =
            snapshot.string("outstanding", context.getString(R.string.widget_outstanding))
        val labels =
            if (inCurrency.isEmpty()) listOf(outstandingLabel)
            else
                listOf(
                    "$outstandingLabel · " +
                        HomeWidgets.fill(
                            snapshot.string("widget_in_currency", "in :currency"),
                            mapOf("currency" to inCurrency),
                        ),
                    // Large text: the currency outlasts the "in", and the
                    // word Outstanding outlasts both.
                    "$outstandingLabel · $inCurrency",
                    outstandingLabel,
                )
        val label = labels.firstOrNull { fitSp(context, it, 13f, contentWidth, minSp = 11f) != null } ?: outstandingLabel
        views.setTextViewText(R.id.label, label)
        setTextSizeSp(
            views,
            R.id.label,
            fitSp(context, label, 13f, contentWidth, minSp = NOTE_MIN_SP) ?: NOTE_MIN_SP,
        )
        heroFull = money(outstanding?.amount, compact = !medium)
        heroCompact = money(outstanding?.amount, compact = true)
        lineLabel = outstandingLabel
        lineRoute = "/invoices?filter=unpaid"
        // "4 unpaid" muted; only the past-due part, "⚠ 2 past due · $3.1K",
        // in the past-due colour — the count of what is merely unpaid is not
        // an alarm.
        outstanding?.let {
          val unpaid =
              HomeWidgets.fill(
                  snapshot.string(
                      "unpaid_count_label",
                      context.getString(R.string.widget_unpaid_count),
                  ),
                  mapOf("count" to "${it.unpaidCount}"),
              )
          val late = it.pastDueCount
          if (late != null && late > 0) {
            val count = if (it.pastDueExact) "$late" else "$late+"
            val text =
                HomeWidgets.PAST_DUE_GLYPH +
                    HomeWidgets.fill(
                        snapshot.string(
                            "past_due_count_label",
                            context.getString(R.string.widget_past_due_count),
                        ),
                        mapOf("count" to count),
                    )
            it.pastDueAmount?.let { a -> captions += unpaid to "$text · ${money(a, true)}" }
            captions += unpaid to text
            captions += "" to text
            secondColor = R.color.widget_bad
            // One line has room for the count only: "⚠ 2 past due".
            lineTail = text
            lineTailColor = R.color.widget_bad
            lineRoute = "/invoices?filter=past_due"
          } else {
            captions += unpaid to ""
            lineTail = unpaid
          }
        }
        // Outstanding opens the unpaid invoices; its caption, led by the
        // past-due count, the past-due ones — what the dashboard opens.
        views.setOnClickPendingIntent(
            R.id.hero,
            HomeWidgets.link(context, "/invoices?filter=unpaid", company.id, id * 100 + 1),
        )
        for (v in listOf(R.id.caption, R.id.caption_below)) {
          views.setOnClickPendingIntent(
              v,
              HomeWidgets.link(
                  context,
                  if ((outstanding?.pastDueCount ?: 0) > 0) "/invoices?filter=past_due"
                  else "/invoices?filter=unpaid",
                  company.id,
                  id * 100 + 2,
              ),
          )
        }
      }

      // The hero takes what the other lines leave, up to 30sp, and never below
      // its floor for want of height. The caption gets its second line, then
      // the footer its own, only when the hero can spare it.
      val minSp = if (medium) HERO_MIN_MEDIUM_SP else HERO_MIN_SMALL_SP
      val fixed =
          labelDp + 2 + footerDp + (if (medium) periodRowDp else 0f) + (if (barShare != null) BAR_DP else 0f)
      val caption =
          caption(captions, twoLines = contentHeight - fixed - 2 * captionLineDp >= heroDp(minSp)) {
            textWidthDp(context, it, 13f) <= contentWidth - 1
          }
      val captionDp = caption.lines * captionLineDp
      show(views, R.id.caption, caption.lines > 0)
      val beside = caption.second.isNotEmpty() && !caption.stacked
      views.setTextViewText(
          R.id.caption_first,
          if (beside && caption.first.isNotEmpty()) caption.first + SEPARATOR else caption.first,
      )
      views.setTextViewText(R.id.caption_second, if (beside) caption.second else "")
      views.setTextViewText(R.id.caption_below, caption.second)
      show(views, R.id.caption_below, caption.stacked)
      HomeWidgets.textColor(context, views, R.id.caption_first, firstColor)
      HomeWidgets.textColor(context, views, R.id.caption_second, secondColor)
      HomeWidgets.textColor(context, views, R.id.caption_below, secondColor)

      // Footer: whose figures (only when there is a choice) and how old.
      val fetchedAt = figures.fetchedAt
      val stale =
          fetchedAt == null ||
              System.currentTimeMillis() - fetchedAt > HomeWidgets.STALE_AFTER_MS ||
              (period != null && HomeWidgets.periodEnded(period.endsOn))
      val staleHint = if (stale) HomeWidgets.staleHint(snapshot, company, context) else null
      val (footerTop, footer) =
          footer(
              company = company.name.takeIf { snapshot.companies.size > 1 },
              updated = fetchedAt?.let { HomeWidgets.updated(snapshot, it, context) },
              hint = staleHint,
              twoLines = contentHeight - fixed - captionDp - footerDp >= heroDp(HERO_MIN_MEDIUM_SP),
          ) {
            textWidthDp(context, it, 11f) <= contentWidth - 1
          }

      val heroRoom = contentHeight - fixed - captionDp - (if (footerTop != null) footerDp else 0f)
      val heroSp = (minSp..HERO_MAX_SP).lastOrNull { heroDp(it) <= heroRoom } ?: minSp
      if (masked) {
        heroFull = HERO_MASK
        heroCompact = HERO_MASK
      }
      // A full amount too wide even at the floor falls back to its compact
      // form rather than shrinking the hero past it; a compact one too wide
      // there (a large text size) does shrink, and is never cut.
      val full = fitAmount(context, listOf(heroFull), heroSp.toFloat(), contentWidth, Typeface.DEFAULT_BOLD)
      val hero =
          if (full.text == heroFull && full.sp >= minSp) full
          else fitAmount(context, listOf(heroCompact), heroSp.toFloat(), contentWidth, Typeface.DEFAULT_BOLD)
      setAmount(views, R.id.hero, hero)
      describeAmount(views, R.id.hero, snapshot, masked)

      show(views, R.id.period_row, medium && period != null)
      if (medium && period != null) {
        show(views, R.id.period_label_top, !periodOneLine)
        show(views, R.id.period_label, periodOneLine)
        views.setTextViewText(if (periodOneLine) R.id.period_label else R.id.period_label_top, periodLabel)
        // Stacked, the amount comes first and the trend goes when both don't fit.
        val texts = listOf(periodFull, money(periodFigure?.amount, compact = true))
        val trendDp = if (periodTrend.isEmpty()) 0f else 6 + textWidthDp(context, periodTrend, 13f)
        val withTrend = fitAmount(context, texts, 16f, contentWidth - trendDp, MEDIUM)
        val trendFits = periodOneLine || (withTrend.sp == 16f && withTrend.text in texts)
        setAmount(
            views,
            R.id.period_amount,
            when {
              periodOneLine -> WidgetAmount(periodFull, 16f)
              trendFits -> withTrend
              else -> fitAmount(context, texts, 16f, contentWidth, MEDIUM)
            },
        )
        describeAmount(views, R.id.period_amount, snapshot, masked)
        views.setTextViewText(R.id.period_trend, periodTrend)
        show(views, R.id.period_trend, periodTrend.isNotEmpty() && trendFits)
        HomeWidgets.textColor(context, views, R.id.period_trend, trendColor(periodFigure))
        views.setOnClickPendingIntent(
            R.id.period_row,
            HomeWidgets.link(context, "/payments", company.id, id * 100 + 3),
        )
      }

      if (oneLine) {
        // The amount whatever else has to go: then its label, then what
        // matters next — a stale widget's hint first, where the footer would be.
        fun dp(text: String) = textWidthDp(context, text, 13f)
        val figure = if (masked) MASK else heroCompact
        val amount = fitAmount(context, listOf(figure), 16f, contentWidth, Typeface.DEFAULT_BOLD)
        var left = contentWidth - 1 - textWidthDp(context, amount.text, amount.sp, Typeface.DEFAULT_BOLD)
        val labelled = dp(lineLabel) + 4 <= left
        if (labelled) left -= dp(lineLabel) + 4
        val tail = if (lineTail.isEmpty()) "" else " · $lineTail"
        val note = staleHint?.let { " · $it" }.orEmpty()
        val tailed = tail.isNotEmpty() && dp(tail) + (if (note.isEmpty()) 0f else dp(note)) <= left
        views.setTextViewText(R.id.line_label, lineLabel)
        show(views, R.id.line_label, labelled)
        setAmount(views, R.id.line_amount, amount)
        views.setTextViewText(R.id.line_tail, tail)
        HomeWidgets.textColor(context, views, R.id.line_tail, lineTailColor)
        show(views, R.id.line_tail, tailed)
        views.setTextViewText(R.id.line_note, note)
        HomeWidgets.textColor(context, views, R.id.line_note, R.color.widget_warning)
        for (v in listOf(R.id.label, R.id.hero, R.id.caption, R.id.caption_below, R.id.past_due_bar, R.id.period_row, R.id.spacer, R.id.footer_top, R.id.footer)) {
          show(views, v, false)
        }
        show(views, R.id.line, true)
        // Read whole, whatever the width left out.
        val spoken = if (masked) snapshot.string("widget_amount_hidden", "Amount hidden") else figure
        views.setContentDescription(
            R.id.line,
            listOfNotNull(lineLabel, spoken, lineTail.ifEmpty { null }, staleHint).joinToString(", "),
        )
        views.setOnClickPendingIntent(
            R.id.line,
            HomeWidgets.link(context, lineRoute, company.id, id * 100 + 1),
        )
        fitPadding(context, views, height, lineDp(context, 16f, typeface = Typeface.DEFAULT_BOLD))
        views.setOnClickPendingIntent(
            android.R.id.background,
            HomeWidgets.link(context, "/dashboard", company.id, id * 100 + 4),
        )
        return views
      }
      show(views, R.id.footer_top, footerTop != null)
      views.setTextViewText(R.id.footer_top, footerTop.orEmpty())
      views.setTextViewText(R.id.footer, footer)
      setTextSizeSp(views, R.id.footer, fitSp(context, footer, 11f, contentWidth, minSp = NOTE_MIN_SP) ?: NOTE_MIN_SP)
      HomeWidgets.textColor(context, views, R.id.footer, (if (stale) R.color.widget_warning else R.color.widget_ink_muted),
      )
      fitPadding(
          context,
          views,
          height,
          fixed + captionDp + (if (footerTop != null) footerDp else 0f) + heroDp(heroSp),
      )
      views.setOnClickPendingIntent(
          android.R.id.background,
          HomeWidgets.link(context, "/dashboard", company.id, id * 100 + 4),
      )
      return views
    }
  }
}
