import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/app/welcome_controller.dart';
import 'package:admin/data/repositories/token_repository.dart';
import 'package:admin/data/services/realtime/realtime_service.dart';
import 'package:admin/domain/account_verification.dart';
import 'package:admin/domain/sync/entity_type.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/domain/sync/sync_event.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/detail/entity_destination.dart';
import 'package:admin/ui/core/edit/entity_edit_screen_scaffold.dart';
import 'package:admin/ui/core/sync/failed_record_label.dart';
import 'package:admin/ui/core/dialogs/automatic_dialogs.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/widgets/confirm_password_sheet.dart';
import 'package:admin/ui/core/widgets/conflict_resolution_sheet.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/after_emailing/after_emailing_host.dart';
import 'package:admin/ui/features/auth/widgets/name_required_dialog.dart';
import 'package:admin/ui/features/mobile_promo/mobile_app_promo_host.dart';
import 'package:admin/ui/features/review_prompt/review_prompt_host.dart';
import 'package:admin/ui/features/shell/widgets/account_verification_actions.dart';
import 'package:admin/ui/features/shell/widgets/server_version_notice_host.dart';
import 'package:admin/ui/features/settings/views/advanced/client_portal/portal_links_notice_host.dart';
import 'package:admin/ui/features/tokens/widgets/token_created_dialog.dart';
import 'package:admin/ui/features/welcome/welcome_host.dart';
import 'package:admin/ui/features/whats_new/whats_new_host.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/utils/bidi.dart';

final _log = Logger('SyncEventListener');

/// Wraps the shell's subtree and listens to `services.sync.events`. When a
/// [PasswordRequiredEvent] arrives, opens [ConfirmPasswordSheet]; when a
/// [ConflictEvent] arrives, opens [ConflictResolutionSheet] and routes the
/// user's choice to the appropriate repo action. Also surfaces newly-minted
/// API token secrets ([TokenCreatedDialog]) app-wide, so a create that drains
/// while the user is off the Tokens screen still shows its raw secret.
///
/// One listener per app — install once at the top of the authenticated
/// shell. Multiple instances would race to show duplicate dialogs.
class SyncEventListener extends StatefulWidget {
  const SyncEventListener({required this.child, super.key});

  final Widget child;

  @override
  State<SyncEventListener> createState() => _SyncEventListenerState();
}

class _SyncEventListenerState extends State<SyncEventListener> {
  StreamSubscription<SyncEvent>? _sub;
  StreamSubscription<FreshTokenSecret>? _secretSub;
  StreamSubscription<DownloadReady>? _downloadSub;
  ValueNotifier<String?>? _switchRejected;
  bool _dialogOpen = false;
  bool _secretDialogShowing = false;

  /// Conflict / password events that arrived while a modal was already open.
  /// Neither is re-emitted by the sync engine — a conflict parks for a year,
  /// and a password row emits only on its FIRST 412 (`sync_repository`) — so
  /// if we merely dropped an overlapping event, the second of two conflicts in
  /// one drain pass would never be prompted, and a password row would be
  /// silently swallowed. Instead we defer it here and replay it when the
  /// current modal closes.
  final List<SyncEvent> _deferredEvents = [];

