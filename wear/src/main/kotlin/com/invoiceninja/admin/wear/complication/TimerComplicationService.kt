package com.invoiceninja.admin.wear.complication

import android.content.Context
import android.graphics.drawable.Icon
import android.util.Log
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicInstant
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationText
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.CountUpTimeReference
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.MonochromaticImage
import androidx.wear.watchface.complications.data.NoDataComplicationData
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.RangedValueComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.data.SmallImage
import androidx.wear.watchface.complications.data.SmallImageComplicationData
import androidx.wear.watchface.complications.data.SmallImageType
import androidx.wear.watchface.complications.data.TimeDifferenceComplicationText
import androidx.wear.watchface.complications.data.TimeDifferenceStyle
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.SuspendingComplicationDataSourceService
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.model.FaceModel
import com.invoiceninja.admin.wear.model.FaceView
import com.invoiceninja.admin.wear.model.Words
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.notify.WristNotifier
import com.invoiceninja.admin.wear.ui.NinjaPainter
import com.invoiceninja.admin.wear.ui.Texts
import java.time.Instant
import java.util.concurrent.TimeUnit

/**
 * The four complication types (DESIGN § Complications): SHORT_TEXT,
 * RANGED_VALUE, LONG_TEXT and SMALL_IMAGE, from [FaceModel]. Every tap opens
 * the app on the screen for its state. Pushed at state changes
 * (WristSurfaces), never polled; a request that can't be answered is "no
 * data", never a crash on the face.
 */
class TimerComplicationService : SuspendingComplicationDataSourceService() {
  override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationData? =
      try {
        val wrist = Wrist.get(this)
        val now = wrist.now()
        val state = wrist.state(now)
        val words = (state as? WristState.Ready)?.words ?: Words()
        val texts = Texts(this, words)
        val face = FaceModel.of(state, now, { texts.since(it, now) }, texts::time)
        build(this, request.complicationType, face, now)
      } catch (e: Exception) {
        Log.w("TimerComplication", "Not answered", e)
        NoDataComplicationData()
      }

  override fun getPreviewData(type: ComplicationType): ComplicationData? {
    val face =
        FaceView(
            FaceView.Look.AWAKE,
            countingFrom = System.currentTimeMillis() - (84 * 60_000L),
            text = "1h 24m",
            ring = FaceView.Ring(9060, 10800),
            long = "Since 9:42 AM",
            title = null,
            description = "Timer running",
        )
    return build(this, type, face, System.currentTimeMillis())
  }

  companion object {
    fun build(context: Context, type: ComplicationType, face: FaceView, now: Long): ComplicationData? {
      val tap = WristNotifier.openApp(context)
      val description = PlainComplicationText.Builder(face.description).build()
      val text: ComplicationText =
          face.countingFrom?.let {
            TimeDifferenceComplicationText.Builder(TimeDifferenceStyle.SHORT_DUAL_UNIT, CountUpTimeReference(Instant.ofEpochMilli(it)))
                .setMinimumTimeUnit(TimeUnit.MINUTES)
                .build()
          } ?: PlainComplicationText.Builder(face.text).build()
      val image = MonochromaticImage.Builder(icon(face.look)).build()
      return when (type) {
        ComplicationType.SHORT_TEXT ->
            ShortTextComplicationData.Builder(text, description).setMonochromaticImage(image).setTapAction(tap).build()
        ComplicationType.LONG_TEXT ->
            LongTextComplicationData.Builder(PlainComplicationText.Builder(face.long).build(), description)
                .setTitle(PlainComplicationText.Builder(face.title ?: face.text).build())
                .setMonochromaticImage(image)
                .setTapAction(tap)
                .build()
        ComplicationType.RANGED_VALUE -> {
          val ring = face.ring ?: FaceView.Ring(0, 1)
          val max = ring.max.coerceAtLeast(1).toFloat()
          val value = ring.value.coerceIn(0, ring.max).toFloat()
          val builder =
              ring.countingFrom?.let { from ->
                val seconds =
                    DynamicInstant.withSecondsPrecision(Instant.ofEpochMilli(from))
                        .durationUntil(DynamicInstant.platformTimeWithSecondsPrecision())
                        .toIntSeconds()
                        .asFloat()
                        .plus(ring.workedBefore.toFloat())
                val fallback = (ring.workedBefore + (now - from) / 1000).coerceIn(0, ring.max).toFloat()
                RangedValueComplicationData.Builder(seconds, fallback, 0f, max, description)
              } ?: RangedValueComplicationData.Builder(value, 0f, max, description)
          builder.setText(text).setMonochromaticImage(image).setTapAction(tap).build()
        }
        ComplicationType.SMALL_IMAGE ->
            SmallImageComplicationData.Builder(SmallImage.Builder(icon(face.look), SmallImageType.ICON).build(), description)
                .setTapAction(tap)
                .build()
        else -> null
      }
    }

    private fun icon(look: FaceView.Look): Icon =
        Icon.createWithBitmap(
            NinjaPainter.bitmap(
                64,
                when (look) {
                  FaceView.Look.AWAKE -> NinjaPainter.Look.AWAKE
                  FaceView.Look.DOZE -> NinjaPainter.Look.DOZE
                  FaceView.Look.WARY -> NinjaPainter.Look.WARY
                  FaceView.Look.STAMPED -> NinjaPainter.Look.STAMPED
                },
                mono = true,
            ),
        )
  }
}
