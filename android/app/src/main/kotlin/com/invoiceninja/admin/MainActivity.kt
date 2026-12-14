package com.invoiceninja.admin

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import androidx.activity.enableEdgeToEdge
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.invoiceninja.admin.homewidgets.TimerNotificationChannel
import java.io.File
import org.json.JSONArray

/**
 * A `FragmentActivity` because `local_auth` needs one.
 *
 * Also the receiving end of the two engine-free trampolines —
 * [ShareReceiverActivity] (files shared in, invoiceninja/app#173) and
 * [DeepLinkReceiverActivity] (deep links). Each arrives as a launcher-shaped
 * intent carrying a [Handoff] token — on the launching intent for a cold start,
 * through [onNewIntent] for a running app. The token is claimed into
 * [Handoff]'s queues, which Dart pulls over `invoice_ninja/share_intake`
 * (`AppShareIntake`) and `invoice_ninja/deep_links` (`AppDeepLinks`). Pull, not
 * push: it never matters whether Dart was listening yet when the intent came in.
 *
 * Exported, so anything can start it with any extras, and
 * `FlutterFragmentActivity` reads its launch configuration from them — the
 * initial `route` (which would replace the restored location and bypass
 * `DeepLinkRouter`), a cached engine id, `dart_entrypoint_args`, and some
 * twenty engine flags through `FlutterShellArgs.fromIntent` (software
 * rendering, the Impeller toggle, trace-to-file…). This app sets none of them,
 * so every intent is stripped of all its extras before the superclass sees it
 * ([sanitize]). That also keeps the token read the only one, and makes it
 * safe: before API 33 any extras read unparcels the whole bundle, and a forged
 * unknown Parcelable would crash the running app.
 */
class MainActivity : FlutterFragmentActivity() {

  private companion object {
    /** Same name as `AppShareIntake.kChannel`. */
    const val SHARE_CHANNEL = "invoice_ninja/share_intake"

    /** Same name as `AppDeepLinks.kChannel`. */
    const val LINK_CHANNEL = "invoice_ninja/deep_links"

    /** Same name as `appSettingsChannel` (`document_capture.dart`). */
    const val APP_SETTINGS_CHANNEL = "invoice_ninja/app_settings"

    /** Same name as `kAppIdentityChannel` (`passkey_readiness.dart`). */
    const val APP_IDENTITY_CHANNEL = "invoice_ninja/app_identity"

    /** Same folder as `ShareReceiverActivity` / `SharedIntakeFiles.kFolderName`. */
    const val INTAKE_FOLDER = "shared_intake"
  }

  private var shareChannel: MethodChannel? = null
  private var linkChannel: MethodChannel? = null
  private var appSettingsChannel: MethodChannel? = null
  private var appIdentityChannel: MethodChannel? = null
  private var timerNotificationChannel: TimerNotificationChannel? = null

  /** Whether the engine was already running Dart when this activity adopted it. */
  private var adoptedRunning = false

  /**
   * Whether this activity took a hold on [AppEngine] — so only a hold it took
   * is given back. An activity destroyed before its fragment attached never
   * took one, and handing back another instance's would destroy the engine
   * under it.
   */
  private var holdsEngine = false

  /**
   * The app's one engine ([AppEngine]), shared with the timer notification's
   * drain: one a drain started is adopted, never a second one made. Not
   * destroyed with the fragment (an engine the host provides never is);
   * [onDestroy] hands it back.
   */
  override fun provideFlutterEngine(context: android.content.Context): FlutterEngine {
    val engine = AppEngine.forActivity(this)
    holdsEngine = true
    adoptedRunning = engine.dartExecutor.isExecutingDart
    return engine
  }

  override fun onDestroy() {
    super.onDestroy()
    if (holdsEngine) {
      holdsEngine = false
      AppEngine.activityGone(isChangingConfigurations)
    }
  }