  @override
  void initState() {
    super.initState();
    // Subscribe in `didChangeDependencies` so `context.read<Services>()` is
    // available. `initState` runs before the Provider lookup is safe.
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = context.read<Services>();
    _sub ??= services.sync.events.listen(_onEvent);
    // A bulk download / export the server finished preparing (React #3340),
    // pushed on the user's realtime channel. App-wide for the same reason as
    // the token secret: it lands wherever the user happens to be.
    _downloadSub ??= services.realtime.downloads.listen(_onDownloadReady);
    // Hosted, with a first or last name missing: one dismissible nudge per
    // user per launch (React #3341 asks every time; the hard stop is at
    // upgrade, in `launchUpgrade`). This listener lives inside the
    // authenticated shell, so it can never land over `/lock` or `/setup`.
    // Listened to for the State's life, so a user who signs in later in the
    // same launch is asked too.
    if (_services == null) {
      _services = services;
      services.auth.session.addListener(_maybePromptForName);
      _maybePromptForName();
    }
    // Newly-minted API token secrets are shown app-wide (not tied to the
    // Tokens list screen) so they survive an offline create that drains while
    // the user is elsewhere. The broadcast is just a wake signal; the repo's
    // buffer is the source of truth. Drain once on mount to catch any secret
    // emitted before this listener subscribed (cold-start drain).
    if (_secretSub == null) {
      _secretSub = services.tokens.newSecrets.listen(
        (_) => _drainTokenSecrets(),
      );
      unawaited(_drainTokenSecrets());
    }
    // A company switch whose token the server rejected is rolled back
    // asynchronously, long after `switchCompany` already returned `ok` — so
    // `switchCompanyGuarded` can't report it and this is the only place that
    // can. Silence here is the issue-#16 failure mode: the sidebar snaps back
    // and the tap looks ignored.
    _switchRejected ??= services.auth.companySwitchRejected
      ..addListener(_onCompanySwitchRejected);
  }

  void _onCompanySwitchRejected() {
    final notifier = _switchRejected;
    final companyId = notifier?.value;
    if (companyId == null) return;
    // Consume it, so a later rejection of the same company notifies again.
    notifier!.value = null;
    if (!mounted) return;
    final services = context.read<Services>();
    final name = services.auth.session.value?.companies
        .where((c) => c.id == companyId)
        .map((c) => c.displayName)
        .firstOrNull;
    Notify.error(
      context,
      context.tr('failed_to_switch_company', {
        'company': name ?? context.tr('company'),
      }),
      detail: context.tr('failed_to_switch_company_help'),
    );
  }

  /// The user already asked this launch — process-wide, so a shell remount
  /// doesn't ask again; per user, so the next person to sign in is asked.
  /// Set only once the dialog actually opens.
  static String? _namePromptedUserId;

  /// A prompt is waiting for its frame or for another dialog to close, so a
  /// session notification meanwhile doesn't schedule a second one.
  bool _namePromptScheduled = false;

  /// Kept for [dispose], where an inherited lookup is no longer safe.
  Services? _services;

