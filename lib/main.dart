import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:store_services/store_services.dart';

import 'package:admin/ui/features/tasks/widgets/running_timer_pill.dart'
    show taskIdBeingEdited;
import 'package:admin/app/focus_filter_controller.dart';
import 'package:admin/app/serving_server.dart';
import 'package:admin/app/android_edge_to_edge.dart';
import 'package:admin/app/app_reload.dart';
import 'package:admin/app/background_launch.dart';
import 'package:admin/app/browser_chrome.dart';
import 'package:admin/app/purchase_notices.dart';
import 'package:admin/app/corrupt_store_boot.dart';
import 'package:admin/app/entity_links.dart';
import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/help_panel_controller.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/ui/features/help/help_shortcut_host.dart';
import 'package:admin/app/comments_inbox_controller.dart';
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/data/services/barcode_scanner.dart';
import 'package:admin/data/services/cloudflare/cloudflare_clearance.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/repositories/docuninja/docuninja_session.dart';
import 'package:admin/data/services/docuninja/docuninja_api.dart';
import 'package:admin/data/services/docuninja/docuninja_login_api.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';
import 'package:admin/ui/features/terminal/tap_to_pay_icon.dart';
import 'package:admin/app/home_widgets/home_widgets_host.dart';
import 'package:admin/app/menu_bar/menu_bar_timer_host.dart';
import 'package:admin/app/hang_reporting.dart';
import 'package:admin/app/app_deep_links.dart';
import 'package:admin/app/app_share_intake.dart';
import 'package:admin/app/debug_capture_store.dart';
import 'package:admin/app/boot_log.dart';
import 'package:admin/app/linux_package.dart';
import 'package:admin/app/secure_storage_unavailable_app.dart';
import 'package:admin/data/services/linux_secret_storage.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:timezone/data/latest_10y.dart' as tz;
import 'package:admin/app/diagnostics_log.dart';
import 'package:admin/app/downloads_folder_controller.dart';
import 'package:admin/app/after_emailing_controller.dart';
import 'package:admin/app/after_emailing_runner.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/activity_recorder.dart';
import 'package:admin/app/idle_timeout_controller.dart';
import 'package:admin/app/lock_after_inactivity_controller.dart';
import 'package:admin/app/logging.dart';
import 'package:admin/app/memory_pressure_observer.dart';
import 'package:admin/app/mobile_app_promo_controller.dart';
import 'package:admin/app/review_prompt_controller.dart';
import 'package:admin/app/welcome_controller.dart';
import 'package:admin/app/whats_new_controller.dart';
import 'package:admin/app/native_splash.dart';
import 'package:admin/app/native_window.dart';
import 'package:admin/app/native_window_theme.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/nav_state_persister.dart';
import 'package:admin/app/route_breadcrumbs.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/sentry_gate.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/sign_out_notice.dart';
import 'package:admin/app/after_saving_controller.dart';
import 'package:admin/app/print_after_saving_controller.dart';
import 'package:admin/app/show_seconds_controller.dart';
import 'package:admin/app/always_show_scrollbars_controller.dart';
import 'package:admin/app/document_thumbnails_controller.dart';
import 'package:admin/app/spell_check_controller.dart';
import 'package:admin/app/terminal_lifecycle_observer.dart';
import 'package:admin/app/system_search/system_search_host.dart';
import 'package:admin/app/assistant_lifecycle_observer.dart';
import 'package:admin/app/text_scale_controller.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/app/soft_lock_controller.dart';
import 'package:admin/app/user_activity_notification.dart';
import 'package:admin/app/user_activity_tracker.dart';
import 'package:admin/app/version.dart';
import 'package:admin/app/script_fonts.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/database_opener.dart' show sweepAbandonedStores;
import 'package:admin/data/db/db_open_exception.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/passkey_repository.dart';
import 'package:admin/data/services/passkey_readiness.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/sync_lifecycle_observer.dart';
import 'package:admin/data/services/tls/certificate_trust_seam.dart';
import 'package:admin/data/services/tls/certificate_trust_store.dart';
import 'package:admin/data/services/web_oauth.dart';
import 'package:admin/data/services/web_sign_in.dart';
import 'package:admin/domain/clients/business_card_scanner.dart';
import 'package:admin/domain/expenses/receipt_scanner.dart';
import 'package:admin/domain/tasks/pinned_timers.dart';
import 'package:admin/domain/signup_attribution.dart';
import 'package:admin/domain/upgrade/purchase_delivery.dart'
    show PurchaseResumeObserver;
import 'package:admin/domain/upgrade/client_usage.dart';
import 'package:admin/domain/upgrade/purchase_offer.dart';
import 'package:admin/domain/upgrade/store_build.dart';
import 'package:admin/l10n/company_labels_scope.dart';
import 'package:admin/ui/core/widgets/private_notes_callout.dart';
import 'package:admin/app/legacy_material_theme.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/l10n/supported_locales.dart';
import 'package:admin/ui/features/assistant/assistant_return.dart';
import 'package:admin/ui/features/auth/views/soft_lock_host.dart';
import 'package:admin/ui/features/shell/widgets/window_frame.dart';
import 'package:admin/ui/core/list/list_column_widths.dart';
import 'package:admin/ui/core/list/list_density_scope.dart';
import 'package:admin/ui/core/widgets/call_log_prompter.dart';
import 'package:admin/ui/core/widgets/cloudflare_tunnel_view.dart';
import 'package:admin/ui/core/widgets/in_scrollbar.dart';
import 'package:admin/ui/core/widgets/laid_out_traversal_policy.dart';
import 'package:admin/ui/core/widgets/release_error_widget.dart';
import 'package:admin/ui/core/widgets/shortcut_hint_overlay.dart';
import 'package:admin/ui/core/widgets/toast_host.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/reports/state/report_handoff_controller.dart';
import 'package:admin/ui/features/settings/state/settings_reveal_controller.dart';
import 'package:admin/ui/features/boot/local_data_unavailable_app.dart';
import 'package:admin/ui/features/boot/local_data_recovery_notice.dart';
import 'package:admin/ui/features/boot/unsaved_drafts_notice.dart';
import 'package:admin/data/db/salvage.dart';
import 'package:admin/ui/core/fold_geometry.dart';

/// Bootstrap entry point.
///
/// Order:
///   1. ensureInitialized + logging
///   2. Open Drift (with `.broken.<ts>` recovery)
///   3. Build Services (DI graph) and restore any persisted session
///   4. Read persisted nav state so the app reopens where it left off
///   5. Run the app — the router watches `AuthRepository.credentials` and
///      flips between `/login` and the authenticated shell on its own.
///
/// [args] carries [kTimerDrainLaunchArg] when Android's timer notification
/// started the engine only to drain a Stop (docs/timer-everywhere.md): then
/// the foreground work waits for the app to be opened.
Future<void> main([List<String> args = const []]) async {
  final forDrain = launchedForDrain(args);
  Future<void> bootstrap() => _bootstrap(forDrain: forDrain);
  // Wrap everything past `ensureInitialized` in `runZonedGuarded` so async
  // errors that escape the Flutter tree (timers, untracked Futures) hit our
  // diagnostics log AND the in-memory debug-capture ring. The diagnostics log
  // is debug-only; the capture store lives in release too so the hidden Debug
  // Panel can show what went wrong in prod when capture is enabled.
  // Sentry only in release builds with a configured DSN (mirrors v1's
  // `kReleaseMode` gate; debug/test/CI and self-hosted-without-DSN take the
  // unchanged direct path → zero behavior change there). When enabled it
  // *wraps* the existing zoned bootstrap — it doesn't replace it: the
  // diagnostics / debug-capture handler chain still composes on top, so
  // errors reach our recorders AND Sentry. Per-account opt-in is enforced
  // in `beforeSend` via `sentryShouldSend`.
  // Web is excluded for the first milestone: `sentry_flutter` on web needs
  // its own JS-SDK wiring in `web/index.html`; deferred (see plan). Web
  // takes the unchanged direct `runZonedGuarded` path → zero web behavior
  // change. Native behavior is byte-identical (the added `!kIsWeb` is a
  // const true on every native target).
  // The SDK sits behind `package:store_services` so the F-Droid build can
  // leave it out; there `runWithCrashReporting` just runs the app
  // (docs/fdroid.md).
  if (_crashReportingEnabled) {
    await runWithCrashReporting(
      dsn: Env.sentryDsn,
      release: AppVersion.kClientVersion,
      shouldSend: () => sentryShouldSend(
        reportErrors: _authForSentry?.session.value?.reportErrors ?? false,
      ),
      redact: redact,
      appRunner: () => runZonedGuarded(bootstrap, _zoneOnError),
    );
  } else {
    await runZonedGuarded(bootstrap, _zoneOnError);
  }
}

/// Whether Sentry runs: a native release build with a DSN. Read by `main`
/// and by the Windows hang reports, which send through it.
bool get _crashReportingEnabled =>
    !kIsWeb && !kDebugMode && Env.sentryDsn.isNotEmpty;

/// Shared `runZonedGuarded` error sink for both bootstrap branches (Sentry-
/// wrapped and direct). Routes escaped async errors to the diagnostics log
/// + debug-capture ring exactly as before.
void _zoneOnError(Object error, StackTrace stack) {
  // Print first, unconditionally — both sinks below are null exactly when this
  // matters most. A throw inside [_bootstrap] happens before `runApp`, so the
  // user is left on the HTML boot loader (`web/index.html`) with no Flutter
  // tree to show it; and on web `_diagnosticsLogRef` is *never* non-null
  // (`_initDiagnostics` returns null there). Without this line a fatal boot
  // error is completely invisible and an endless spinner is the only symptom —
  // which is how the demo's returning-visitor wedge went undiagnosed.
  bootLog('Uncaught zone error: $error\n$stack');
  _diagnosticsLogRef?.recordError(error, stack, context: 'runZonedGuarded');
  _debugCaptureStoreRef?.recordError(error, stack, context: 'runZonedGuarded');
}

