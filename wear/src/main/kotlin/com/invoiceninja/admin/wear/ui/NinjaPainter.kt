package com.invoiceninja.admin.wear.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RectF

/**
 * The ninja, as the Android timer notification draws it
 * (tools/android_status_icon/make_status_icon_test.dart, from the tray's
 * geometry in tools/tray_icons/draw.swift): the logo's envelope as solid
 * paper with the folds and the eyes cut out. One drawing for the app, the
 * tile, the complications and the notifications; one picture per state
 * (DESIGN: no timer is the doze face, running is the logo, Still on it? the
 * wary amber ninja with "?", stopped the green stamped back).
 */
object NinjaPainter {
  enum class Look {
    /** Running: the logo. */
    AWAKE,

    /** Nothing running: eyes shut. */
    DOZE,

    /** Still on it?: amber, half-closed, with "?". */
    WARY,

    /** Stopped: the green stamped back with its check. */
    STAMPED,
  }

  const val PAPER = 0xFFF5F2EA.toInt()
  const val AMBER = 0xFFF0A63A.toInt()
  const val GREEN = 0xFF1F8A4E.toInt()

  private val FLAP =
      floatArrayOf(100f, 205.7f, 123f, 214.1f, 188f, 232.3f, 281f, 256.3f, 332f, 267.4f, 383f, 256.3f, 476f, 232.3f, 541f, 214.1f, 564f, 205.7f)
  private val SIDE_LEFT = floatArrayOf(96f, 234f, 253f, 334.7f, 271f, 347.8f, 273.5f, 353f, 96f, 434f)
  private val SIDE_RIGHT = floatArrayOf(574f, 234f, 412f, 334.7f, 395f, 347.4f, 391.3f, 353f, 574f, 434f)
  private val FRONT =
      floatArrayOf(104f, 453.4f, 165f, 423.7f, 262f, 380.8f, 307f, 362.8f, 323f, 357.6f, 341f, 357.6f, 357f, 362.8f, 402f, 380.8f, 499f, 423.7f, 565f, 453.4f)
  private val VISOR =
      floatArrayOf(
          145f, 238.5f, 182f, 248f, 224.7f, 262f, 275f, 275.7f, 298f, 283.6f, 324f, 286.6f, 344f, 286.4f, 364f, 283.6f,
          389f, 275.7f, 438.5f, 262f, 498f, 248f, 520f, 238.2f, 503f, 251.3f, 452f, 284f, 400f, 317f, 377f, 332.4f,
          364f, 338.5f, 354f, 338.5f, 335f, 335.3f, 324f, 335.5f, 306f, 339f, 299f, 338.3f, 277f, 325.3f, 264.5f, 317.5f,
          211f, 283.7f, 161f, 251.3f,
      )
  private const val LEFT = 96f
  private const val RIGHT = 574f
  private const val TOP = 205.7f
  private const val BOTTOM = 453.4f

