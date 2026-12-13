package com.invoiceninja.admin.wear.tile

import android.graphics.Bitmap
import android.util.Log
import androidx.concurrent.futures.ResolvableFuture
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.TimelineBuilders
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.tiles.TileService
import com.google.common.util.concurrent.ListenableFuture
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.model.NextChange
import com.invoiceninja.admin.wear.ui.Haptics
import com.invoiceninja.admin.wear.ui.NinjaPainter
import java.io.ByteArrayOutputStream
import java.time.ZoneId

/** The Invoice Ninja tile: built from the one state; its taps are queued commands. */
class TimerTileService : TileService() {
  override fun onTileRequest(requestParams: RequestBuilders.TileRequest): ListenableFuture<TileBuilders.Tile> {
    // tools/check_wear_launch.sh waits for this line: the tile host bound us and asked.
    Log.i("TimerTile", "Tile requested")
    val tile =
        try {
          val wrist = Wrist.get(this)
          val now = wrist.now()
          if (TileClicks.handle(wrist, requestParams.currentState.lastClickableId, now)) {
            Haptics.play(this, if (requestParams.currentState.lastClickableId.startsWith("start")) Haptics.Kind.START else Haptics.Kind.STOP)
          }
          val state = wrist.state(now)
          val layout = TimerTile(this).layout(requestParams.deviceConfiguration, state, now)
          val next = NextChange.after(state, now, ZoneId.systemDefault())
          tile(layout, next?.let { (it - now).coerceAtLeast(1_000) } ?: 0)
        } catch (e: Exception) {
          // Never a crash for the tile host: an empty tile, asked again soon.
          Log.w("TimerTile", "Tile not built", e)
          tile(LayoutElementBuilders.Box.Builder().build(), 60_000)
        }
    return done(tile)
  }

  override fun onTileResourcesRequest(
      requestParams: RequestBuilders.ResourcesRequest,
  ): ListenableFuture<ResourceBuilders.Resources> {
    val builder = ResourceBuilders.Resources.Builder().setVersion(RESOURCES_VERSION)
    for (look in NinjaPainter.Look.values()) {
      builder.addIdToImageMapping(TimerTile.imageId(look), image(look))
    }
    return done(builder.build())
  }

  private fun tile(layout: LayoutElementBuilders.LayoutElement, freshness: Long): TileBuilders.Tile =
      TileBuilders.Tile.Builder()
          .setResourcesVersion(RESOURCES_VERSION)
          .setFreshnessIntervalMillis(freshness)
          .setTileTimeline(TimelineBuilders.Timeline.fromLayoutElement(layout))
          .build()

  private fun <T> done(value: T): ListenableFuture<T> = ResolvableFuture.create<T>().apply { set(value) }

  companion object {
    /** Bumped whenever the ninja's drawing changes. */
    const val RESOURCES_VERSION = "ninja-1"
    private const val PX = 48

    /** The ninja as an inline PNG (the renderer reads the format from the data). */
    fun image(look: NinjaPainter.Look): ResourceBuilders.ImageResource {
      val bitmap = NinjaPainter.bitmap(PX, look)
      val png = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
      return ResourceBuilders.ImageResource.Builder()
          .setInlineResource(
              ResourceBuilders.InlineImageResource.Builder()
                  .setData(png)
                  .setWidthPx(PX)
                  .setHeightPx(PX)
                  .setFormat(ResourceBuilders.IMAGE_FORMAT_UNDEFINED)
                  .build(),
          )
          .build()
    }

  }
}