/// Late-bound auth ref so Sentry's `beforeSend` (a closure created before
/// the DI graph exists) can read the active account's `report_errors`
/// opt-in at error time. Mirrors the [_diagnosticsLogRef] pattern; set in
/// [_bootstrap] once `Services` is built.
AuthRepository? _authForSentry;

/// Late-bound for the connection hook [installCertificateTrust] installs
/// before the DI graph exists; set in [_bootstrap] once `Services` is built.
/// Until then — and on any isolate that never builds one — a refused
/// certificate stays refused.
CertificateTrustStore? _certificateTrustRef;

/// Module-private reference so the `runZonedGuarded` error handler can reach
/// the [DiagnosticsLog] without smuggling it through a closure. Set during
/// [_bootstrap] before `runApp`; remains `null` in release builds.
DiagnosticsLog? _diagnosticsLogRef;

/// Mirror of [_diagnosticsLogRef] for the always-on debug-capture store.
/// Set during [_bootstrap]; null until then.
DebugCaptureStore? _debugCaptureStoreRef;

/// Bounds on the two boot phases that read the local database without a
/// network call of their own. Neither used to be bounded, and both sit before
/// `runApp` — so a store that stalls instead of failing took the whole app
/// down to a blank boot loader. Generous on purpose: these must only ever fire
/// on a genuinely wedged store, never on a cold, slow disk.
const _kRestoreBudget = Duration(seconds: 20);
const _kNavStateBudget = Duration(seconds: 10);

/// Longest the abandoned-store sweep waits for the first frame before it
/// starts anyway (`sweepAbandonedStores`). It is not awaited by boot either
/// way; this only keeps it from depending on a frame-timing report.
const _kStoreSweepCeiling = Duration(seconds: 5);

