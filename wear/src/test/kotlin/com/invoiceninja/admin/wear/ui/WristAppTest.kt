package com.invoiceninja.admin.wear.ui

import androidx.activity.ComponentActivity
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import com.invoiceninja.admin.wear.Fixtures
import com.invoiceninja.admin.wear.Link
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.data.WristStore
import com.invoiceninja.admin.wear.model.PhoneStatus
import com.invoiceninja.admin.wear.model.WristAction
import com.invoiceninja.admin.wear.model.Words
import java.util.TimeZone
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The whole app, navigation included, following the store: a projection that
 * arrives while it is open moves it off "Looking", and a tap goes in as a
 * command and changes the screen at once.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w227dp-h227dp-small-notlong-round-watch-xhdpi-keyshidden-nonav")
class WristAppTest {
  @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

  private val link =
      object : Link {
        override suspend fun send(action: WristAction) = false

        override suspend fun look() {}

        override suspend fun phoneStatus() = PhoneStatus.UNKNOWN

        override suspend fun latestState(): String? = null

        override suspend fun forget(ids: List<String>) {}
      }

  @Before
  fun utc() {
    TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
  }

  @Test
  fun followsTheStoreAndTakesTaps() {
    val context = compose.activity
    context.getSharedPreferences(WristStore.FILE, 0).edit().clear().commit()
    val wrist = Wrist(context, WristStore(context), link, { _, _, _ -> }, { Fixtures.NOW }, TestScope(StandardTestDispatcher()))
    compose.setContent { WristApp(wrist, Ambient()) }
    compose.onNodeWithText("Looking for your phone…").assertExists()

    val english = JSONObject(Fixtures.text("v1_watch.json")).put("strings", JSONObject(Words.ENGLISH)).toString()
    compose.runOnIdle { wrist.onProjection(english) }
    compose.waitForIdle()
    compose.onNodeWithText("Your timers are here").assertExists()
    compose.onNodeWithText("Done").performClick()
    compose.waitForIdle()
    compose.onNodeWithText("Homepage hero redesign").assertExists()

    compose.onNodeWithContentDescription("Stop Homepage hero redesign").performClick()
    compose.waitForIdle()
    // Under the crown, below Undo Stop.
    compose.onNodeWithTag("root").performScrollToNode(hasText("Change end time"))
    compose.onNodeWithText("Change end time").assertExists()
    assertEquals(listOf("stop"), wrist.store.actions.map { it.kind })
  }
}