  WelcomeController? _welcome() {
    try {
      return context.read<WelcomeController?>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  void _maybePromptForName() {
    if (_namePromptScheduled || !mounted) return;
    final session = context.read<Services>().auth.session.value;
    if (!needsUserName(session)) return;
    if (_namePromptedUserId == session!.userId) return;
    // Not on a launch the first-run Welcome has, or is about to, nor the one
    // that just finished /setup: two dialogs back to back, or a dialog over a
    // new account's first dashboard, is no way to say hello. The next launch
    // asks.
    final welcome = _welcome();
    if (welcome != null &&
        (welcome.autoOpens ||
            welcome.shownThisLaunch ||
            welcome.setupCompletedThisLaunch)) {
      return;
    }
    _namePromptScheduled = true;
    // After the frame: never push a dialog from inside a build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _showNamePrompt());
  }

  /// Waits its turn behind any dialog already up — the launch's local-data
  /// reset notice, a password or conflict sheet — rather than stacking on it,
  /// and marks itself open so one arriving meanwhile waits for it in turn.
  Future<void> _showNamePrompt() async {
    _namePromptRetry = null;
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (_dialogOpen ||
        _secretDialogShowing ||
        (route != null && !route.isCurrent)) {
      _namePromptRetry = Timer(const Duration(seconds: 2), _showNamePrompt);
      return;
    }
    final services = context.read<Services>();
    final session = services.auth.session.value;
    // The session moved on while this waited (signed out, or the name landed).
    if (!needsUserName(session)) {
      _namePromptScheduled = false;
      return;
    }
    _namePromptedUserId = session!.userId;
    AutomaticDialogs.noteShown();
    _dialogOpen = true;
    try {
      await promptForUserName(context, services);
    } finally {
      _namePromptScheduled = false;
      if (mounted) {
        _dialogOpen = false;
        _replayDeferredEvents();
      }
    }
  }

  Timer? _namePromptRetry;

  @override
  void dispose() {
    _services?.auth.session.removeListener(_maybePromptForName);
    _namePromptRetry?.cancel();
    _sub?.cancel();
    _secretSub?.cancel();
    _downloadSub?.cancel();
    _switchRejected?.removeListener(_onCompanySwitchRejected);
    super.dispose();
  }

  /// "Your download is ready" with a Download action. The server's message
  /// arrives translated and names the content. It stays up far longer than an
  /// ordinary toast: it arrives unasked, often minutes after the request, and
  /// there is no notification centre to find it in afterwards.
  void _onDownloadReady(DownloadReady ready) {
    if (!mounted) return;
    Notify.capture(context)?.success(
      ready.message.trim().isEmpty ? context.tr('download') : ready.message,
      action: NotifyAction(context.tr('download'), () {
        if (mounted) unawaited(openExternalUrl(context, ready.url));
      }),
      atLeast: const Duration(seconds: 30),
    );
  }

  Future<void> _onEvent(SyncEvent event) async {
    if (!mounted) return;

    // A row that failed for good: a 422, or dead. One failure, one notice:
    // an open edit form awaiting the row (`handledByCaller`) already shows
    // it, inline and in its banner, so the shell says nothing (docs/sync.md
    // § A failure names its record, once). Otherwise a toast names the
    // record, before the `_dialogOpen` guard so an open password/conflict
    // sheet can't swallow it. Only a silent background failure that is
    // neither a save nor a status change, online and with no modal up,
    // escalates to the modal.
    final failure = _FailedRow.of(event);
    if (failure != null) {
      if (failure.handledByCaller) return;
      // An email the server refused because the account can't send yet: the
      // notice says what to do and does it, wherever the user is — on a
      // phone the sidebar's notice is in the closed drawer.
      final verification = accountVerificationRefusal(
        message: failure.message,
        fieldErrors: failure.fieldErrors,
        kind: failure.kind,
        statusCode: failure.statusCode,
        session: context.read<Services>().auth.session.value,
        translate: context.tr,
      );
      if (verification != null) {
        await _showVerificationRefusal(event, failure, verification);
        return;
      }
      // A new record's editor, on screen, shows its saves' failures in its
      // form — only those: a Mark Sent or email failed with the create is not
      // in the form.
      if (failure.isSave &&
          EntityEditScreenScaffold.showsFailuresOf(event.entityId)) {
        return;
      }
      if (event is DeadEvent && !failure.namesItsRecord) {
        final online = await context.read<Services>().connectivity.isOnline;
        if (!mounted) return;
        if (online && !_dialogOpen) {
          await _showFailureModal(event, failure);
          return;
        }
      }
      await _showFailureToast(event, failure);
      return;
    }

    // A bank link the server would not make: its row is gone, so there is
    // nothing to view or retry — one toast says why
    // (docs/expense-review-inbox.md § A refused link is its own settle path).
    if (event is RefusedEvent) {
      final reason = context.tr(event.reasonKey);
      final label = event.label;
      // Named, so two refusals of one bulk Confirm read apart; a name in
      // either script is a unit of its own in the sentence.
      Notify.error(
        context,
        label == null || label.isEmpty
            ? reason
            : context.tr('link_refused_named', {
                'reason': reason,
                'name': firstStrongIsolate(label),
              }),
      );
      return;
    }

    // A change that may already have gone through is never sent again on its
    // own, so the user has to hear about it — escalated exactly like a death.
    if (event is UnconfirmedEvent) {
      if (event.handledByCaller) {
        _showUnconfirmedToast();
        return;
      }
      final services = context.read<Services>();
      final online = await services.connectivity.isOnline;
      if (!mounted) return;
      if (online && !_dialogOpen) {
        await _showUnconfirmedModal(event);
      } else {
        _showUnconfirmedToast();
      }
      return;
    }

    // Suppress overlapping dialogs — but neither event is re-emitted (see
    // `_deferredEvents`), so DEFER the event (don't drop it) and replay it when
    // the current modal closes. Otherwise a flurry of failed rows would stack N
    // dialogs; without deferral the extra conflicts would be lost forever.
    if (_dialogOpen) {
      _deferEvent(event);
      return;
    }

    switch (event) {
      case PasswordRequiredEvent():
        await _handlePasswordRequired();
      case ConflictEvent():
        await _handleConflict(event);
      case ValidationFailedEvent():
      case DeadEvent():
      case UnconfirmedEvent():
      case RefusedEvent():
        break; // handled above
    }
  }

  void _deferEvent(SyncEvent event) {
    // Only conflict/password events reach here. Collapse duplicates a re-drain
    // might re-emit (by entityType+entityId), and all password prompts to one
    // (retryPasswordRows drains every parked password row together).
    String keyOf(SyncEvent e) => e is PasswordRequiredEvent
        ? 'password'
        : '${e.entityType}/${e.entityId}';
    final key = keyOf(event);
    if (!_deferredEvents.any((e) => keyOf(e) == key)) {
      _deferredEvents.add(event);
    }
  }

  /// Replay the next deferred conflict/password event once no modal is open.
  /// Called from each handler's `finally`; chains through the queue because the
  /// replayed event opens its own modal whose `finally` calls this again.
  void _replayDeferredEvents() {
    if (_dialogOpen || !mounted || _deferredEvents.isEmpty) return;
    final next = _deferredEvents.removeAt(0);
    unawaited(_onEvent(next));
  }

  /// The record a failed change was for, named ([failedRecordLabel]) and
  /// titled ([failedChangeTitle]): "Could not save Invoice 0042", "Mark Sent
  /// failed · Invoice 0042".
  Future<String> _titleOf(SyncEvent event, _FailedRow failure) async {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId;
    String? record;
    if (companyId != null) {
      record = await failedRecordLabel(
        db: services.db,
        registry: services.entityRegistry,
        tr: _tr,
        type: event.entityType,
        companyId: companyId,
        entityId: event.entityId,
        payloadLabel: failure.payloadLabel,
      );
    }
    return failedChangeTitle(_tr, kind: failure.kind, record: record);
  }

  String _tr(String key, [Map<String, String>? params]) =>
      mounted ? context.tr(key, params) : key;

  /// The server's reason, after (for a payment whose invoices and client had
  /// shown it at once) the sentence saying they are back where they were
  /// (docs/entering-a-payment.md § A payment shows its effect at once).
  String _detailOf(SyncEvent event, _FailedRow failure) {
    final reverted =
        event.entityType == EntityType.payment &&
        (failure.kind == MutationKind.create ||
            failure.kind == MutationKind.applyPayment);
    if (!reverted) return failure.message;
    return '${_tr('payment_not_saved_reverted')} ${failure.message}'.trim();
  }

  /// Where View goes: a save's editor, where the scaffold's failed-sync
  /// hydration puts its errors back inline and in the banner; a status
  /// change's record, whose status has just gone back to the server's. The
  /// Outbox only for a row with no record route.
  void _view(SyncEvent event, _FailedRow failure) {
    if (!mounted) return;
    final handlers = context.read<Services>().entityRegistry[event.entityType];
    if (handlers == null) {
      context.go('/sync/outbox');
      return;
    }
    // Via `entityDestination`, never `routePath` + id directly: the company
    // and user handlers are settings screens, not addressable record routes,
    // so the naive form matches nothing and go_router's top-level
    // errorBuilder replaces the whole app with the route-error screen.
    context.go(
      entityDestination(
        handlers: handlers,
        entityId: event.entityId,
        edit: !failure.isStatusChange,
      ),
    );
  }

  /// The toast for a 422 or dead row nobody else is showing. A save's stays
  /// until dismissed: it often arrives well after its form closed, on another
  /// screen (docs/after-saving.md § Save never waits for the server).
  Future<void> _showFailureToast(SyncEvent event, _FailedRow failure) async {
    final title = await _titleOf(event, failure);
    if (!mounted) return;
    Notify.error(
      context,
      title,
      // No local emptiness guard: `ToastController` normalizes the detail,
      // which matters here because this message can be a raw 5xx body
      // preview (`ApiClient._raiseFromResponse`), newlines and all.
      detail: _detailOf(event, failure),
      action: NotifyAction(context.tr('view'), () => _view(event, failure)),
      untilDismissed: failure.isSave,
    );
  }

  /// An email refused until the account is verified
  /// ([accountVerificationRefusal]): what the server wants, with the action
  /// that does it (Verify Phone Number, or Resend Email for the confirmation
  /// email) in place of View. It stays until dismissed: it is a job for the
  /// user, not news. The send itself stays in the Outbox for Retry once
  /// verified (docs/sync.md).
  Future<void> _showVerificationRefusal(
    SyncEvent event,
    _FailedRow failure,
    AccountVerificationStep step,
  ) async {
    final title = await _titleOf(event, failure);
    if (!mounted) return;
    final services = context.read<Services>();
    Notify.error(
      context,
      title,
      detail: accountVerificationMessage(context, step, refused: true),
      action: NotifyAction(accountVerificationActionLabel(context, step), () {
        if (mounted) {
          unawaited(startAccountVerification(context, services, step));
        }
      }),
      untilDismissed: true,
    );
  }

  /// Modal escalation for a silent background failure that is neither a save
  /// nor a status change (a reactivate-email that 400'd, say), while online.
  /// Mirrors [_handlePasswordRequired]'s `showDialog` + `_dialogOpen`
  /// guarding. "View" routes like the toast's; "Dismiss" closes.
  Future<void> _showFailureModal(DeadEvent event, _FailedRow failure) async {
    _dialogOpen = true;
    try {
      final title = await _titleOf(event, failure);
      if (!mounted) return;
      final detail = _detailOf(event, failure);
      final view = await showDialog<bool>(
        context: context,
        anchorPoint: foldAnchorPoint(context),
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: detail.isEmpty ? null : Text(detail),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(ctx.tr('dismiss')),
            ),
            PrimaryDialogAction(
              label: ctx.tr('view'),
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (view == true) _view(event, failure);
    } finally {
      _dialogOpen = false;
      _replayDeferredEvents();
    }
  }

  /// Non-blocking notice for an `unconfirmed` row, routing to the Outbox,
  /// where its Check / Resend / Discard live.
  void _showUnconfirmedToast() {
    Notify.warning(
      context,
      context.tr('may_have_been_sent_title'),
      detail: context.tr('may_have_been_sent_help'),
      action: NotifyAction(context.tr('view'), () {
        if (mounted) context.go('/sync/outbox');
      }),
    );
  }

  /// The [_showFailureModal] escalation, for a change that may have gone
  /// through rather than one that failed.
  Future<void> _showUnconfirmedModal(UnconfirmedEvent event) async {
    _dialogOpen = true;
    try {
      final view = await showDialog<bool>(
        context: context,
        anchorPoint: foldAnchorPoint(context),
        builder: (ctx) => AlertDialog(
          title: Text(ctx.tr('may_have_been_sent_title')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ctx.tr('may_have_been_sent_help')),
              if (event.message.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(event.message, style: Theme.of(ctx).textTheme.bodySmall),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(ctx.tr('dismiss')),
            ),
            PrimaryDialogAction(
              label: ctx.tr('view'),
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (view == true) context.go('/sync/outbox');
    } finally {
      _dialogOpen = false;
      _replayDeferredEvents();
    }
  }

  Future<void> _handlePasswordRequired() async {
    _dialogOpen = true;
    try {
      final services = context.read<Services>();
      final ok = await showConfirmPasswordSheet(
        context,
        cache: services.passwordCache,
        // The server just refused this row without a credential, so an
        // "exempt" OAuth user's session copy of the setting is stale — ask.
        afterRejection: true,
      );
      // Drop deferred password events on EVERY outcome, before the `ok` check
      // below — one prompt answers for all of them, either way:
      //  * confirmed → `retryPasswordRows` re-arms every parked password row in
      //    the company, so a deferred event is already satisfied and replaying
      //    it reopens the sheet asking for the password just supplied;
      //  * cancelled → the user was prompted once and declined. Re-prompting is
      //    the "a cancel means ask again" behaviour #36 set out to kill, and
      //    replaying from the `finally` makes it immediate rather than in five
      //    minutes. The rows still terminate visibly (backoff → DeadEvent →
      //    failure toast → Outbox), which is the documented fallback.
      //
      // Two rows 412-ing in one drain pass is the ordinary case (e.g. two
      // offline deletes), so this is reachable, not theoretical. Conflicts are
      // NOT dropped: each is per-entity and still needs its own resolution.
      _deferredEvents.removeWhere((e) => e is PasswordRequiredEvent);
      if (!ok || !mounted) return;
      // Re-arm the parked password-required rows (the cache is now warm) and
      // kick a drain so they retry immediately instead of waiting out their
      // +1 min park.
      final companyId = services.auth.session.value?.currentCompanyId;
      if (companyId != null) {
        unawaited(services.sync.retryPasswordRows(companyId: companyId));
      }
    } finally {
      _dialogOpen = false;
      _replayDeferredEvents();
    }
  }

  Future<void> _handleConflict(ConflictEvent event) async {
    _dialogOpen = true;
    try {
      final services = context.read<Services>();
      // The parked ROW's company — NOT the session's current company. The sheet
      // can resolve after a company switch (and deferred conflicts replay
      // later), so discarding under the active company would match no rows and
      // leave the parked row immortal.
      final companyId = event.companyId;
      final choice = await showConflictResolutionSheet(context, event: event);
      if (!mounted) return;
      switch (choice) {
        case ConflictResolution.openEntity:
          // Route to the entity's detail screen. The registry knows the
          // base path; we append the id.
          final handlers = services.entityRegistry[event.entityType];
          if (handlers != null) {
            context.go(
              entityDestination(handlers: handlers, entityId: event.entityId),
            );
          }
        case ConflictResolution.discardMine:
          // Scoped to the conflicted record: the parked row plus any queued
          // follow-up mutations for the same entity. The user asked to
          // discard *this record's* changes — dropping the company-wide
          // queue here destroyed unrelated offline work (and ghost-deleted
          // unrelated offline creates).
          final handlers = services.entityRegistry[event.entityType];
          if (handlers != null) {
            await services.sync.discardPendingForEntity(
              companyId: companyId,
              // The ROW's wire entity_type, not handlers.wireName — a
              // registry slot can serve several wire names (user rows carry
              // 'user' while the slot's primary wireName is 'user_settings'),
              // and an exact-match on the wrong one silently discarded
              // nothing.
              entityType: event.wireEntityType,
              entityId: event.entityId,
            );
            // The record is gone server-side, so its now-orphaned local row
            // should disappear too — `discardPendingForEntity` only drops the
            // outbox row(s) and clears the dirty flag (right for a stale-data
            // conflict, where the next pull reconciles), but here there's
            // nothing left on the server to pull, so the stale local copy
            // would linger.
            //
            // This branch hard-deletes user data, so the flag driving it must
            // mean "the entity is genuinely gone". It used to be `statusCode
            // == 404`, which on this server means we built a bad URL — a
            // client-side routing bug would have destroyed the local record.
            // See `ConflictEvent.isDeletedServerSide`.
            if (event.isDeletedServerSide) {
              await handlers.dispatcher.deleteLocalRecord(
                companyId: companyId,
                id: event.entityId,
              );
            }
          }
        case ConflictResolution.useMine:
          // Re-enqueue happens implicitly: a subsequent `repo.save(...)`
          // from the detail screen will write a fresh outbox row. We
          // route the user there so they can hit Save.
          final handlers = services.entityRegistry[event.entityType];
          if (handlers != null) {
            // See the first call site — `entityDestination` keeps company /
            // user rows off a route that doesn't exist.
            context.go(
              entityDestination(
                handlers: handlers,
                entityId: event.entityId,
                edit: true,
              ),
            );
          }
        case ConflictResolution.none:
          // Dismissed — leave the row parked.
          break;
      }
    } catch (e, st) {
      _log.warning('Conflict resolution failed', e, st);
    } finally {
      _dialogOpen = false;
      _replayDeferredEvents();
    }
  }

  /// Show a one-time copy dialog for every freshly-minted token secret the
  /// repo has buffered, in order, re-checking after each (a secret can arrive
  /// while a dialog is open). The `_secretDialogShowing` guard keeps the
  /// broadcast listener and the mount-time drain from overlapping.
  Future<void> _drainTokenSecrets() async {
    if (_secretDialogShowing || !mounted) return;
    _secretDialogShowing = true;
    try {
      final tokens = context.read<Services>().tokens;
      var pending = tokens.takePendingSecrets();
      while (pending.isNotEmpty && mounted) {
        for (final secret in pending) {
          if (!mounted) break;
          await TokenCreatedDialog.show(context, secret.secret);
        }
        pending = mounted ? tokens.takePendingSecrets() : const [];
      }
    } finally {
      _secretDialogShowing = false;
    }
  }

  // The What's New, mobile-app promo and review prompt auto-opens ride along:
  // they are the other app-wide prompts, and they share this listener's
  // guarantee of never landing over `/lock` or `/setup`. The promo waits a
  // day behind What's New (docs/whats-new-dialog.md); the review prompt and
  // the promo hold each other back for a week (docs/review-prompt.md).
  //
  // The Portal Links notice (docs/viewing-the-portal-as-a-contact.md) is
  // one of them too: it stands down for a launch the Welcome or What's New
  // has, and the promo stands down for a launch it showed.
  //
  // The first-run Welcome leads them all (docs/first-run-welcome.md): it
  // holds What's New back while it may open, and the promo and the review
  // prompt for a week after it does.
  @override
  Widget build(BuildContext context) => WelcomeHost(
    child: WhatsNewHost(
      child: PortalLinksNoticeHost(
        child: MobileAppPromoHost(
          child: ReviewPromptHost(
            // Says when printing or saving an emailed invoice failed
            // (docs/after-emailing.md).
            child: AfterEmailingHost(
              // A toast, not a dialog, so it takes no launch from the hosts
              // above: a self-hosted server older than this app supports
              // (docs/server-too-old.md).
              child: ServerVersionNoticeHost(child: widget.child),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A 422 or a dead row, as the shell reads either event.
class _FailedRow {
  const _FailedRow({
    required this.kind,
    required this.message,
    required this.handledByCaller,
    required this.payloadLabel,
    this.fieldErrors = const {},
    this.statusCode,
  });

  static _FailedRow? of(SyncEvent event) => switch (event) {
    ValidationFailedEvent() => _FailedRow(
      kind: event.mutationKind,
      message: event.message,
      handledByCaller: event.handledByCaller,
      payloadLabel: event.recordLabel,
      fieldErrors: event.fieldErrors,
      statusCode: 422,
    ),
    DeadEvent() => _FailedRow(
      kind: event.mutationKind,
      message: event.message,
      handledByCaller: event.handledByCaller,
      payloadLabel: event.recordLabel,
      statusCode: event.statusCode,
    ),
    _ => null,
  };

  final MutationKind? kind;
  final String message;
  final bool handledByCaller;
  final String? payloadLabel;

  /// A 422's per-field lines — where `SendEmailRequest` puts its refusals.
  final Map<String, List<String>> fieldErrors;
  final int? statusCode;

  /// A create or edit of the record: its notice opens the editor, and stays.
  bool get isSave => kind == MutationKind.create || kind == MutationKind.update;

  /// A status verb or lifecycle change, whose result was written locally and
  /// has just been reverted.
  bool get isStatusChange =>
      kind != null && kLocallyProjectedKinds.contains(kind);

  /// A failure of something the user did to a record: a toast, never the
  /// modal.
  bool get namesItsRecord =>
      isSave || isStatusChange || kind == MutationKind.applyPayment;
}