Future<void> _bootstrap({bool forDrain = false}) async {
  WidgetsFlutterBinding.ensureInitialized();
  // The Invoice Ninja server that served this web page, if one did
  // (docs/web-deploy.md): the sign-in uses its URL, and `?signup=true` there
  // opens the signup screen (hosted only). A synchronous read of the page.
  final servingServer = readServingServer();
  // The page's referral code and campaign tags, read first, before anything
  // can rewrite or strip the page URL, and kept in memory for the session —
  // never persisted. Sent with a sign-up (docs/signup-attribution.md). Native
  // builds have no page, so both are empty there.
  //
  // `Uri.base` is read on web only: on native it calls getcwd, which throws
  // when the app was started from a directory that has since been deleted,
  // and nothing here may throw before `runApp`.
  final signupAttribution = SignupAttribution(
    referralCode: servingServer?.referralCode ?? '',
    utm: kIsWeb ? signupUtmFrom(Uri.base, isWeb: true) : const {},
  );
  // A widget that throws while building names its error and offers Copy
  // Error, in place of the framework's blank grey box (invoiceninja/app#211).
  // Debug keeps the red screen.
  if (!kDebugMode) ErrorWidget.builder = releaseErrorWidgetBuilder;
  // Edge to edge on every Android version, not just 15+ (where the target SDK
  // forces it): Flutter's resume refresh would otherwise undo `MainActivity`'s
  // `enableEdgeToEdge()` on Android 10 (docs/android-edge-to-edge.md).
  unawaited(enableAndroidEdgeToEdge());
  // Before `Services.build` constructs the first `HttpClient`: the overrides
  // apply only to clients created after they are installed. A no-op on web,
  // where the browser owns TLS (docs/trusting-a-self-hosted-certificate.md).
  installCertificateTrust(() => _certificateTrustRef);
  initLogging();
  // Start the two localization bundles loading now, beside the database open
  // and the session restore: the first frame waits on them, and otherwise
  // they only begin once `runApp` has built the tree. Not awaited.
  Localization.prewarm();
  // IANA tzdb, for the callee's real local time beside a phone number and for
  // the outside-business-hours warning (`docs/tap-to-call.md`). Synchronous and
  // web-safe — the data is compiled-in Dart, not an asset fetch — so it costs a
  // few ms here rather than a null check at every call site. Must run before
  // any `tz.getLocation`; `contactClock` degrades to the server's fixed
  // standard-time offset if it somehow hasn't.
  //
  // `latest_10y`, not `latest_all`: 86 KB of transition data instead of 444 KB,
  // across six platforms. The only question this app asks the tzdb is "what is
  // the offset *now*", and the 10-year window is regenerated on every package
  // release, so each app release refreshes it. Switch to `latest_all` if
  // something ever needs a historical or far-future date.
  tz.initializeTimeZones();
  // Dart hot-restart preserves static fields, so without this reset the iOS
  // SplashOverlay would see `dismissed` already true on the second run and
  // skip its entry. Stripped from release builds via `assert`.
  assert(() {
    NativeSplash.dismissed.value = false;
    return true;
  }());

  // Cold-start instrumentation. Each stage logs its own duration and the
  // cumulative time-to-here so a regression in any one boot phase
  // (secure-storage key fetch, DB open, session restore, statics warm) is
  // attributable from the console without a profiler.
  //
  // Debug everywhere, and **also release on web**: a boot that never reaches
  // `runApp` leaves the user on the HTML loader with no Flutter tree and — on
  // web — no diagnostics log either, so the last stage printed is the only
  // thing that names the await which never returned. Half a dozen log lines
  // per boot is a cheap price for the one platform that can't be attached to
  // a debugger after the fact. Still compiled out of native release builds.
  final bootSw = Stopwatch()..start();
  var lastMs = 0;
  void mark(String stage) {
    if (!kDebugMode && !kIsWeb) return;
    final now = bootSw.elapsedMilliseconds;
    Logger('main.boot').info('$stage: ${now - lastMs}ms (t+${now}ms)');
    lastMs = now;
  }

  final diag = await _initDiagnostics();
  _diagnosticsLogRef = diag;
  mark('diagnostics');

  // A store found corrupt is kept, marked, while its outbox holds work a
  // reset would lose — on web, which carries nothing across a reset. Not in
  // the demo: a visitor has no work, and every load wipes it anyway.
  final corruptResetWaitsForOutbox = kIsWeb && Env.demoApiToken.isEmpty;
  // On Linux every secure-storage read goes through `LinuxSecretStorage`, which
  // falls back to the host keyring when a sandbox's Secret portal fails, and
  // remembers where the key is (docs/flatpak.md).
  final linuxSecrets = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux
      ? LinuxSecretStorage.install()
      : null;
  OpenedDatabase? openedOrNull;
  var keyringAttempts = 0;
  while (openedOrNull == null) {
    try {
      openedOrNull = await openAppDatabase(
        corruptResetWaitsForOutbox: corruptResetWaitsForOutbox,
      );
    } on KeyringUnavailableException catch (e, st) {
      // The OS secret store (keychain / keyring) is unreachable, so the
      // encrypted DB can't be opened — e.g. a sandbox whose Secret portal
      // fails, or a dismissed unlock prompt. The screen's Try again opens it
      // again in this process, so it is never a dead end; nothing was created
      // without the key (docs/flatpak.md § The keyring screen is never a dead
      // end).
      diag?.recordError(e, st, context: 'openAppDatabase: keyring unavailable');
      final retry = Completer<void>();
      runApp(
        SecureStorageUnavailableApp(
          // A new screen per attempt, so a failed retry is announced.
          key: ValueKey(keyringAttempts),
          package: detectLinuxPackage(),
          // Bounded probe by probe inside, and here as a whole: nothing in
          // front of `runApp` may wait unbounded. A timeout reads as the
          // answers that change nothing: the command stays, and the
          // app-folder option is refused.
          facts: await linuxSecrets?.facts().timeout(
            kSecretProbeBudget * 3,
            onTimeout: () => const KeyringFallbackFacts(
              sandboxed: true,
              servicePermitted: false,
              storeExists: true,
            ),
          ),
          onUseAppFolder: linuxSecrets?.useAppFolder,
          detail: e.message,
          stillFailing: keyringAttempts > 0,
          onRetry: () {
            if (!retry.isCompleted) retry.complete();
          },
        ),
      );
      await retry.future;
      keyringAttempts++;
      continue;
    } on DatabaseUnavailableException catch (e, st) {
      // The store could not be opened for a reason a reset would not fix (on
      // web, usually the app being open in another tab). It was left
      // untouched, so the user's unsynced work is still there for the next
      // attempt.
      diag?.recordError(e, st, context: 'openAppDatabase: ${e.kind.name}');
      runApp(
        LocalDataUnavailableApp(detail: dbErrorText(e.cause), kind: e.kind),
      );
      return;
    } catch (e, st) {
      // `openAppDatabase` recovers from a bad store by destroying and
      // reopening it, but that recovery can itself throw — on web a second
      // `WasmDatabase.open` timing out because a stale browser context still
      // holds the IndexedDB/OPFS lock (the forced reload Flutter's service
      // worker performs after a redeploy leaves exactly that). This branch
      // used not to exist, so the `TimeoutException` escaped `_bootstrap`,
      // `runApp` was never called, and the user sat on the HTML boot loader
      // forever with no route out but clearing site data. Boot must always
      // paint.
      diag?.recordError(e, st, context: 'openAppDatabase');
      runApp(LocalDataUnavailableApp(detail: '$e'));
      return;
    }
  }
  final opened = openedOrNull;
  mark('db-open (incl. secure-storage key)');
  if (opened.recovery case final recovery?) {
    // For the diagnostics log; the user is told by `LocalDataRecoveryNotice`
    // once the app is up. `wasReset` is false when an earlier launch's
    // salvage finished here.
    Logger('main.boot').warning(
      'Local data recovery (reset this launch: ${opened.wasReset}): $recovery',
    );
  }
  final services = Services.build(
    db: opened.db,
    diagnosticsLog: diag,
    realtimeUpdates: true,
    timedRetries: true,
    mobileAppPromote: true,
    reviewPromptAutoAsk: true,
    homeWidgets: true,
    systemSearch: true,
    storePurchases: isStoreBillingBuild,
    signupAttribution: signupAttribution,
    backgroundLaunch: forDrain,
  );
  // A launch for the timer notification's drain: what waits for the app to
  // be opened runs when it resumes (docs/timer-everywhere.md).
  final gate = services.foregroundGate;
  gate.openOnResume();
  // A Cloudflare zone that refuses the replayed clearance is served through a
  // hidden web view where this device has one (docs/cloudflare-challenge.md).
  services.cloudflare.tunnelOpener = cloudflareTunnelOpener();
  // Subscribe to the desktop runner's window pushes (fullscreen enter/exit) and
  // seed the current state. No-op off desktop; nothing downstream awaits it, so
  // it never gates the first frame.
  unawaited(NativeWindow.instance.listenForNativeEvents());
  _debugCaptureStoreRef = services.debugCaptureStore;
  _authForSentry = services.auth;
  _certificateTrustRef = services.certificateTrust;
  _installCaptureHandlers(services.debugCaptureStore);
  // Bounded and guarded: these reads share one database connection, so a
  // wedged store stalls the lot — and an unbounded, uncaught `Future.wait`
  // here meant `runApp` was never reached. Every preference controller has a
  // working default, so a failure or timeout costs the user their
  // *preferences* for this launch, never the app itself. One load serves them
  // all: each controller follows `devicePrefs`, so a preference added later
  // needs no line here.
  // The session's own restore, apart from the preferences': only it decides
  // whether "no session" means signed out (home-screen widgets, below).
  var sessionRestored = false;
  // Read once: the gate may open while the restore runs, and the `/refresh`
  // it skipped must still run then.
  final refreshInRestore = gate.isOpen;
  try {
    await Future.wait([
      // The restore's full `/refresh` waits for the app to be opened.
      services.auth
          .restore(refreshSession: refreshInRestore)
          .then((_) => sessionRestored = true),
      services.devicePrefs.load(),
      services.recentlyViewed.restore(),
    ]).timeout(_kRestoreBudget);
  } catch (e, st) {
    diag?.recordError(e, st, context: 'boot restore');
    Logger('main').warning('Session/preference restore failed at boot', e, st);
  }
  mark('restore (auth/theme/locale/sidebar)');
  if (!refreshInRestore) {
    // Now if the app was opened during the restore, else once it is.
    gate.whenOpen(() => unawaited(services.auth.refreshSessionQuietly()));
  }

  // Before the demo bootstrap, whose session says nothing about this device:
  // a store this open didn't create, or a session it restored, is a device
  // that ran an earlier build — an update, not an install. Unawaited — the
  // dialog's releases are decided before its first await, and a write that
  // fails is logged by the store, never thrown here (docs/whats-new-dialog.md).
  unawaited(
    services.whatsNew.noteLaunch(
      existingInstall:
          !opened.db.createdThisOpen ||
          opened.wasReset ||
          services.auth.isAuthenticated,
    ),
  );
  // The first-run Welcome's half of the same question, per user: whoever
  // this device last signed in is not greeted as new (a 401 or an idle lock
  // keeps that stored identity). Interactive sign-ins from here on decide for
  // their user — wired here, never in `Services.build`, so a test harness
  // that signs in arms nothing (docs/first-run-welcome.md).
  final existingInstall =
      !opened.db.createdThisOpen ||
      opened.wasReset ||
      services.auth.isAuthenticated;
  unawaited(
    services.auth.storedWelcomeUserKey().then(
      (key) => services.welcome.noteLaunch(
        existingInstall: existingInstall,
        storedUserKey: key,
      ),
    ),
  );
  services.auth.onSigningIn = services.welcome.noteSignIn;

  // Demo build: if no session was restored, bootstrap one from a baked-in API
  // token so the app lands on the dashboard instead of /login. Inert in normal
  // builds — `Env.demoApiToken` is empty unless set via --dart-define.
  //
  // A restored demo session is dropped first, with its local data: the demo
  // server's sample data is replaced on a schedule, and the records a browser
  // kept from before then no longer exist there, so their PDFs and activity
  // answered 400 and 422 while the lists still showed them. A visitor has no
  // work to lose, so every page load starts from what the server has now.
  // `logout` talks to no server, so the shared token is untouched.
  if (Env.demoApiToken.isNotEmpty && services.auth.isAuthenticated) {
    try {
      await services.auth
          .logout(data: LocalDataPolicy.destroy)
          .timeout(const Duration(seconds: 10));
    } catch (e, st) {
      Logger('main').warning('Demo local data reset failed', e, st);
    }
    mark('demo local data reset');
  }
  if (!services.auth.isAuthenticated && Env.demoApiToken.isNotEmpty) {
    try {
      // Time-bounded so a stalled network call can't trap boot on the loader;
      // a throw or timeout just leaves the user unauthenticated → /login.
      await services.auth
          .loginWithToken(
            baseUrl: Env.demoApiUrl,
            isHosted: false,
            token: Env.demoApiToken,
          )
          .timeout(const Duration(seconds: 15));
    } catch (e, st) {
      Logger('main').warning('Demo token bootstrap failed', e, st);
    }
    mark('demo token bootstrap');
  }

  // A store that opened cleanly but turned out corrupt in the phases above —
  // a sign-out wipe hitting a malformed page failed every sign-in, the demo's
  // included, and left the user on /login. The watch has marked it; on web
  // one reload lets the next open reset it. See docs/migrations.md:
  // § A store found corrupt after it opened is repaired at the next open
  switch (await corruptStoreBootStep(
    corruption: opened.corruption,
    db: opened.db,
    hadCorruptMark: opened.hadCorruptMark,
    waitsForOutbox: corruptResetWaitsForOutbox,
  )) {
    case CorruptStoreBootStep.carryOn:
      break;
    case CorruptStoreBootStep.reload:
      mark('corrupt store: reloading to repair it');
      reloadApp();
      // Painted only if the reload has not taken by then — boot must always
      // paint, but painting at once flashes the error screen at a visitor
      // whose reload is about to fix it.
      unawaited(
        Future<void>.delayed(
          const Duration(seconds: 3),
          () => runApp(
            LocalDataUnavailableApp(
              detail: '${opened.corruption.detected.value}',
              kind: DbOpenFailureKind.corrupt,
            ),
          ),
        ),
      );
      return;
    case CorruptStoreBootStep.showRepairScreen:
      runApp(
        LocalDataUnavailableApp(
          detail: '${opened.corruption.detected.value}',
          kind: DbOpenFailureKind.corrupt,
        ),
      );
      return;
  }

  // Home-screen widgets, after the restore. Started earlier, a cold start's
  // not-yet-restored session reads as signed out and blanks every widget for a
  // moment. After a restore that failed or timed out, no session is not the
  // same as signed out: the widgets keep what they had until one arrives. The
  // queued-command consumer starts in `HomeWidgetsHost`, once the strings its
  // toast needs exist.
  // A launch for the drain writes no snapshot and fetches no figures: the
  // notification keeps its own record of the Stop until the app is opened.
  gate.whenOpen(
    () => services.homeWidgets?.start(sessionKnown: sessionRestored),
  );
  // The device's search index (Spotlight), after the restore too, and only
  // once the app is open: a launch that is signed out, switched off or locked
  // empties it at once (docs/system-search.md § Privacy).
  gate.whenOpen(() => services.systemSearch?.start());
  // The native side's commands-only drain (a Stop from the timer notification
  // or the wrist, docs/timer-everywhere.md): answered from here, before any
  // frame, since a launch for it may never draw one.
  services.homeWidgetCommands?.listenForDrain();

  // Warm the statics cache before any screen mounts so dropdowns reading
  // `Services.statics` (Company Details size/industry, Localization currency/
  // language/country, …) render populated on first frame instead of flashing
  // "loading". Reads from the Drift cache when fresh (≤ TTL); only the rare
  // stale/empty case pays a network round-trip.
  // Time-bounded + guarded: warming statics is a nice-to-have, never a
  // reason to block the first frame. A slow/failed fetch just means the
  // first screen reads statics from cache (or lazily warms later).
  Future<void> warmStatics() async {
    if (!services.auth.isAuthenticated) return;
    try {
      await services.statics.ensureLoaded().timeout(
        const Duration(seconds: 10),
      );
    } catch (e, st) {
      Logger('main').warning('Statics warm failed at boot', e, st);
    }
    mark('statics warm');
  }

  // A launch for the drain warms them once the app is opened, before its UI.
  if (gate.isOpen) await warmStatics();

  // Resume where you left off: pick the persisted route if we have one and
  // the user is still authenticated. Unauthenticated → /login regardless.
  // When biometric is enabled, the router's redirect routes the deep link
  // through `/lock?from=<encoded>` and back out on unlock — we just feed it
  // the user's last route here.
  // Bounded and guarded for the same reason as the restore block above: this
  // is the last await before `runApp`, so a stalled read here is invisible —
  // it looks exactly like a hung app. Falling back to `null` just means the
  // user lands on the default route instead of their last one.
  NavStateData? navState;
  try {
    navState = await opened.db.navStateDao.current().timeout(_kNavStateBudget);
  } catch (e, st) {
    diag?.recordError(e, st, context: 'boot nav-state');
    Logger('main').warning('Restoring the last route failed at boot', e, st);
  }
  // Strip any entity-row segment from the restored URL so cold-start
  // lands on the bare entity list rather than the last-viewed row
  // (`/clients/c_42` → `/clients`; `/settings/...` passes through — see
  // `companySafeLocation`).
  //
  // ALSO strip a trailing `/new` create segment: resuming into a transient
  // create form pre-mounts the create screen, which go_router then reuses
  // (without re-running its bootstrap) on the next "New X" navigation — so a
  // staged client seed / `extra` is never consumed and the form opens blank.
  // Verified via diagnostics: the create `buildVm` ran once at startup (from
  // the restored `/invoices/new`) and never again on the click. Land on the
  // base list instead (`/invoices/new` → `/invoices`).
  final restoredRawRow = navState?.currentRoute;
  // Defensive: a persisted `/calendar_connection/complete` (from a build
  // before it joined the persister skip-list) carries a consumed one-time
  // handoff token; restoring it would re-POST it → a spurious "connect
  // failed". Drop it so we fall back to the default route.
  final restoredRaw =
      (restoredRawRow != null &&
          (restoredRawRow == '/calendar_connection/complete' ||
              restoredRawRow.startsWith('/calendar_connection/complete?')))
      ? null
      : restoredRawRow;
  final restoredUri = restoredRaw == null ? null : Uri.tryParse(restoredRaw);
  final restored =
      (restoredUri != null &&
          restoredUri.pathSegments.isNotEmpty &&
          restoredUri.pathSegments.last == 'new')
      ? (restoredUri.pathSegments.length == 1
            ? null // bare `/new` (no base) → fall back to the default route
            : '/${restoredUri.pathSegments.sublist(0, restoredUri.pathSegments.length - 1).join('/')}')
      : restoredRaw;
  // The serving page's (read at the top of boot) Google / Microsoft / Apple
  // sign-in, if any (docs/web-deploy.md § Web sign-in). `Uri.base` is the
  // build folder, but only its origin is used.
  WebSignIn.configure(
    servingServer,
    pageOrigin: kIsWeb ? Uri.base.origin : '',
    secureContext: webOAuthSecureContext(),
  );
  WebSignIn.prepare();
  final initialLocation = services.auth.isAuthenticated
      ? (restored == null
            ? defaultPostLoginRoute(services.auth.session.value)
            : companySafeLocation(
                restored,
                services.entityRegistry.uiRoutePaths,
              ))
      : (servingServer != null && servingServer.isHosted && servingServer.signup
            ? '/signup'
            : '/login');

  mark('nav-state + route resolve');
  // Registered here, fires once `runApp`'s first frame is on screen. Never
  // awaited. It times the gap between the last stage above and the first
  // paint, which is where the localization load sits.
  unawaited(
    WidgetsBinding.instance.waitUntilFirstFrameRasterized.then(
      (_) => mark('first frame'),
    ),
  );
  // Web: delete the database generations earlier resets abandoned. Off the
  // boot path on purpose — a store the browser still holds makes each delete
  // wait out sqlite3's 1 s bound, which used to sit inside db-open. Started
  // once the first frame is up (or after a ceiling, should the first-frame
  // timing never arrive), never awaited, and it never throws.
  // `docs/migrations.md` § Abandoned web stores are swept after the first frame.
  unawaited(
    Future.any<void>([
          WidgetsBinding.instance.waitUntilFirstFrameRasterized,
          Future<void>.delayed(_kStoreSweepCeiling),
        ])
        .then((_) => sweepAbandonedStores())
        .then((outcome) {
          if (outcome.attempted == 0) return;
          mark(
            'abandoned-store sweep (swept ${outcome.swept} of '
            '${outcome.attempted}, ${outcome.remaining} left)',
          );
        })
        .catchError((Object e) {
          Logger('main.boot').warning('abandoned-store sweep failed', e);
        }),
  );
  // Windows: the freeze watchdog, and sending any hang an earlier run
  // recorded (docs/windows-hang-reports.md). After the first frame (or the
  // same ceiling), never awaited, and it never throws; a no-op elsewhere.
  unawaited(
    Future.any<void>([
      WidgetsBinding.instance.waitUntilFirstFrameRasterized,
      Future<void>.delayed(_kStoreSweepCeiling),
    ]).then(
      (_) => startHangReporting(
        sentryActive: _crashReportingEnabled,
        reportErrors: () => sentryShouldSend(
          reportErrors: services.auth.session.value?.reportErrors ?? false,
        ),
      ),
    ),
  );
  // Web URL strategy is left at Flutter's default (hash — `/#/clients`).
  // This is intentional: hash routing needs no server rewrite-to-index
  // config, so the build deploys to any static host. Do NOT add
  // `setUrlStrategy(PathUrlStrategy())` — it would break deep links on
  // hosts without an index fallback. (Locked decision — see plan.)
  final app = InvoiceNinjaApp(
    services: services,
    // The demo wipes its local data on every load by design, so a reset
    // has nothing to tell a visitor about.
    dbWasReset: opened.wasReset && Env.demoApiToken.isEmpty,
    localDataRecovery: opened.recovery,
    initialLocation: initialLocation,
    servingServer: servingServer,
  );
  if (gate.isOpen) {
    runApp(app);
    return;
  }
  // A launch for the drain: boot still reaches `runApp`, with nothing in it
  // — the app's screens would fetch for a UI nobody sees. The app itself
  // runs once it is opened (its activity attached and resumed).
  runApp(const SizedBox.shrink());
  Future<void> whenOpened() async {
    // Boot's request found no activity to ask (Flutter's PlatformPlugin is
    // the activity's), so the one that just attached starts on its legacy
    // flags, which on Android 10 lift the content off the navigation bar
    // (docs/android-edge-to-edge.md).
    unawaited(enableAndroidEdgeToEdge());
    await warmStatics();
    runApp(app);
  }

  // Bound to this zone, so an error there still reaches `_zoneOnError`.
  gate.whenOpen(Zone.current.bindCallback(() => unawaited(whenOpened())));
}