  override fun onRequestPermissionsResult(
      requestCode: Int,
      permissions: Array<out String>,
      grantResults: IntArray,
  ) {
    if (timerNotificationChannel?.onPermissionResult(requestCode, grantResults) == true) return
    super.onRequestPermissionsResult(requestCode, permissions, grantResults)
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    val token = sanitize(intent)
    // A recreation or a relaunch from Recents re-delivers an intent whose token
    // was already claimed (or was minted by a process that has since died):
    // `claim` finds nothing. The guards just skip the lookup.
    if (savedInstanceState == null && !launchedFromHistory(intent)) {
      Handoff.claim(token)
    }
    // Edge to edge on every version, as Android 15+ already forces for a
    // target SDK of 35+ (Play flags an app that does not opt in). The bars go
    // transparent and the content draws under them; Flutter hands the insets
    // to the widgets as `MediaQuery.viewPadding`, and `enableAndroidEdgeToEdge`
    // in `main.dart` keeps the engine from undoing it on resume
    // (docs/android-edge-to-edge.md).
    enableEdgeToEdge()
    super.onCreate(savedInstanceState)
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    val messenger = flutterEngine.dartExecutor.binaryMessenger
    shareChannel =
        MethodChannel(messenger, SHARE_CHANNEL).apply {
          setMethodCallHandler { call, result ->
            when (call.method) {
              "takeShares" -> result.success(takeShares())
              else -> result.notImplemented()
            }
          }
        }
    linkChannel =
        MethodChannel(messenger, LINK_CHANNEL).apply {
          setMethodCallHandler { call, result ->
            when (call.method) {
              "takeLinks" -> result.success(Handoff.drainLinks())
              else -> result.notImplemented()
            }
          }
        }
    // The origins this install presents to a passkey relying party
    // (docs/passkeys.md): the app checks the server lists one before it opens
    // the OS sheet, so a build signed with a key the server does not trust
    // never spends a login-lockout strike.
    appIdentityChannel =
        MethodChannel(messenger, APP_IDENTITY_CHANNEL).apply {
          setMethodCallHandler { call, result ->
            when (call.method) {
              "apkKeyHashes" -> result.success(apkKeyHashes())
              else -> result.notImplemented()
            }
          }
        }
    // The home-screen widgets' snapshot and queued commands (HomeWidgetBridge)
    // live on the engine itself (AppEngine), since a drain has no activity.
    // The timer notification's permission and settings need this activity.
    timerNotificationChannel = TimerNotificationChannel(this, messenger)
    if (adoptedRunning) {
      // Dart booted before this activity (a drain, or a recreation): a link
      // or a share claimed in onCreate has nobody pulling it, so say so.
      shareChannel?.invokeMethod("sharesAvailable", null)
      linkChannel?.invokeMethod("linksAvailable", null)
    }
    // A camera permission refused for good ("Don't ask again") can only be
    // switched back on from this app's page in the system settings, and no URL
    // reaches it — the toast's Settings action lands here.
    appSettingsChannel =
        MethodChannel(messenger, APP_SETTINGS_CHANNEL).apply {
          setMethodCallHandler { call, result ->
            when (call.method) {
              "openAppSettings" ->
                  try {
                    startActivity(
                        Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", packageName, null),
                        ),
                    )
                    result.success(null)
                  } catch (e: android.content.ActivityNotFoundException) {
                    result.error("unavailable", e.message, null)
                  }
              else -> result.notImplemented()
            }
          }
        }
  }

  /**
   * Unpadded base64url SHA-256 of each certificate this install is signed
   * with now — what Credential Manager puts after `android:apk-key-hash:`.
   * Current signers only, never the rotation history: the origin is the
   * current signer's, so a server listing only a retired one must fail the
   * pre-check, not the sign-in. Empty below API 28, where Credential Manager
   * has no passkeys anyway.
   */
  private fun apkKeyHashes(): List<String> {
    if (android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.P) return emptyList()
    return try {
      val signing =
          packageManager
              .getPackageInfo(packageName, android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES)
              .signingInfo ?: return emptyList()
      signing.apkContentsSigners
          .orEmpty()
          .toList()
          .map { cert ->
            android.util.Base64.encodeToString(
                java.security.MessageDigest.getInstance("SHA-256").digest(cert.toByteArray()),
                android.util.Base64.URL_SAFE or android.util.Base64.NO_PADDING or android.util.Base64.NO_WRAP,
            )
          }
          .distinct()
    } catch (e: Exception) {
      emptyList()
    }
  }

  override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
    shareChannel?.setMethodCallHandler(null)
    shareChannel = null
    linkChannel?.setMethodCallHandler(null)
    linkChannel = null
    appSettingsChannel?.setMethodCallHandler(null)
    appSettingsChannel = null
    appIdentityChannel?.setMethodCallHandler(null)
    appIdentityChannel = null
    timerNotificationChannel?.dispose()
    timerNotificationChannel = null
    super.cleanUpFlutterEngine(flutterEngine)
  }

  override fun onNewIntent(intent: Intent) {
    val token = sanitize(intent)
    // Before the claim, so plugins (`app_links`) still see every intent.
    super.onNewIntent(intent)
    if (launchedFromHistory(intent)) return
    val kind = Handoff.claim(token) ?: return
    setIntent(intent)
    when (kind) {
      Handoff.Kind.SHARE -> shareChannel?.invokeMethod("sharesAvailable", null)
      Handoff.Kind.LINK -> linkChannel?.invokeMethod("linksAvailable", null)
    }
  }

  /**
   * The [Handoff] token on [intent], if any, after removing every extra from
   * it — in place, before `FlutterFragmentActivity` reads it. The read can
   * throw on a forged bundle (before API 33 it unparcels everything); that is
   * just no token. `replaceExtras` drops the bundle without unparcelling it.
   */
  private fun sanitize(intent: Intent?): String? {
    if (intent == null) return null
    val token = runCatching { intent.getStringExtra(Handoff.EXTRA_TOKEN) }.getOrNull()
    // A reminder's tap or button keeps the few plain fields the notifications
    // plugin reads its response from (ReminderIntentExtras); nothing else.
    val reminder = ReminderIntentExtras.from(intent)
    intent.replaceExtras(null as Bundle?)
    for ((key, value) in reminder) {
      when (value) {
        is String -> intent.putExtra(key, value)
        is Int -> intent.putExtra(key, value)
        is Boolean -> intent.putExtra(key, value)
      }
    }
    return token
  }

  private fun launchedFromHistory(intent: Intent?): Boolean =
      intent != null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0

  /**
   * Every claimed share's files. A path outside `filesDir/shared_intake` is
   * dropped to "unreadable" — only [ShareReceiverActivity]'s own copies ever
   * belong there, and nothing else may be attached and uploaded.
   */
  private fun takeShares(): List<Map<String, String?>> {
    val root = runCatching { File(filesDir, INTAKE_FOLDER).canonicalFile }.getOrNull()
    val out = mutableListOf<Map<String, String?>>()
    for (share in Handoff.drainShares()) {
      val entries = runCatching { JSONArray(share) }.getOrNull() ?: continue
      for (i in 0 until entries.length()) {
        val entry = entries.optJSONObject(i) ?: continue
        var path = entry.optString("path", "")
        var issue: String? = if (entry.has("issue")) entry.optString("issue") else null
        if (path.isNotEmpty() && !isInside(root, path)) {
          path = ""
          issue = "unreadable"
        }
        out.add(mapOf("path" to path, "name" to entry.optString("name", ""), "issue" to issue))
      }
    }
    return out
  }

  private fun isInside(root: File?, path: String): Boolean {
    if (root == null) return false
    val file = runCatching { File(path).canonicalFile }.getOrNull() ?: return false
    return file.path.startsWith(root.path + File.separator)
  }
}
