package com.invoiceninja.admin.wear.link

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log
import androidx.wear.remote.interactions.RemoteActivityHelper
import java.util.concurrent.Executors

/**
 * Open on phone (D4, DESIGN § Setup): the phone app on a task, or Play's
 * listing for a phone without it. RemoteActivityHelper asks the phone to
 * open a browsable link; the phone app handles `invoiceninja://app/...`
 * (docs/deep-links.md, the custom-scheme fallback it still parses).
 */
object RemotePhone {
  private val executor = Executors.newSingleThreadExecutor()

  const val PLAY_LISTING = "market://details?id=com.invoiceninja.admin"

  /** The deep link to a task, or to the task list. */
  fun taskLink(companyId: String?, taskId: String?): String =
      if (companyId != null && taskId != null) {
        "invoiceninja://app/tasks/${Uri.encode(taskId)}?company=${Uri.encode(companyId)}"
      } else {
        "invoiceninja://app/tasks"
      }

  fun open(context: Context, link: String) {
    try {
      val intent =
          Intent(Intent.ACTION_VIEW, Uri.parse(link)).addCategory(Intent.CATEGORY_BROWSABLE)
      RemoteActivityHelper(context.applicationContext, executor)
          .startRemoteActivity(intent)
    } catch (e: Exception) {
      Log.w("RemotePhone", "Phone not opened", e)
    }
  }
}