/// Wire up the debug-only Claude-readable diagnostics log. Returns `null`
/// in release builds — no file is created, no handlers are registered.
///
/// The handlers route uncaught Flutter/Dart errors and WARNING+ Logger
/// records into the same on-disk file. The path is surfaced in Settings →
/// Advanced → System Logs so Claude can be pointed at it.
Future<DiagnosticsLog?> _initDiagnostics() async {
  if (kReleaseMode) return null;
  // No on-disk diagnostics log on web: `DiagnosticsLog.open()` resolves a
  // path via `path_provider`, which has no web implementation and throws.
  // The rest of bootstrap already handles `diag == null`. (Web error
  // capture, if wanted later, is a separate JS-SDK concern — see plan.)
  if (kIsWeb) return null;
  try {
    final diag = await DiagnosticsLog.open();
    final priorFlutterOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      // recordFlutterError (not recordError) so the "relevant error-causing
      // widget" hints land in the on-disk log — otherwise it's framework-only
      // and can't name the culprit widget.
      diag.recordFlutterError(details);
      // Known-benign framework/plugin noise (RawAutocomplete focus asserts,
      // printing's transient raster RangeError) is already kept out of the
      // on-disk log by recordFlutterError; swallow it from the debug console
      // too so it can't bury real errors. Debug-only by construction —
      // `_initDiagnostics` installs no handler in release.
      if (isKnownBenignFrameworkNoise(details.exception, details.stack)) {
        return;
      }
      if (priorFlutterOnError != null) {
        priorFlutterOnError(details);
      } else {
        FlutterError.presentError(details);
      }
    };
    final priorPlatformOnError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      diag.recordError(error, stack, context: 'PlatformDispatcher');
      return priorPlatformOnError?.call(error, stack) ?? false;
    };
    Logger.root.onRecord.listen((record) {
      if (record.level < Level.WARNING) return;
      diag.recordLog(record);
    });
    Logger('main').info('Diagnostics log open at ${diag.path}');
    return diag;
  } catch (e, st) {
    Logger('main').warning('Diagnostics log init failed', e, st);
    return null;
  }
}

/// Install error / log handlers that fan out into the [DebugCaptureStore].
/// These run in release builds too — they're the only error sink in prod.
/// Each handler chains to the existing one (which in debug already routes to
/// [DiagnosticsLog] from [_initDiagnostics]), so this never displaces the
/// Claude-readable file logger.
void _installCaptureHandlers(DebugCaptureStore store) {
  final priorFlutterOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    store.recordError(
      details.exception,
      details.stack,
      context: details.context?.toString(),
    );
    if (priorFlutterOnError != null) {
      priorFlutterOnError(details);
    } else {
      FlutterError.presentError(details);
    }
  };
  final priorPlatformOnError = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    store.recordError(error, stack, context: 'PlatformDispatcher');
    return priorPlatformOnError?.call(error, stack) ?? false;
  };
  Logger.root.onRecord.listen((record) {
    if (record.level < Level.WARNING) return;
    store.recordLog(record);
  });
}

/// Top-level widget. Built once at boot from a fully-initialised [Services]
/// graph and a resolved [initialLocation].
///
/// Responsibilities:
///   - Build the [GoRouter] from `Services` (auth, client-version, biometric
///     gating; nothing app-wide is built lower in the tree).
///   - Attach a [NavStatePersister] so the user's last route survives restart.
///   - Register the [WidgetsBindingObserver]s — password-cache wipe on
///     background, sync drain on resume, idle timeout, and giving memory back
///     under pressure.
///   - Render [MaterialApp.router], rebuilt only when the persisted theme or
///     locale changes (see `build` below).
class InvoiceNinjaApp extends StatefulWidget {
  const InvoiceNinjaApp({
    required this.services,
    required this.dbWasReset,
    required this.initialLocation,
    this.localDataRecovery,
    this.servingServer,
    super.key,
  });

  final Services services;
  final bool dbWasReset;
  final String initialLocation;

  /// The Invoice Ninja server that served this web page, if one did
  /// ([readServingServer], docs/web-deploy.md). Provided only when set, read
  /// as `context.read<ServingServer?>()`.
  final ServingServer? servingServer;

