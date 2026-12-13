package com.invoiceninja.admin.wear.ui

import android.content.Context
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.HapticFeedbackConstants
import android.view.View

/**
 * The wrist's haptics, at commit (DESIGN § Motion and haptics, D17): a
 * distinct shape per action so a gloved wrist can tell them apart — start
 * QUICK_RISE, stop QUICK_FALL + THUD, switch SPIN, Undo QUICK_RISE, refused
 * REJECT — each falling back to the platform's constant where the
 * primitives aren't there. Nothing buzzes for a face or tile update.
 */
object Haptics {
  enum class Kind { START, STOP, SWITCH, UNDO, REFUSED }

  fun play(context: Context, kind: Kind, view: View? = null) {
    try {
      val vibrator = vibrator(context)
      val effect = vibrator?.let { composition(it, kind) }
      if (effect != null) {
        vibrator.vibrate(effect)
        return
      }
      view?.performHapticFeedback(fallback(kind))
    } catch (e: Exception) {
      // A watch without a vibrator, or one that refuses: no buzz.
    }
  }

  private fun composition(vibrator: Vibrator, kind: Kind): VibrationEffect? {
    val primitives =
        when (kind) {
          Kind.START, Kind.UNDO -> intArrayOf(VibrationEffect.Composition.PRIMITIVE_QUICK_RISE)
          Kind.STOP ->
              intArrayOf(VibrationEffect.Composition.PRIMITIVE_QUICK_FALL, VibrationEffect.Composition.PRIMITIVE_THUD)
          Kind.SWITCH -> intArrayOf(VibrationEffect.Composition.PRIMITIVE_SPIN)
          Kind.REFUSED -> return VibrationEffect.createPredefined(VibrationEffect.EFFECT_DOUBLE_CLICK)
        }
    if (!vibrator.areAllPrimitivesSupported(*primitives)) return null
    val composition = VibrationEffect.startComposition()
    primitives.forEach { composition.addPrimitive(it) }
    return composition.compose()
  }

  private fun fallback(kind: Kind): Int =
      when (kind) {
        Kind.START, Kind.UNDO -> HapticFeedbackConstants.TOGGLE_ON
        Kind.STOP -> HapticFeedbackConstants.TOGGLE_OFF
        Kind.SWITCH -> HapticFeedbackConstants.CONFIRM
        Kind.REFUSED -> HapticFeedbackConstants.REJECT
      }

  private fun vibrator(context: Context): Vibrator? =
      context.getSystemService(VibratorManager::class.java)?.defaultVibrator?.takeIf { it.hasVibrator() }
}