  /**
   * Draws the ninja centred in a [size] square at ([x], [y]). [eyeOpen] (0–1)
   * shuts the eyes for a wink or the doze face; [paper] tints it.
   */
  fun draw(
      canvas: Canvas,
      x: Float,
      y: Float,
      size: Float,
      look: Look,
      paper: Int = if (look == Look.WARY) AMBER else PAPER,
      eyeOpen: Float = defaultEyes(look),
      mono: Boolean = false,
  ) {
    if (look == Look.STAMPED) {
      drawStamp(canvas, x, y, size, mono)
      return
    }
    val stretch = 1.12f
    val seam = 9f
    val eye = 41f
    val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = paper }
    val clear =
        Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR) }
    val layer = canvas.saveLayer(x, y, x + size, y + size, null)
    canvas.translate(x + size / 2, y + size / 2)
    val unit = size * (22f / 24f) / (RIGHT - LEFT)
    canvas.scale(unit, unit * stretch)
    canvas.translate(-(LEFT + RIGHT) / 2, -(TOP + BOTTOM) / 2)
    canvas.clipRect(LEFT, TOP, RIGHT, BOTTOM)
    canvas.drawPath(poly(floatArrayOf(40f, 205.7f) + FLAP + floatArrayOf(630f, 205.7f)), fill)
    canvas.drawPath(poly(floatArrayOf(40f, 200f) + SIDE_LEFT + floatArrayOf(40f, 460f)), fill)
    canvas.drawPath(poly(floatArrayOf(630f, 200f) + SIDE_RIGHT + floatArrayOf(630f, 460f)), fill)
    canvas.drawPath(poly(FRONT), fill)
    canvas.drawPath(poly(VISOR), fill)
    val fold =
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
          xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR)
          style = Paint.Style.STROKE
          strokeJoin = Paint.Join.ROUND
          strokeWidth = seam
        }
    for (p in listOf(FLAP, FRONT, SIDE_LEFT, SIDE_RIGHT)) canvas.drawPath(poly(p), fold)
    fold.strokeWidth = seam * 0.4f
    canvas.drawPath(poly(VISOR), fold)
    val h = (eye * eyeOpen.coerceIn(0.08f, 1f)) / stretch
    for (cx in floatArrayOf(246f, 424f)) {
      canvas.drawOval(RectF(cx - eye, 290f - h, cx + eye, 290f + h), clear)
    }
    canvas.restoreToCount(layer)
    if (look == Look.WARY) drawQuestion(canvas, x, y, size)
  }

  fun defaultEyes(look: Look): Float =
      when (look) {
        Look.DOZE -> 0.1f
        Look.WARY -> 0.5f
        else -> 1f
      }

  /**
   * The stamped back: a green card with a white check; for a tinted
   * (monochrome) face the check is cut out, so the shape still reads.
   */
  private fun drawStamp(canvas: Canvas, x: Float, y: Float, size: Float, mono: Boolean) {
    val w = size * 22f / 24f
    val h = w * 0.58f
    val left = x + (size - w) / 2
    val top = y + (size - h) / 2
    val layer = canvas.saveLayer(x, y, x + size, y + size, null)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = if (mono) PAPER else GREEN }
    canvas.drawRoundRect(RectF(left, top, left + w, top + h), w * 0.06f, w * 0.06f, paint)
    val check =
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
          color = 0xFFFFFFFF.toInt()
          style = Paint.Style.STROKE
          strokeWidth = w * 0.09f
          strokeCap = Paint.Cap.ROUND
          strokeJoin = Paint.Join.ROUND
          if (mono) xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR)
        }
    val path =
        Path().apply {
          moveTo(left + w * 0.33f, top + h * 0.52f)
          lineTo(left + w * 0.45f, top + h * 0.72f)
          lineTo(left + w * 0.68f, top + h * 0.28f)
        }
    canvas.drawPath(path, check)
    canvas.restoreToCount(layer)
  }

  /** Still on it?'s "?" in an amber dot at the top end. */
  private fun drawQuestion(canvas: Canvas, x: Float, y: Float, size: Float) {
    val r = size * 0.17f
    val cx = x + size - r
    val cy = y + size * 0.22f
    canvas.drawCircle(cx, cy, r, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = AMBER })
    val text =
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
          color = 0xFF000000.toInt()
          textSize = r * 1.5f
          textAlign = Paint.Align.CENTER
          isFakeBoldText = true
        }
    canvas.drawText("?", cx, cy + r * 0.52f, text)
  }

  /** The ninja as a bitmap, for the tile, the complications and the notifications. */
  fun bitmap(px: Int, look: Look, paper: Int = if (look == Look.WARY) AMBER else PAPER, mono: Boolean = false): Bitmap {
    val bitmap = Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888)
    draw(Canvas(bitmap), 0f, 0f, px.toFloat(), look, if (mono) PAPER else paper, mono = mono)
    return bitmap
  }

  private fun poly(p: FloatArray): Path =
      Path().apply {
        moveTo(p[0], p[1])
        var i = 2
        while (i < p.size) {
          lineTo(p[i], p[i + 1])
          i += 2
        }
        close()
      }
}