  /// What opening the database carried across from a reset store, or failed
  /// to — told to the user once by [LocalDataRecoveryNotice].
  final LocalDataRecovery? localDataRecovery;

  @override
  State<InvoiceNinjaApp> createState() => _InvoiceNinjaAppState();
}

class _InvoiceNinjaAppState extends State<InvoiceNinjaApp> {
  /// The app-wide focus traversal policy, installed in the router builder.
  final _traversalPolicy = LaidOutReadingOrderTraversalPolicy();

  /// What to tell the user about this launch's reset, taken once. Held here,
  /// above the notice, so a remount of it can't tell them twice.
  late final LocalDataNoticeSlot _localDataNotice = LocalDataNoticeSlot(
    wasReset: widget.dbWasReset,
    recovery: widget.localDataRecovery,
  );

  /// The wipe hook this state chained onto, put back on dispose.
  Future<void> Function()? _priorBeforeDataWipe;

  /// Keeps the reset notice back behind either lock and while no one is
  /// signed in (see [LocalDataNoticeHold]).
  late final LocalDataNoticeHold _localDataNoticeHold = LocalDataNoticeHold(
    triggers: Listenable.merge([
      widget.services.auth.appLocked,
      widget.services.auth.credentials,
    ]),
    held: () =>
        widget.services.auth.appLocked.value ||
        !(widget.services.auth.credentials.value?.isAuthenticated ?? false),
  );

  // Owned for the app's lifetime: router, nav-state persister, and lifecycle
  // observers. All four are `late final` so they're built once on first access
  // and torn down in `dispose`.
  late final GoRouter _router = buildRouter(
    isAuthenticated: () => widget.services.auth.isAuthenticated,
    postLoginRoute: () =>
        defaultPostLoginRoute(widget.services.auth.session.value),
    isClientTooOld: () => widget.services.clientTooOld.value != null,
    isBiometricLockRequired: () =>
        widget.services.auth.requiresBiometricUnlock.value,
    isCompanySetupRequired: () =>
        isCompanySetupRequired(widget.services.auth.session.value),
    refreshListenable: Listenable.merge([
      widget.services.auth.credentials,
      // `session` fires on every Drift `companies`-table change (see the
      // `_companiesSub` watcher in `AuthRepository`), so the optimistic
      // settings.name write from the setup wizard releases the `/setup`
      // gate without waiting for the outbox PUT to round-trip.
      widget.services.auth.session,
      widget.services.auth.requiresBiometricUnlock,
      widget.services.clientTooOld,
    ]),
    registry: widget.services.entityRegistry,
    disabledModuleRoots: () => disabledEntityRoots(
      widget.services.entityRegistry,
      widget.services.auth.session.value?.currentCompany?.enabledModules ?? 0,
    ).toSet(),
    createForbiddenRoots: () {
      // No company yet means no permissions to read, not none granted:
      // gating on it would bounce a restored `/new` route for good.
      final me = widget.services.auth.session.value?.currentCompany;
      if (me == null) return const <String>{};
      return createForbiddenEntityRoots(
        widget.services.entityRegistry,
        can: me.can,
        isAdmin: me.isAdmin || me.isOwner,
      ).toSet();
    },
    // Signup is hosted-only: a self-hosted server's page can't reach it.
    isSignupAllowed: () => widget.servingServer?.isHosted ?? true,
    initialLocation: widget.initialLocation,
  );

  late final NavStatePersister _navPersister = NavStatePersister.fromRouter(
    router: _router,
    db: widget.services.db,
  );

  /// Each screen change on the crash-report timeline, as a route pattern.
  late final RouteBreadcrumbs _routeBreadcrumbs = RouteBreadcrumbs.fromRouter(
    router: _router,
    record: addNavigationBreadcrumb,
  );

  late final NavHistoryController _navHistory = NavHistoryController.fromRouter(
    router: _router,
    session: widget.services.auth.session,
  );

  /// The way back to the AI assistant from what it opened.
  late final AssistantReturn _assistantReturn = AssistantReturn(
    assistant: widget.services.assistant,
    history: _navHistory,
  );

  /// Carries a settings search hit's field to the page that renders it — see
  /// [SettingsRevealController], provided at the root below.
  final SettingsRevealController _settingsReveal = SettingsRevealController();

  /// Carries how a report should open to its screen — see
  /// [ReportHandoffController], provided at the root below.
  final ReportHandoffController _reportHandoff = ReportHandoffController();

  // Bridges deep links (shared record links + the calendar-OAuth return) into
  // `services.deepLinks`: from the OS natively, and on web from the URL the
  // page was loaded with — there nothing delivers a link, it *is* the address.
  late final AppDeepLinks _appDeepLinks = AppDeepLinks(
    widget.services.deepLinks,
    // The iOS Share Extension's `invoiceninja://share`: files are waiting.
    onShareHandoff: () => unawaited(_appShareIntake.pull()),
  );

  // Bridges files shared into the app from other apps (Android share target,
  // iOS Share Extension) into `services.sharedFiles` — invoiceninja/app#173.
  late final AppShareIntake _appShareIntake = AppShareIntake(
    widget.services.sharedFiles,
  );

  late final PasswordCacheLifecycleObserver _passwordCacheObserver =
      PasswordCacheLifecycleObserver(widget.services.passwordCache);

  late final MemoryPressureObserver _memoryPressureObserver =
      MemoryPressureObserver(widget.services.releaseMemory);

  late final SyncLifecycleObserver _syncObserver = SyncLifecycleObserver(
    auth: widget.services.auth,
    sync: widget.services.sync,
    refreshScheduler: widget.services.refreshScheduler,
    realtime: widget.services.realtime,
  );

  // Tap to Pay on iPhone warms up again on every return to the foreground.
  // A phone sent to the background mid-reply ends the reply as Interrupted.
  late final AssistantLifecycleObserver _assistantObserver =
      AssistantLifecycleObserver(widget.services.assistant);

  late final TerminalLifecycleObserver _terminalObserver =
      TerminalLifecycleObserver(
        terminal: widget.services.terminal,
        auth: widget.services.auth,
      );

  // A store purchase refused while no purchase sheet is open — null off a
  // store-billing build, where nothing delivers purchases.
  late final PurchaseNotices? _purchaseNotices =
      switch (widget.services.purchases) {
        final delivery? => PurchaseNotices(
          delivery: delivery,
          toasts: widget.services.toasts,
          contextOf: () => _router.routerDelegate.navigatorKey.currentContext,
        ),
        null => null,
      };

  // A purchase not applied yet is swept again on every return to the
  // foreground — null off a store-billing build.
  late final PurchaseResumeObserver? _purchaseResume =
      switch (widget.services.purchases) {
        final delivery? => PurchaseResumeObserver(delivery),
        null => null,
      };

  /// When the user last touched, typed or edited — the clock both the web's
  /// idle sign-out and the soft lock measure inactivity against.
  final UserActivityTracker _activity = UserActivityTracker();

  late final IdleTimeoutController _idleTimeout = IdleTimeoutController(
    auth: widget.services.auth,
    company: widget.services.company,
    sync: widget.services.sync,
    notice: widget.services.signOutNotice,
    activity: _activity,
  );

  /// Locks the app in place after Device Settings → Security → "Lock after
  /// inactivity" (docs/soft-lock.md); `SoftLockHost` below draws the lock.
  late final SoftLockController _softLock = SoftLockController(
    session: widget.services.auth.session,
    isSignedIn: () => widget.services.auth.isAuthenticated,
    locked: widget.services.auth.appLocked,
    lock: widget.services.auth.engageSoftLock,
    setting: widget.services.lockAfterInactivity,
    activity: _activity,
    canAuthenticate: widget.services.biometric.canAuthenticateOwner,
  );

  @override
  void initState() {
    super.initState();
    // Reference `_navPersister` / `_navHistory` so their `late final`
    // initializers run now — each constructor attaches a router listener and
    // we never call methods on `_navPersister` directly.
    _navPersister;
    // Its arrows and keys can't leave a page that refuses (an import sending
    // its files).
    _navHistory.refuses = () => widget.services.unsavedChangesGuard
        .refuseToLeave(_router.routerDelegate.navigatorKey.currentContext);
    _routeBreadcrumbs;
    // The user guide's screenshot hooks — capture builds only
    // (`GuideShotFlags.enabled` is constant-false in every other build, so
    // this compiles out of them; docs/in-app-help.md).
    if (GuideShotFlags.enabled) {
      GuideShotHooks.install(
        router: _router,
        services: widget.services,
        contextOf: () => _router.routerDelegate.navigatorKey.currentContext,
      );
    }
    // The guide's offline copy is re-checked at most daily from start-up,
    // once one is stored (the first comes with the help panel's first open).
    if (isNewGuideOn) {
      unawaited(
        widget.services.help.repository.checkBundleAtStartup(
          widget.services.help.app,
        ),
      );
    }
    // The deep-link router needs the GoRouter (which only exists now) and a
    // context under the MultiProvider for the company-switch guards' dialogs.
    // The root navigator's context is null until the first frame, so the
    // supplier is a callback rather than a value — a cold-start link retries
    // itself instead of being dropped.
    widget.services.deepLinks.attach(
      go: _router.go,
      goWithExtra: (location, extra) => _router.go(location, extra: extra),
      contextOf: () => _router.routerDelegate.navigatorKey.currentContext,
    );
    // A home-screen widget's Start: the task's own link — held while locked,
    // company switched behind its guards — then the record's own start.
    widget.services.homeWidgetCommands?.startTask = (command) {
      // A pinned timer's start goes on with the pin's description and
      // Billable (docs/pinned-timers.md).
      final pin = PinnedTimers.decode(widget.services.pinnedTimersPref.value)
          .named(
            command.pin,
            companyId: command.companyId,
            taskId: command.taskId,
          );
      // A launcher shortcut's start may have been tapped signed out or under
      // App Lock, where it could not check its pin: one removed since starts
      // nothing, and the app just stays open.
      if (command.fromShortcut && pin == null) return Future.value();
      return widget.services.deepLinks.open(
        Uri(
          scheme: kAppLinkScheme,
          host: kAppLinkHost,
          path: '/tasks/${command.taskId}',
          queryParameters: {'company': command.companyId},
        ),
        then: (context) => TaskActions.startFromWidget(
          context,
          companyId: command.companyId,
          taskId: command.taskId,
          description: pin?.description,
          billable: pin?.billable,
          // A launcher shortcut's start is told in a toast with Undo, and
          // switches from the one timer running, as a pin's ▶ in the panel.
          announce: command.fromShortcut,
          label: pin?.label,
        ),
      );
    };
    // The task open in its edit form, which the timer outside the app offers
    // to open rather than stop (docs/timer-everywhere.md).
    _router.routerDelegate.addListener(_onRouteForTimer);
    _onRouteForTimer();
    // Set before `HomeWidgetsHost` (a child) starts the first pass, so a
    // cold start's Start is applied by it.
    // Same wiring, same reasons, for a file shared in from another app.
    widget.services.sharedFiles.attach(
      go: _router.go,
      contextOf: () => _router.routerDelegate.navigatorKey.currentContext,
    );
    // And for the notice of a card payment declined while nobody watched:
    // its Open goes to the invoice.
    widget.services.terminalDeclineNotices.attach(
      go: _router.go,
      contextOf: () => _router.routerDelegate.navigatorKey.currentContext,
    );
    // And for the AI assistant's tools that answer in the app's own words.
    widget.services.assistant.contextOf = () =>
        _router.routerDelegate.navigatorKey.currentContext;
    _purchaseNotices;
    _appDeepLinks;
    _appShareIntake;
    _sweepSharedFiles();
    // A wipe of the local data before the reset notice could show — a
    // sign-out, or a sign-in by someone else — makes its toast untrue: it
    // counts unsynced changes as kept. The lock screen's Sign out showed it on
    // `/login` for changes that had just gone. A dialog about lost work stays.
    final auth = widget.services.auth;
    final prior = _priorBeforeDataWipe = auth.onBeforeDataWipe;
    auth.onBeforeDataWipe = () async {
      _localDataNotice.forgetKeptChanges();
      // Automatic timesheets stops before its table goes, keeping nothing.
      await widget.services.activityRecorder.stopForWipe();
      await prior?.call();
    };
    // Records only once tracking is on (docs/automatic-timesheets.md).
    widget.services.activityRecorder.attach();
    if (widget.services.autoTimesheets.available) {
      widget.services.timesheetsBacklog.attach();
    }
    ScriptFonts.attach();
    WidgetsBinding.instance.addObserver(_passwordCacheObserver);
    WidgetsBinding.instance.addObserver(_syncObserver);
    WidgetsBinding.instance.addObserver(_idleTimeout);
    WidgetsBinding.instance.addObserver(_softLock);
    WidgetsBinding.instance.addObserver(_memoryPressureObserver);
    WidgetsBinding.instance.addObserver(_terminalObserver);
    WidgetsBinding.instance.addObserver(_assistantObserver);
    if (_purchaseResume case final observer?) {
      WidgetsBinding.instance.addObserver(observer);
    }
    // Apple's Tap to Pay on iPhone symbol, drawn once by iOS (no-op
    // elsewhere): the action and the collect screen show it, or nothing.
    unawaited(TapToPaySymbol.load());
    // Dismiss the splash once Flutter has actually painted — keeps the logo
    // on screen through the router redirect chain instead of a fixed timer.
    // Two-frame deferral: the first post-frame lets GoRouter's synchronous
    // redirect chain resolve and paint; the second gives the auth-restore
    // microtask one more frame to settle before we fade the overlay. Native
    // macOS side has a 6 s safety fallback.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => NativeSplash.dismiss(),
      );
    });
  }

  /// Once per launch, off the boot path: delete copies of shared files that
  /// no outbox upload references and that outlived the form they were
  /// attached to (`SharedIntakeFiles.sweep`). Only the two platforms with a
  /// share target ever write any.
  void _sweepSharedFiles() {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    final services = widget.services;
    unawaited(
      services.db.outboxDao
          .referencedLocalPaths()
          .then(services.sharedIntakeFiles.sweep)
          .catchError((Object e) {
            Logger('SharedIntakeFiles').warning('boot sweep failed', e);
          }),
    );
  }

  void _onRouteForTimer() => widget.services.taskInForm.value =
      taskIdBeingEdited(_router.routerDelegate.currentConfiguration.uri);

  @override
  void dispose() {
    _router.routerDelegate.removeListener(_onRouteForTimer);
    if (_purchaseResume case final observer?) {
      WidgetsBinding.instance.removeObserver(observer);
    }
    WidgetsBinding.instance.removeObserver(_terminalObserver);
    WidgetsBinding.instance.removeObserver(_assistantObserver);
    WidgetsBinding.instance.removeObserver(_memoryPressureObserver);
    WidgetsBinding.instance.removeObserver(_softLock);
    WidgetsBinding.instance.removeObserver(_idleTimeout);
    WidgetsBinding.instance.removeObserver(_syncObserver);
    WidgetsBinding.instance.removeObserver(_passwordCacheObserver);
    _softLock.dispose();
    _idleTimeout.dispose();
    _activity.dispose();
    widget.services.refreshScheduler.dispose();
    widget.services.sync.stopRetries();
    widget.services.realtime.dispose();
    _navPersister.dispose();
    _assistantReturn.dispose();
    _navHistory.dispose();
    _routeBreadcrumbs.dispose();
    _settingsReveal.dispose();
    _appDeepLinks.dispose();
    widget.services.deepLinks.dispose();
    _appShareIntake.dispose();
    widget.services.sharedFiles.dispose();
    widget.services.auth.onBeforeDataWipe = _priorBeforeDataWipe;
    _localDataNoticeHold.dispose();
    unawaited(_purchaseNotices?.dispose());
    ScriptFonts.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The nested builders rebuild `MaterialApp.router` when the persisted
    // theme or locale changes, so a settings toggle takes effect without a
    // restart. `ListenableBuilder` reacts to `ThemeController` (mode +
    // light/dark variant + custom palette) so picking a sub-palette or
    // editing a custom colour repaints immediately. `lightTokens` /
    // `darkTokens` return memoised instances (the controller caches the
    // resolved custom palette) so unrelated rebuilds don't churn the theme.
    final theme = widget.services.theme;
    return MultiProvider(
      providers: [
        Provider<Services>.value(value: widget.services),
        // Exposed so `ScaffoldWithNav`'s back/forward shortcuts can drive it.
        ChangeNotifierProvider<NavHistoryController>.value(value: _navHistory),
        // Mount the settings-edit scope once at the root so every settings
        // page reads the same instance via `context.watch<…>()` without
        // having to thread it through the route tree. The same controller
        // lives on `Services.settingsLevel` for non-widget callers (e.g.
        // the client detail screen's action handler).
        ChangeNotifierProvider<SettingsLevelController>.value(
          value: widget.services.settingsLevel,
        ),
        // Above the router, so the settings search (in the shell and in the
        // root-navigator command palette) and every settings page reach it.
        ChangeNotifierProvider<SettingsRevealController>.value(
          value: _settingsReveal,
        ),
        Provider<ReportHandoffController>.value(value: _reportHandoff),
        // Its own provider, read as `context.read<CertificateTrustStore?>()`,
        // so the login screen, the shell banner and Device Settings need no
        // new `Services` member — the test fakes of `Services` throw on one.
        ChangeNotifierProvider<CertificateTrustStore>.value(
          value: widget.services.certificateTrust,
        ),
        // The Cloudflare check's banner and the login screen, read as
        // `context.read<CloudflareClearanceStore?>()` for the same reason
        // (docs/cloudflare-challenge.md).
        ChangeNotifierProvider<CloudflareClearanceStore>.value(
          value: widget.services.cloudflare,
        ),
        // For the sign-in screen and the Two-Factor tab's Passkeys section,
        // read as `context.read<PasskeyReadiness?>()` /
        // `context.read<PasskeyRepository?>()` for the same reason.
        Provider<PasskeyReadiness>.value(
          value: widget.services.passkeyReadiness,
        ),
        // Only on a page an Invoice Ninja server served; read as
        // `context.read<ServingServer?>()` by the login and signup screens.
        if (widget.servingServer != null)
          Provider<ServingServer>.value(value: widget.servingServer!),
        Provider<PasskeyRepository>.value(value: widget.services.passkeys),
        // DocuNinja (docs/docuninja.md), read as `context.read<…?>()` for the
        // same reason. The session is a `ValueNotifier`, which a plain
        // `Provider` refuses in debug, so it rides a ChangeNotifierProvider.
        ChangeNotifierProvider<DocuNinjaSession>.value(
          value: widget.services.docuNinja,
        ),
        Provider<DocuNinjaApi>.value(value: widget.services.docuNinjaApi),
        // The template gallery (docs/template-gallery.md), read as
        // `context.read<GalleryRepository?>()` for the same reason: a test
        // with no provider sees no gallery at all.
        Provider<GalleryRepository>.value(value: widget.services.gallery),
        Provider<DocuNinjaLoginApi>.value(
          value: widget.services.docuNinjaLoginApi,
        ),
        // For the shell's `SessionExpiryBanner`, read as
        // `context.read<IdleTimeoutController?>()` for the same reason.
        Provider<IdleTimeoutController>.value(value: _idleTimeout),
        // For Device Settings → Security's "Lock after inactivity", read as
        // `context.read<LockAfterInactivityController?>()` for the same
        // reason (docs/soft-lock.md).
        ChangeNotifierProvider<LockAfterInactivityController>.value(
          value: widget.services.lockAfterInactivity,
        ),
        // For the sign-in screen's "why you were signed out", read as
        // `context.read<SignOutNotice?>()` for the same reason.
        ChangeNotifierProvider<SignOutNotice>.value(
          value: widget.services.signOutNotice,
        ),
        // For the shell's promo host and its three entry points, read as
        // `context.read<MobileAppPromoController?>()` for the same reason.
        ChangeNotifierProvider<MobileAppPromoController>.value(
          value: widget.services.mobileAppPromo,
        ),
        // For the shell's Focus filter banner, the company switcher and
        // Device Settings (docs/focus-filter.md), read as
        // `context.read<FocusFilterController?>()`: null off iPhone, iPad
        // and the Mac, and in widget tests.
        if (widget.services.focusFilter case final focus?)
          ChangeNotifierProvider<FocusFilterController>.value(value: focus),
        // For the shell's What's New host, About and the command palette,
        // read as `context.read<WhatsNewController?>()` for the same reason.
        ChangeNotifierProvider<WhatsNewController>.value(
          value: widget.services.whatsNew,
        ),
        // For the shell's comments inbox row, the phone's menu button and
        // every record's Comments card, read as
        // `context.read<CommentsInboxController?>()` for the same reason.
        ChangeNotifierProvider<CommentsInboxController>.value(
          value: widget.services.commentsInbox,
        ),
        // For the sidebar's recording row, read as
        // `context.read<ActivityRecorder?>()` for the same reason.
        ChangeNotifierProvider<ActivityRecorder>.value(
          value: widget.services.activityRecorder,
        ),
        // For the Expenses list's Review button and the review inbox, read
        // as `context.read<ReviewInboxController?>()` for the same reason —
        // and never listened to here: it watches Drift only while a reader
        // does (`reviewInboxProvider`).
        reviewInboxProvider(widget.services.reviewInbox),
        ChangeNotifierProvider<AssistantReturn>.value(value: _assistantReturn),
        // The help panel (docs/in-app-help.md), read as
        // `HelpPanelController?` by every entry point.
        ChangeNotifierProvider<HelpPanelController>.value(
          value: widget.services.help,
        ),
        ChangeNotifierProvider<AssistantController>.value(
          value: widget.services.assistant,
        ),
        // For the shell's Welcome host, the setup wizard, the dashboard
        // checklist, About and the command palette, read as
        // `context.read<WelcomeController?>()` for the same reason.
        ChangeNotifierProvider<WelcomeController>.value(
          value: widget.services.welcome,
        ),
        // For the shell's review prompt host, About, the command palette and
        // the Debug Panel, read as `context.read<ReviewPromptController?>()`
        // for the same reason.
        ChangeNotifierProvider<ReviewPromptController>.value(
          value: widget.services.reviewPrompt,
        ),
        // For the line-item fields' spell check and its Device Settings
        // switch, read as `context.watch<SpellCheckController?>()` for the
        // same reason.
        ChangeNotifierProvider<SpellCheckController>.value(
          value: widget.services.spellCheck,
        ),
        // For the Tasks surfaces that show seconds on request and their
        // Device Settings switch, read through `watchShowSeconds(context)`
        // for the same reason.
        ChangeNotifierProvider<ShowSecondsController>.value(
          value: widget.services.showSeconds,
        ),
        // Every `InScrollbar` — the scroll views' own, through
        // `InScrollBehavior`, and the hand-placed ones — and the Device
        // Settings switch, read through `watchAlwaysShowScrollbars(context)`
        // (docs/scrollbars.md).
        ChangeNotifierProvider<AlwaysShowScrollbarsController>.value(
          value: widget.services.alwaysShowScrollbars,
        ),
        // Document thumbnails and their Device Settings switch, read through
        // `watchDocumentThumbnails(context)` (invoiceninja/app#206).
        ChangeNotifierProvider<DocumentThumbnailsController>.value(
          value: widget.services.documentThumbnails,
        ),
        // What Save does next on an edit screen, and its Device Settings row,
        // read as `context.read<AfterSavingController?>()` for the same reason
        // (docs/after-saving.md).
        ChangeNotifierProvider<AfterSavingController>.value(
          value: widget.services.afterSaving,
        ),
        // Whether a billing document's Save also prints it, and its Device
        // Settings row, read as `context.read<PrintAfterSavingController?>()`
        // for the same reason (docs/after-saving.md).
        ChangeNotifierProvider<PrintAfterSavingController>.value(
          value: widget.services.printAfterSaving,
        ),
        // Where a desktop download is written, read as
        // `DownloadsFolderController?` by `bytesSaver` and its Device
        // Settings card (docs/file-downloads.md).
        ChangeNotifierProvider<DownloadsFolderController>.value(
          value: widget.services.downloadsFolder,
        ),
        // What a desktop does once an invoice is emailed, read as
        // `AfterEmailingController?` by its Device Settings card
        // (docs/after-emailing.md).
        ChangeNotifierProvider<AfterEmailingController>.value(
          value: widget.services.afterEmailing,
        ),
        Provider<AfterEmailingRunner>.value(
          value: widget.services.afterEmailingRunner,
        ),
        // New Expense reads receipts with it, as `ReceiptScanner?`: a screen
        // and its tests work without one (docs/receipt-ocr.md).
        Provider<ReceiptScanner>.value(value: widget.services.receiptScanner),
        // New Client reads business cards with it, as `BusinessCardScanner?`
        // (docs/business-card-ocr.md).
        Provider<BusinessCardScanner>.value(
          value: widget.services.businessCardScanner,
        ),
        // The line-item picker's scan button, read as `BarcodeScanner?`
        // (docs/barcode-scanning.md).
        Provider<BarcodeScanner>.value(value: widget.services.barcodeScanner),
        // The Free plan client count, read as `ClientUsage?` by the clients
        // list, the Plan screen and the New-client gate, so a screen and its
        // tests work without one (docs/free-plan-limits.md).
        ChangeNotifierProvider<ClientUsage>.value(
          value: widget.services.clientUsage,
        ),
        // Whether the hosted service sells in-app to the active account, read
        // as `PurchaseOffer?` by every upgrade prompt: a store build without
        // it shows no way to buy (docs/in-app-purchases.md). Store builds
        // only, like the delivery that owns it.
        if (widget.services.purchases case final delivery?)
          ChangeNotifierProvider<PurchaseOffer>.value(value: delivery.offer),
      ],
      child: ListenableBuilder(
        listenable: Listenable.merge([
          theme,
          widget.services.accentColor,
          widget.services.textScale,
          widget.services.forceRtl,
          widget.services.simulateFold,
          widget.services.privateNotesTone,
        ]),
        builder: (context, _) => ValueListenableBuilder<Locale?>(
          // Resolved locale: device override → active company's
          // settings.language_id → English (see AppLocaleResolver). The device
          // App Language picker writes `services.locale`, which feeds this.
          valueListenable: widget.services.appLocale,
          builder: (context, locale, _) => MaterialApp.router(
            title: 'Invoice Ninja',
            debugShowCheckedModeBanner: false,
            themeMode: theme.themeMode,
            locale: locale,
            // `lightTokens`/`darkTokens` already layer the user's per-side
            // colour overrides onto the selected preset. Accent stays the
            // single per-user `accentColor` setting (server-synced), applied
            // to both sides. Both `theme:`/`darkTheme:` stay populated so
            // `ThemeMode.system` resolves correctly and the macOS titlebar
            // (builder below, which reads the resolved extension) keeps
            // following OS brightness.
            theme: buildInTheme(
              theme.lightTokens,
              accentOverride: widget.services.accentColor.value,
            ),
            darkTheme: buildInTheme(
              theme.darkTokens,
              accentOverride: widget.services.accentColor.value,
            ),
            supportedLocales: kSupportedLocales,
            // The device's locale skips an opt-in-only language; a locale the
            // resolver or the App Language picker chose goes through as is.
            localeListResolutionCallback: (locales, supported) =>
                resolveAppLocaleList(
                  locales,
                  supported,
                  explicit: locale != null,
                ),
            localizationsDelegates: const [
              Localization.delegate,
              ...GlobalMaterialLocalizations.delegates,
              ...kLegacyMaterialLocalizationsDelegates,
            ],
            // The pointer platforms' scroll bar (docs/scrollbars.md): a
            // scroll view's own bar is an `InScrollbar`, never a theme-level
            // `thumbVisibility`, so "Always show scroll bars" cannot assert
            // on a shared or not-yet-attached controller.
            scrollBehavior: const InScrollBehavior(),
            routerConfig: _router,
            // Push the resolved variant's bg/ink to the native macOS
            // titlebar. `Theme.of(context)` here is already resolved (system
            // → light/dark via MediaQuery), so this picks up live OS-Dark
            // flips under `ThemeMode.system` for free. `apply` dedupes, so
            // the per-rebuild cost is negligible.
            builder: (context, child) {
              final tokens = Theme.of(context).extension<InTheme>();
              if (tokens != null) {
                scheduleMicrotask(() {
                  NativeWindowTheme.instance.apply(
                    background: tokens.bg,
                    title: tokens.ink,
                    // The window's outer edge sits against an arbitrary
                    // desktop, so it takes the app's stronger hairline — unlike
                    // the title bar's own internal rule, which matches the
                    // app's ordinary dividers.
                    border: tokens.borderStrong,
                    brightness: tokens.brightness,
                  );
                  // The web's equivalent: the browser toolbar's tint and the
                  // page behind the canvas (no-op off the web; dedupes).
                  applyBrowserChromeColor(tokens.bg);
                });
              }
              // Apply the device-local UI text-scale override app-wide
              // (Settings → Device Settings), composed with the OS/accessibility
              // scaler so a larger system font is respected — at the default
              // factor (1.0) this is a pure OS passthrough. `copyWith` keeps the
              // rest of the MediaQuery. The controller is in this builder's
              // merged listenable, so a change rebuilds here.
              final mq = MediaQuery.of(context);
              // Hoisted only to keep the deeply nested lines below readable.
              final screenshotWindow = widget.services.screenshotWindow;
              // The company's Custom Labels, over every string below — the
              // router, the toast host and the shortcut-hint bar alike. Below
              // `Localizations` (which `MaterialApp` puts above this builder)
              // and above every route. See `CompanyLabelsScope`.
              final app = CompanyLabelsScope(
                labels: widget.services.companyLabels,
                child: MediaQuery(
                  data: mq.copyWith(
                    textScaler: composeTextScaler(
                      mq.textScaler,
                      widget.services.textScale.value,
                    ),
                  ),
                  // Feed user activity to the shared tracker the web's idle
                  // sign-out and the soft lock both read. Translucent so it
                  // never intercepts gestures; `poke()` is a cheap clock stamp
                  // read by their periodic checks. The notification carries
                  // edits in a `MarkdownTextField`, which neither a pointer nor
                  // (on a soft keyboard) a key event reports; plain text
                  // fields and hardware keys are fed by the tracker itself.
                  child: NotificationListener<UserActivityNotification>(
                    onNotification: (_) {
                      _activity.poke();
                      return true;
                    },
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (_) => _activity.poke(),
                      onPointerMove: (_) => _activity.poke(),
                      onPointerSignal: (_) => _activity.poke(),
                      onPointerHover: (_) => _activity.poke(),
                      // iOS: layer an animated splash overlay above all routes so
                      // the storyboard → Flutter handoff has a gentle exit instead
                      // of a hard cut. Passthrough on every other platform.
                      child: NativeSplash.wrap(
                        // The soft lock (docs/soft-lock.md): an opaque panel
                        // over everything below — routes, dialogs, toasts —
                        // that disposes none of it. Not a `/lock` redirect,
                        // which would take an open editor's unsaved changes
                        // with it.
                        child: SoftLockHost(
                          locked: widget.services.auth.softLocked,
                          backButtonDispatcher: _router.backButtonDispatcher,
                          titleBand: WindowFrame.paintsTitleBar()
                              ? NativeWindow.instance.customFrame
                              : null,
                          // Global toast host (top layer) over the app. A later
                          // sibling in this Stack paints ABOVE every route AND modal
                          // dialog/sheet (they live inside `child` on the root
                          // navigator's overlay), so toasts are never hidden behind a
                          // password/conflict sheet. `Positioned.fill` gives the host
                          // tight constraints; it lays out only a small corner column,
                          // so taps outside a toast fall through to the app/barrier.
                          // Excluded from the screenshot RepaintBoundary on purpose —
                          // a transient toast shouldn't bleed into store captures.
                          child: Stack(
                            children: [
                              // The hidden web views that send a refused
                              // Cloudflare zone's requests (a pixel, under
                              // everything; docs/cloudflare-challenge.md).
                              PositionedDirectional(
                                start: 0,
                                top: 0,
                                child: CloudflareTunnelLayer(
                                  store: widget.services.cloudflare,
                                ),
                              ),
                              // Root capture boundary for the Debug Panel's screenshot
                              // button: snapshotting this yields the full window at
                              // exactly `physicalSize`. Inside `NativeSplash.wrap` so
                              // the iOS splash overlay is excluded; below the
                              // textScaler MediaQuery so the shot reflects the user's
                              // text scale.
                              RepaintBoundary(
                                key: screenshotWindow.boundaryKey,
                                // Frameless Windows/Linux only: paints the app's own
                                // title bar above every route (a passthrough on macOS,
                                // mobile and web). It must wrap the router rather than
                                // live in the shell — `/login`, `/lock` and the route
                                // error screen have no sidebar, and a frameless window
                                // with no chrome there could not be moved or closed.
                                // Inside the boundary so store captures match the app.
                                child: WindowFrame(
                                  screenshotWindow: screenshotWindow,
                                  railCollapsed:
                                      widget.services.sidebar.effective,
                                  shellMounted: widget.services.shellMounted,
                                  locked: widget.services.auth.softLocked,
                                  // List row density (Settings → Device
                                  // Settings), above the router's Navigator so
                                  // every route, dialog and sheet is under it. An
                                  // InheritedNotifier: a flip rebuilds only the
                                  // rows and list chrome that read it. See
                                  // docs/list-density.md.
                                  child: ListDensityScope(
                                    controller: widget.services.listDensity,
                                    // Dragged list column widths, the same way
                                    // (docs/entity-lists.md).
                                    child: ListColumnWidthsScope(
                                      controller:
                                          widget.services.listColumnWidths,
                                      // F1 and the Mac's Help menu, above
                                      // the router so a dialog hears F1 too
                                      // (docs/in-app-help.md).
                                      child: HelpShortcutHost(
                                        shortcuts:
                                            widget.services.keyboardShortcuts,
                                        contextOf: () => _router
                                            .routerDelegate
                                            .navigatorKey
                                            .currentContext,
                                        child: child ?? const SizedBox.shrink(),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Positioned.fill(
                                child: ToastHost(
                                  controller: widget.services.toasts,
                                ),
                              ),
                              // Hands the home-screen widgets the app's strings
                              // and lifecycle; draws nothing. Below
                              // `Localizations`, which only a context reaches.
                              // (The widgets take the bundled words, not the
                              // Custom Labels — see `HomeWidgetsHost`.)
                              HomeWidgetsHost(
                                publisher: widget.services.homeWidgets,
                                commands: widget.services.homeWidgetCommands,
                              ),
                              // Hands the device-search indexer the app's
                              // words and lifecycle; draws nothing.
                              SystemSearchHost(
                                indexer: widget.services.systemSearch,
                              ),
                              // The running timer in the Mac's menu bar,
                              // Windows' taskbar or Linux's system tray; draws
                              // nothing here.
                              if (menuBarTimerSupported)
                                MenuBarTimerHost(
                                  services: widget.services,
                                  router: _router,
                                ),
                              // Slack-style hint bar: holding ⌘/Ctrl reveals the
                              // modifier shortcuts available in the current context.
                              // A sibling of ToastHost so it too paints above every
                              // route and modal; non-interactive so taps fall
                              // through.
                              Positioned.fill(
                                child: ShortcutHintOverlay(
                                  controller: widget.services.shortcutHints,
                                ),
                              ),
                              // Paints nothing — it watches the app lifecycle and
                              // raises the "log this call?" toast when the user comes
                              // back from the dialer (invoiceninja/app#120). A
                              // widget rather than a fourth `WidgetsBindingObserver`
                              // above, because the offer opens a form and enqueues
                              // through the repositories, so it needs a context under
                              // the providers.
                              CallLogPrompter(
                                services: widget.services,
                                // A context inside the router's Navigator — this
                                // widget's own sits above it, so a sheet pushed from
                                // there would find no Navigator at all. Same supplier
                                // `deepLinks.attach` takes, for the same reason.
                                contextOf: () => _router
                                    .routerDelegate
                                    .navigatorKey
                                    .currentContext,
                              ),
                              // Paints nothing — once the app is up, it tells the
                              // user what a reset of their local data did: a toast
                              // when everything came across, a dialog when their
                              // unsynced work may not have. Needs a context inside
                              // the router's Navigator, like the prompter above.
                              LocalDataRecoveryNotice(
                                slot: _localDataNotice,
                                holdWhile: _localDataNoticeHold,
                                toasts: widget.services.toasts,
                                contextOf: () => _router
                                    .routerDelegate
                                    .navigatorKey
                                    .currentContext,
                              ),
                              // Paints nothing — once per company per launch,
                              // names the unsaved changes an editor the app
                              // went without closing left behind (a crash, a
                              // force-quit), with Restore; held like the
                              // notice above (docs/unsaved-edit-drafts.md).
                              UnsavedDraftsNotice(
                                drafts: widget.services.editDrafts,
                                session: widget.services.auth.session,
                                holdWhile: _localDataNoticeHold,
                                toasts: widget.services.toasts,
                                resolveTempId: widget
                                    .services
                                    .db
                                    .idRemapDao
                                    .resolveAnyType,
                                contextOf: () => _router
                                    .routerDelegate
                                    .navigatorKey
                                    .currentContext,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              // The traversal policy is the stock reading order minus every
              // focus node that was never laid out (a page covered from the
              // start, a field mounted after its page was covered) — Tab or an
              // arrow key would otherwise throw measuring one. One group over
              // the whole app, so the order is otherwise unchanged; every
              // Navigator copies it. See `LaidOutReadingOrderTraversalPolicy`.
              // Dependencies still on framework Material read its `Theme`,
              // not material_ui's; see `LegacyMaterialTheme`.
              final traversable = FocusTraversalGroup(
                policy: _traversalPolicy,
                // Debug Panel → Simulate fold: a half-open fold down the
                // middle, where no device reports one (docs/foldables.md).
                child: FoldSimulator(
                  enabled: widget.services.simulateFold.value,
                  child: LegacyMaterialTheme(
                    // Device Settings → Private Notes Color; the listenable
                    // above includes its controller, so a pick rebuilds here.
                    child: PrivateNotesToneScope(
                      tone: widget.services.privateNotesTone.tone,
                      child: app,
                    ),
                  ),
                ),
              );
              // Debug Panel → Force right-to-left: overrides the direction
              // `Localizations` derived from the locale, for every route.
              return widget.services.forceRtl.value
                  ? Directionality(
                      textDirection: TextDirection.rtl,
                      child: traversable,
                    )
                  : traversable;
            },
          ),
        ),
      ),
    );
  }
}
