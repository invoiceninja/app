import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth_repository.dart'
    show AuthRepository, SwitchCompanyResult;
import 'package:admin/data/repositories/local_data_disposer.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/apple_sign_in.dart';
import 'package:admin/data/services/google_oauth.dart';
import 'package:admin/data/services/password_cache.dart' show PasswordSubject;
import 'package:admin/data/services/web_oauth.dart';
import 'package:admin/data/services/web_sign_in.dart';
import 'package:admin/domain/cancellation_reasons.dart';
import 'package:admin/domain/upgrade/purchase_delivery.dart' show PurchaseStore;
import 'package:admin/domain/upgrade/store_build.dart' show storeOfBuild;
import 'package:admin/domain/upgrade/upgrade_launcher.dart'
    show openManageSubscriptions;
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/microsoft_logo.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/features/shell/widgets/switch_company_guarded.dart';

final _log = Logger('DangerZone');

const kAccountManagementDangerZoneSearchKeys = <String>[
  'purge_data',
  'delete_company',
  'delete_account',
];

class AccountManagementDangerZoneScreen extends StatelessWidget {
  const AccountManagementDangerZoneScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.read<Services>().auth.session;
    return ValueListenableBuilder(
      valueListenable: session,
      builder: (context, value, _) {
        // Demo gate fires before owner gate so a demo build run by a
        // non-owner doesn't leak the owner-only message.
        if (Env.demoMode) {
          return EmptyState(
            icon: Icons.science_outlined,
            title: context.tr('danger_zone'),
            subtitle: context.tr('demo_mode_disabled'),
          );
        }
        final currentCompany = value?.currentCompany;
        if (currentCompany == null || !currentCompany.isOwner) {
          return EmptyState(
            icon: Icons.lock_outline,
            title: context.tr('restricted'),
            subtitle: context.tr('only_owners_can_access'),
          );
        }
        return SettingsFormShell(
          sections: const [
            _ExportDataSection(),
            _PurgeSection(),
            _DeleteSection(),
          ],
        );
      },
    );
  }
}

/// GDPR data export — non-destructive. Reuses the same `/api/v1/export`
/// endpoint the Backup screen drives: the server queues a full company
/// export and emails a download link. No password gate, no outbox (read
/// side-effect only).
class _ExportDataSection extends StatefulWidget {
  const _ExportDataSection();

  @override
  State<_ExportDataSection> createState() => _ExportDataSectionState();
}

class _ExportDataSectionState extends State<_ExportDataSection> {
  bool _busy = false;

  Future<void> _runExport() async {
    setState(() => _busy = true);
    try {
      await _requestExport(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return FormSection(
      title: context.tr('export_data'),
      children: [
        Text(
          context.tr('export_data_help'),
          style: TextStyle(color: tokens.ink2),
        ),
        SizedBox(height: InSpacing.lg(context)),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            icon: _busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_outlined),
            label: Text(context.tr('export_data')),
            style: OutlinedButton.styleFrom(minimumSize: const Size(120, 44)),
            onPressed: _busy ? null : _runExport,
          ),
        ),
      ],
    );
  }
}

/// Asks the server for the export and says it is on its way, with [detail]
/// under that.
Future<void> _requestExport(BuildContext context, {String? detail}) async {
  final services = context.read<Services>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final fallback = context.tr('exported_data');
  try {
    final result = await services.apiClient.postJson(
      '/api/v1/export',
      body: const {'send_email': true, 'report_keys': <String>[]},
    );
    String successMsg = fallback;
    if (result is Map && result['message'] is String) {
      final m = result['message'] as String;
      if (m.isNotEmpty) successMsg = m;
    }
    if (!context.mounted) return;
    Notify.success(context, successMsg, detail: detail, messenger: messenger);
  } on DemoModeException {
    if (!context.mounted) return;
    Notify.warning(
      context,
      context.tr('demo_mode_disabled'),
      messenger: messenger,
    );
  } on ApiException catch (e) {
    if (!context.mounted) return;
    Notify.error(
      context,
      context.tr('error_title'),
      error: e,
      messenger: messenger,
    );
  }
}

class _PurgeSection extends StatelessWidget {
  const _PurgeSection();

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return FormSection(
      title: context.tr('purge_data'),
      children: [
        Text(
          context.tr('purge_data_message'),
          style: TextStyle(color: tokens.ink2),
        ),
        SizedBox(height: InSpacing.lg(context)),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            icon: Icon(Icons.delete_sweep_outlined, color: tokens.overdue),
            label: Text(
              context.tr('purge_data'),
              style: TextStyle(color: tokens.overdue),
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(120, 44),
              side: BorderSide(color: tokens.overdue),
            ),
            onPressed: () =>
                _openDangerDialog(context, kind: _DangerKind.purge),
          ),
        ),
      ],
    );
  }
}

class _DeleteSection extends StatelessWidget {
  const _DeleteSection();

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final auth = context.read<Services>().auth;
    return ValueListenableBuilder(
      valueListenable: auth.session,
      builder: (context, value, _) {
        // Whether the account outlives this delete — counted per account,
        // as the server counts it, never across every company the user is in
        // (`AuthRepository.deletesAccount`).
        final multi = !_deletesAccount(auth);
        final label = multi
            ? context.tr('delete_company')
            : context.tr('delete_account');
        final message = multi
            ? context.tr('delete_company_message')
            : context.tr('cancel_account_message');
        // A plan bought in the App Store or Google Play is billed by the store,
        // and deleting the account here doesn't cancel it — only the store
        // can (Apple's account-deletion guidance; App Review 5.1.1(v)).
        final storeBilled = value?.hasActiveIapPlan ?? false;
        // Names only this build's store (App Review 2.3.10), and links to it
        // only where the store's page is this device's: desktop and the web
        // say it in words.
        final store = storeOfBuild;
        return FormSection(
          title: label,
          children: [
            Text(message, style: TextStyle(color: tokens.ink2)),
            // There is no account-delete route: the account goes with its
            // last company, which is worth saying before it is the last one.
            if (multi) ...[
              SizedBox(height: InSpacing.md(context)),
              Text(
                key: const ValueKey('danger_zone_last_company_note'),
                context.tr('delete_last_company_deletes_account'),
                style: TextStyle(color: tokens.ink2),
              ),
            ],
            if (storeBilled) ...[
              SizedBox(height: InSpacing.md(context)),
              Text(
                key: const ValueKey('danger_zone_store_billing_warning'),
                context.tr(_storeBilledNoteKey),
                style: TextStyle(color: tokens.ink2),
              ),
              if (store != null) ...[
                SizedBox(height: InSpacing.sm),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    key: const ValueKey('danger_zone_manage_subscription'),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: Text(context.tr('manage_subscription')),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(120, 40),
                    ),
                    onPressed: () => unawaited(openManageSubscriptions()),
                  ),
                ),
              ],
            ],
            SizedBox(height: InSpacing.lg(context)),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                icon: Icon(
                  Icons.delete_forever_outlined,
                  color: tokens.overdue,
                ),
                label: Text(label, style: TextStyle(color: tokens.overdue)),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(120, 44),
                  side: BorderSide(color: tokens.overdue),
                ),
                onPressed: () =>
                    _openDangerDialog(context, kind: _DangerKind.delete),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Deleting doesn't cancel a plan the store bills: the note saying so, naming
/// only this build's own store.
String get _storeBilledNoteKey => switch (storeOfBuild) {
  PurchaseStore.appStore => 'store_billed_delete_note_apple',
  PurchaseStore.googlePlay => 'store_billed_delete_note_google',
  null => 'store_billed_delete_note',
};

enum _DangerKind { purge, delete }

Future<void> _openDangerDialog(
  BuildContext context, {
  required _DangerKind kind,
}) async {
  final services = context.read<Services>();
  final narrow = MediaQuery.sizeOf(context).width < 600;
  final bool? export;
  if (narrow) {
    export = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      // viewInsets.bottom lifts the sheet content above the keyboard — the
      // sheet host doesn't do this automatically when isScrollControlled.
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: _DangerDialogBody(kind: kind, services: services, sheet: true),
      ),
    );
  } else {
    export = await showDialog<bool>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      barrierDismissible: false,
      builder: (ctx) => _DangerDialogBody(kind: kind, services: services),
    );
  }
  if (export != true || !context.mounted) return;
  // The export is a job the server runs later, and one run after the company
  // is deleted fails without a word to the user.
  await _requestExport(context, detail: context.tr('export_before_deleting'));
}

/// The dialog (or, below 600 px, the sheet) behind Purge Data, Delete Company
/// and Delete Account: what goes, why, then the confirm word and the
/// password, with the buttons pinned under it. Pops true to say the user
/// chose to export their data first.
class _DangerDialogBody extends StatefulWidget {
  const _DangerDialogBody({
    required this.kind,
    required this.services,
    this.sheet = false,
  });

  final _DangerKind kind;
  final Services services;

  /// Whether this is the phone's bottom sheet, rather than a dialog.
  final bool sheet;

  @override
  State<_DangerDialogBody> createState() => _DangerDialogBodyState();
}

class _DangerDialogBodyState extends State<_DangerDialogBody> {
  final _confirmCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _feedbackCtrl = TextEditingController();
  final _passwordFocus = FocusNode();

  /// The Cancel Account reason picked, or null (it is optional).
  CancellationReason? _reason;

  /// One box per reason that asks for a detail, kept for the dialog's life so
  /// what was typed survives picking another reason and coming back.
  final Map<String, TextEditingController> _detailCtrls = {
    for (final r in kCancellationReasons)
      if (r.detailKey != null) r.slug: TextEditingController(),
  };

  bool _obscure = true;
  bool _busy = false;
  // Synchronous double-tap guard. `_busy` flips inside `setState` which is
  // microtask-deferred; a second tap before the next frame would otherwise
  // enqueue a second outbox row.
  bool _submitting = false;
  String? _passwordError;
  String? _feedbackError;
  // Non-password failure (409, 5xx, network, corrupt row, …) rendered as a
  // top-of-dialog banner. Reserves the password `errorText` for actual
  // password-specific issues.
  String? _topBannerError;

  String get _expectedConfirm =>
      widget.kind == _DangerKind.purge ? 'purge' : 'delete';

  /// How this user proves it's them. admin-portal's delete asked an Apple
  /// user with no password to re-authenticate with Apple, and everyone else
  /// for the password — which an OAuth sign-up doesn't have, so the server's
  /// own leniency ([PasswordSubject.isExempt]) is the next resort and "set a
  /// password" the last.
  _DangerCredential get _credential {
    final subject = widget.services.passwordCache.currentSubject;
    if (subject == null || subject.hasPassword) {
      return _DangerCredential.password;
    }
    if (subject.isApple && AppleSignIn.isSupported) {
      return _DangerCredential.apple;
    }
    // Unlike Apple's above (admin-portal's order), a Microsoft user the server
    // lets through anyway is never sent to a window.
    if (subject.isMicrosoft &&
        !subject.isExempt &&
        WebSignIn.microsoftEnabled) {
      return _DangerCredential.microsoft;
    }
    if (subject.isExempt) return _DangerCredential.none;
    return _DangerCredential.setPassword;
  }

  bool get _confirmMatches =>
      _confirmCtrl.text.trim().toLowerCase() == _expectedConfirm;

  bool get _canSubmit {
    if (_busy || _submitting) return false;
    if (!_confirmMatches) return false;
    return switch (_credential) {
      _DangerCredential.password => _passwordCtrl.text.isNotEmpty,
      _DangerCredential.apple ||
      _DangerCredential.microsoft ||
      _DangerCredential.none => true,
      _DangerCredential.setPassword => false,
    };
  }

  /// Prevent back-gesture / barrier dismiss while the user has typed
  /// anything, and always while busy.
  bool get _canPop =>
      !_busy &&
      !_submitting &&
      _passwordCtrl.text.isEmpty &&
      _feedbackCtrl.text.isEmpty &&
      // A detail can only be typed under a picked reason, and picking one
      // rebuilds, so this covers both.
      _reason == null &&
      _confirmCtrl.text.isEmpty;

  /// This dialog's (or sheet's) own route, for [_closeDialog].
  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void initState() {
    super.initState();
    _confirmCtrl.addListener(_onConfirmChanged);
    _passwordCtrl.addListener(_onPasswordChanged);
    _feedbackCtrl.addListener(_onFeedbackChanged);
  }

  void _onConfirmChanged() => setState(() {});

  void _onPasswordChanged() {
    if (_passwordError != null) {
      setState(() => _passwordError = null);
    } else {
      setState(() {});
    }
  }

  void _onFeedbackChanged() {
    if (_feedbackError != null) {
      setState(() => _feedbackError = null);
    }
  }

  @override
  void dispose() {
    _confirmCtrl.dispose();
    _passwordCtrl.dispose();
    _feedbackCtrl.dispose();
    _passwordFocus.dispose();
    for (final c in _detailCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || !_canSubmit) return;
    if (await assistantBlocksSessionChange(context)) return;
    if (!mounted) return;
    setState(() => _submitting = true);
    try {
      // No assistant change starts while the company is deleted and the
      // session moves on.
      await assistantHoldsChangesDuring(context, _submitInner);
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      } else {
        _submitting = false;
      }
    }
  }

  Future<void> _submitInner() async {
    final services = widget.services;
    final preSession = services.auth.session.value;
    final companyId = preSession?.currentCompanyId ?? '';
    if (companyId.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final router = GoRouter.maybeOf(context);
    final purgeSuccessMsg = context.tr('purge_successful');
    final deleteSuccessMsg = context.tr('deleted_company');
    final pwIncorrectMsg = context.tr('password_error_incorrect');
    final fallbackErrMsg = context.tr('error_title');
    final alreadyDeletedMsg = context.tr('already_deleted_remote');
    final serverDidntRespondMsg = context.tr('server_didnt_respond');
    final blockedMsg = context.tr('web_sign_in_blocked');
    final loadingMsg = context.tr('web_sign_in_loading');
    final unavailableMsg = context.tr('web_sign_in_unavailable');
    final isHosted = preSession?.isHosted ?? false;
    final isDelete = widget.kind == _DangerKind.delete;
    // Whether this delete takes the whole account (and, on the server, this
    // user with it). Read before the delete changes the session.
    final accountGoes = isDelete && _deletesAccount(services.auth);
    // Read before any await. The reason goes to Invoice Ninja's staff, so its
    // label is sent in English whatever the UI language.
    final localization = Localization.of(context);
    final reason = _reason;
    final reasonMessage = cancellationMessage(
      reason: reason,
      detail: reason == null ? '' : (_detailCtrls[reason.slug]?.text ?? ''),
      englishLabel: (key) => localization?.englishOf(key) ?? context.tr(key),
    );

    setState(() {
      _busy = true;
      _passwordError = null;
      _feedbackError = null;
      _topBannerError = null;
    });

    // Apple's authorization code, which the server redeems to revoke the
    // user's Apple tokens when this delete takes the account with it.
    String? appleAuthorizationCode;
    switch (_credential) {
      case _DangerCredential.password:
        services.passwordCache.set(_passwordCtrl.text);
      case _DangerCredential.apple:
        final AppleReauthentication? reauth;
        try {
          reauth = await AppleSignIn.reauthenticate();
        } on Object catch (e) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _topBannerError = formatNotifyError(e);
          });
          return;
        }
        if (reauth == null) {
          // Apple sheet dismissed — nothing happened, nothing to report.
          if (mounted) setState(() => _busy = false);
          return;
        }
        services.passwordCache.setOAuthToken(reauth.identityToken);
        appleAuthorizationCode = reauth.authorizationCode;
      case _DangerCredential.microsoft:
        final String? token;
        try {
          // Opens Microsoft's window: nothing is awaited before it.
          token = await WebSignIn.microsoftAccessToken();
        } on Object catch (e) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _topBannerError = e is WebOAuthException
                ? switch (e.failure) {
                    WebOAuthFailure.blocked => blockedMsg,
                    WebOAuthFailure.notLoaded => loadingMsg,
                    WebOAuthFailure.unavailable => unavailableMsg,
                    WebOAuthFailure.failed => e.message,
                  }
                : formatNotifyError(e);
          });
          return;
        }
        if (token == null || token.isEmpty) {
          // Window closed — nothing happened, nothing to report.
          if (mounted) setState(() => _busy = false);
          return;
        }
        services.passwordCache.setOAuthToken(token);
      case _DangerCredential.none:
        break;
      case _DangerCredential.setPassword:
        if (mounted) setState(() => _busy = false);
        return;
    }

    try {
      if (!isDelete) {
        // No drain may run across the purge: a pass already sending could
        // deliver a queued row after the server purged the company (re-
        // creating it there) or write a reply after the wipe below.
        await services.sync.withDrainsHeld(companyId, () async {
          await services.apiClient.postJson(
            '/api/v1/companies/purge_save_settings/$companyId',
            body: {'cancellation_message': _feedbackCtrl.text},
            requiresPassword: true,
          );
          await services.auth.localData.wipeCompany(
            companyId,
            DisposalReason.companyGoneOnServer,
          );
        });
        try {
          // Local per-entity sync cursors were just wiped — force a full
          // snapshot so the purged company re-seeds instead of pulling an
          // empty delta.
          await services.auth.refreshSession(fullSync: true);
        } catch (_) {
          /* non-fatal */
        }
        if (!mounted) return;
        _closeDialog();
        Notify.success(context, purgeSuccessMsg, messenger: messenger);
        context.go('/dashboard');
        return;
      }

      // Sent here, never queued: an irreversible delete must not go out later
      // on its own, after the user was told it failed and pressed Cancel
      // (docs/architecture.md § Every write goes through the outbox). The
      // drains are held for the reason the purge holds them.
      await services.sync.withDrainsHeld(companyId, () async {
        await services.company.deleteCompany(
          companyId: companyId,
          // Read by the server only when the account goes with this company,
          // which is the only time the reasons are asked.
          cancellationMessage: isHosted ? reasonMessage : '',
          cancellationReason: isHosted ? reason?.slug : null,
          appleAuthorizationCode: appleAuthorizationCode,
          // A web code was issued through the sign-in window's return URL,
          // and Apple redeems it only with the same one.
          appleRedirectUri: appleAuthorizationCode != null && WebSignIn.isWeb
              ? WebSignIn.appleRedirectUri
              : null,
        );
        try {
          await services.auth.localData.wipeCompany(
            companyId,
            DisposalReason.companyGoneOnServer,
          );
        } catch (_) {
          /* non-fatal */
        }
      });

      // Re-read the session in case a background `/refresh` updated
      // `companies` mid-call.
      final postSession = services.auth.session.value;
      final remaining = (postSession?.companies ?? const [])
          .where((c) => c.id != companyId)
          .toList();
      // A failed switch leaves the session pointed at the company we just
      // deleted and wiped, with no way back — fall through to the sign-out
      // branch so the user lands somewhere coherent instead of a dead shell.
      //
      // When the account went with this company, the server also deleted
      // this user (`CompanyController::destroy` force-deletes every user of
      // the account's last company), so a company left in the session from
      // ANOTHER account can't be switched into either: its token is the
      // deleted user's. Sign out, as for the last company.
      if (remaining.isEmpty || accountGoes) {
        // The account is gone: revoke this app's Google grant as well, as
        // admin-portal did on deleting the last company. Best effort.
        unawaited(GoogleOAuth.disconnect());
      }
      final switched =
          !accountGoes &&
          remaining.isNotEmpty &&
          (await services.auth.switchCompany(remaining.first.id)) ==
              SwitchCompanyResult.ok;
      if (switched) {
        try {
          // A company was just deleted + wiped locally; force a full
          // snapshot so the switched-to company's state is authoritative.
          await services.auth.refreshSession(fullSync: true);
        } catch (_) {
          /* non-fatal */
        }
        if (!mounted) return;
        _closeDialog();
        Notify.success(context, deleteSuccessMsg, messenger: messenger);
        context.go('/dashboard');
      } else {
        // Only this company's data was meant to go, and `wipeForCompany`
        // already took it. A plain `logout()` wipes the WHOLE store — every
        // other company's unsynced work with it, with no prompt — so keep the
        // store when anything is queued; the next sign-in drains it.
        final keepLocalData = await services.sync.hasUnsyncedWork();
        await services.auth.logout(
          data: keepLocalData
              ? LocalDataPolicy.keepUnlocked
              : LocalDataPolicy.destroy,
        );
        // Signing out moved the router to the login page, which took this
        // dialog with it. A plain pop here took the login page instead, and
        // left nothing on screen.
        _closeDialog();
        router?.go('/login');
      }
    } on PasswordRequiredException {
      _surface412(pwIncorrectMsg);
    } on PermissionDeniedException {
      _surface412(pwIncorrectMsg);
    } on UnauthorizedException {
      // The session has already ended, and the router is on the login page.
      services.passwordCache.clear();
      _closeDialog();
    } on ValidationException catch (e) {
      services.passwordCache.clear();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _feedbackError = e.fieldErrors['cancellation_message']?.firstOrNull;
        _passwordError = e.fieldErrors['password']?.firstOrNull;
        if (_feedbackError == null && _passwordError == null) {
          _topBannerError = e.message.isNotEmpty ? e.message : fallbackErrMsg;
        }
      });
    } on ConflictException {
      _fail(alreadyDeletedMsg);
    } on NetworkException {
      _fail(serverDidntRespondMsg);
    } on RateLimitedException {
      _fail(serverDidntRespondMsg);
    } on ServerException catch (e) {
      _fail(
        e.statusCode >= 500
            ? serverDidntRespondMsg
            : (e.message.isNotEmpty ? e.message : fallbackErrMsg),
      );
    } on Object catch (e, st) {
      _log.warning('Danger Zone ${widget.kind.name} failed', e, st);
      _fail(fallbackErrMsg);
    }
  }

  /// Shows [message] at the top of the dialog. For a failure that is nothing
  /// to do with a field, so the password's own error slot isn't misused.
  void _fail(String message) {
    widget.services.passwordCache.clear();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _topBannerError = message;
    });
  }

  /// Closes this dialog, and only this dialog: a no-op when the session's end
  /// has already removed it.
  void _closeDialog() {
    final route = _route;
    if (route == null || !route.isActive) return;
    final navigator = route.navigator;
    if (route.isCurrent) {
      navigator?.pop();
    } else {
      navigator?.removeRoute(route);
    }
  }

  void _surface412(String msg) {
    widget.services.passwordCache.clear();
    if (_credential != _DangerCredential.password) {
      // No field to mark — the refusal goes in the banner.
      if (!mounted) return;
      setState(() {
        _busy = false;
        _topBannerError = msg;
      });
      return;
    }
    // Detach the listener around the clear() so its `setState` doesn't race
    // with the one we're about to call — otherwise the error briefly clears
    // and re-asserts in the same frame.
    _passwordCtrl.removeListener(_onPasswordChanged);
    _passwordCtrl.value = TextEditingValue.empty;
    _passwordCtrl.addListener(_onPasswordChanged);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _passwordError = msg;
    });
    _passwordFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final title = Semantics(
      header: true,
      headingLevel: 1,
      child: Text(_titleFor(context, widget.kind, widget.services)),
    );
    final form = _form(context);
    return PopScope(
      canPop: _canPop,
      child: FormSaveScope(
        onSubmit: _submit,
        enabled: _canSubmit,
        child: widget.sheet
            ? _sheetLayout(context, title: title, form: form)
            : AlertDialog(
                // The title scrolls with the form, so a short window (a phone
                // on its side) still has room for a field over the buttons.
                scrollable: true,
                title: title,
                content: SizedBox(width: 432, child: form),
                actions: [_footer(context)],
              ),
      ),
    );
  }

  Widget _sheetLayout(
    BuildContext context, {
    required Widget title,
    required Widget form,
  }) {
    final gap = InSpacing.lg(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(gap),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DefaultTextStyle.merge(
                  style: Theme.of(context).textTheme.titleLarge,
                  child: title,
                ),
                SizedBox(height: InSpacing.md(context)),
                form,
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(gap, InSpacing.sm, gap, gap),
          child: _footer(context),
        ),
      ],
    );
  }

  /// What went wrong, if anything, over Cancel and the delete: pinned, so a
  /// refusal shows beside the button that was pressed.
  Widget _footer(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_topBannerError != null) ...[
        Semantics(
          liveRegion: true,
          child: _ErrorBanner(message: _topBannerError!),
        ),
        SizedBox(height: InSpacing.md(context)),
      ],
      Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: InSpacing.md(context),
        runSpacing: InSpacing.sm,
        children: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(context.tr('cancel')),
          ),
          PrimaryDialogAction(
            variant: DialogActionVariant.destructive,
            label: _titleFor(context, widget.kind, widget.services),
            enabled: _canSubmit,
            busy: _busy,
            autofocus: false,
            // It starts disabled, so Enter can't reach it yet.
            showEnterHint: false,
            onPressed: _submit,
          ),
        ],
      ),
    ],
  );

  Widget _form(BuildContext context) {
    final tokens = context.inTheme;
    final muted = TextStyle(color: tokens.ink2);
    final gap = SizedBox(height: InSpacing.lg(context));
    final session = widget.services.auth.session.value;
    final companyName = session?.currentCompany?.displayName ?? '';
    final isDelete = widget.kind == _DangerKind.delete;
    final accountGoes = isDelete && _deletesAccount(widget.services.auth);
    // Purge keeps its free-text message. A delete asks why only when it takes
    // the whole account on a hosted server: the hosted server reads the
    // reason then, and throws it away for a company that leaves the account
    // standing.
    final asksWhy = !isDelete || ((session?.isHosted ?? false) && accountGoes);
    final feedbackLabel = context.tr('cancellation_message');
    final confirmLabel = context
        .tr('please_type_to_confirm')
        .replaceFirst(':value', _expectedConfirm);
    final credential = _credential;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          !isDelete
              ? context.tr('purge_data_scope')
              : context.tr(
                  accountGoes
                      ? 'delete_account_warning'
                      : 'delete_company_warning',
                  {
                    'company': companyName.isEmpty
                        ? context.tr('untitled_company')
                        : companyName,
                  },
                ),
          style: muted,
        ),
        if (isDelete && (session?.hasActiveIapPlan ?? false)) ...[
          SizedBox(height: InSpacing.sm),
          Text(context.tr(_storeBilledNoteKey), style: muted),
        ],
        if (isDelete) ...[
          SizedBox(height: InSpacing.xs),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('danger_export_first'),
              style: TextButton.styleFrom(
                foregroundColor: tokens.accentInk,
                // Its text lines up with the paragraph above it.
                padding: const EdgeInsetsDirectional.only(end: 8),
                minimumSize: Size(
                  0,
                  Env.isTouchPrimary ? InSizes.touchTarget : 36,
                ),
              ),
              icon: const Icon(Icons.download_outlined, size: 18),
              label: Text(context.tr('export_data_first')),
              onPressed: _busy ? null : () => Navigator.of(context).pop(true),
            ),
          ),
        ],
        // Someone who can't delete yet hears it before filling anything in.
        if (credential == _DangerCredential.setPassword) ...[
          gap,
          Text(context.tr('please_set_a_password'), style: muted),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () {
                final router = GoRouter.of(context);
                Navigator.of(context).pop();
                router.go('/settings/user_details/password');
              },
              child: Text(context.tr('set_password')),
            ),
          ),
        ] else ...[
          if (asksWhy) ...[
            gap,
            if (isDelete)
              _CancellationReasons(
                selected: _reason,
                detailControllers: _detailCtrls,
                enabled: !_busy,
                error: _feedbackError,
                // Optional, so picking the same one again takes it back.
                onSelected: (reason) => setState(() {
                  _reason = identical(_reason, reason) ? null : reason;
                  _feedbackError = null;
                }),
              )
            else
              LabeledField(
                label: feedbackLabel,
                child: TextField(
                  enabled: !_busy,
                  controller: _feedbackCtrl,
                  minLines: 2,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: feedbackLabel,
                    errorText: _feedbackError,
                  ),
                  // No textInputAction: a multi-line field must keep Return
                  // for newlines, and Flutter derives `newline` from
                  // maxLines. `.next` here made Return move focus instead.
                ),
              ),
          ],
          gap,
          LabeledField(
            label: confirmLabel,
            child: TextField(
              key: const ValueKey('danger_confirm'),
              // Not over a question: on a phone the keyboard would cover it.
              autofocus: !asksWhy,
              enabled: !_busy,
              controller: _confirmCtrl,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: confirmLabel,
                // Always there, so a match doesn't move the text.
                suffixIcon: ExcludeSemantics(
                  child: Icon(
                    Icons.check,
                    size: 18,
                    color: _confirmMatches ? tokens.ink2 : Colors.transparent,
                  ),
                ),
              ),
              textInputAction: credential == _DangerCredential.password
                  ? TextInputAction.next
                  : TextInputAction.done,
              onSubmitted: credential == _DangerCredential.password
                  ? null
                  : (_) => _submit(),
            ),
          ),
          if (credential == _DangerCredential.apple ||
              credential == _DangerCredential.microsoft) ...[
            SizedBox(height: InSpacing.md(context)),
            Row(
              children: [
                if (credential == _DangerCredential.apple)
                  const Icon(Icons.apple)
                else
                  const MicrosoftLogo(size: 24),
                SizedBox(width: InSpacing.sm),
                Expanded(
                  child: Text(
                    context.tr(
                      credential == _DangerCredential.apple
                          ? 'confirm_with_apple'
                          : 'confirm_with_microsoft',
                    ),
                    style: muted,
                  ),
                ),
              ],
            ),
          ] else if (credential == _DangerCredential.password) ...[
            SizedBox(height: InSpacing.md(context)),
            LabeledField(
              label: context.tr('password'),
              child: TextField(
                key: const ValueKey('danger_password'),
                enabled: !_busy,
                controller: _passwordCtrl,
                focusNode: _passwordFocus,
                obscureText: _obscure,
                keyboardType: TextInputType.visiblePassword,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: context.tr('password'),
                  errorText: _passwordError,
                  suffixIcon: Focus(
                    canRequestFocus: false,
                    child: IconButton(
                      tooltip: context.tr(
                        _obscure ? 'show_password' : 'hide_password',
                      ),
                      icon: Icon(
                        _obscure ? Icons.visibility : Icons.visibility_off,
                      ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                ),
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      padding: EdgeInsets.all(InSpacing.md(context)),
      decoration: BoxDecoration(
        color: tokens.overdueSoft,
        borderRadius: BorderRadius.circular(InRadii.r2),
        border: Border.all(color: tokens.overdue.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: tokens.overdue, size: 18),
          SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(message, style: TextStyle(color: tokens.ink)),
          ),
        ],
      ),
    );
  }
}

String _titleFor(BuildContext context, _DangerKind kind, Services services) {
  if (kind == _DangerKind.purge) return context.tr('purge_data');
  return _deletesAccount(services.auth)
      ? context.tr('delete_account')
      : context.tr('delete_company');
}

/// Whether deleting the active company takes the whole account with it
/// (`AuthRepository.deletesAccount`). Decides the Delete Company / Cancel
/// Account wording and whether the cancellation reasons are asked, which the
/// server reads only when the account goes.
bool _deletesAccount(AuthRepository auth) {
  final companyId = auth.session.value?.currentCompanyId ?? '';
  return auth.deletesAccount(companyId);
}

enum _DangerCredential {
  /// The password field.
  password,

  /// "Confirm with Apple" on Continue — `X-API-OAUTH-PASSWORD`.
  apple,

  /// "Confirm with Microsoft" on Continue (web) — `X-API-OAUTH-PASSWORD`.
  microsoft,

  /// Nothing: the server lets this OAuth user through without one.
  none,

  /// No password and no route the server accepts — point at the Password tab.
  setPassword,
}

/// Cancel Account's "why are you leaving" list (`kCancellationReasons`):
/// optional, one reason, and under a reason that asks for one, a text box.
///
/// Hand-built rather than a `RadioGroup`: below 600 px this dialog is a
/// `showModalBottomSheet`, where `RadioGroup` crashes mid-frame
/// (`overridable_radio_field.dart`, `entity_sort_filter_sheet.dart`).
class _CancellationReasons extends StatelessWidget {
  const _CancellationReasons({
    required this.selected,
    required this.detailControllers,
    required this.enabled,
    required this.error,
    required this.onSelected,
  });

  final CancellationReason? selected;
  final Map<String, TextEditingController> detailControllers;
  final bool enabled;
  final String? error;
  final ValueChanged<CancellationReason> onSelected;

  static const double _inset = 12;
  static const double _iconSize = 20;

  /// Where each reason's text starts, so its detail box lines up under it.
  static const double _textStart = _inset + _iconSize + _inset;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final rows = <Widget>[];
    for (final reason in kCancellationReasons) {
      final isSelected = identical(reason, selected);
      if (rows.isNotEmpty) {
        rows.add(Divider(height: 1, thickness: 1, color: tokens.border));
      }
      rows.add(
        MergeSemantics(
          key: ValueKey('cancellation_reason_${reason.slug}'),
          child: Semantics(
            inMutuallyExclusiveGroup: true,
            checked: isSelected,
            child: InkWell(
              onTap: enabled ? () => onSelected(reason) : null,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: Env.isTouchPrimary ? InSizes.touchTarget : 36,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: _inset,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        size: _iconSize,
                        // `accentInk`: the accent is user-chosen and may be
                        // white, which a mark on the surface would vanish
                        // into (docs/accent-colour.md).
                        color: isSelected ? tokens.accentInk : tokens.ink3,
                      ),
                      const SizedBox(width: _inset),
                      Expanded(
                        child: Text(
                          context.tr(reason.labelKey),
                          style: TextStyle(color: tokens.ink, fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final detailKey = reason.detailKey;
      final controller = detailControllers[reason.slug];
      // Only this box is ever added or removed — never a wrapper around a
      // focused field (CLAUDE.md § Forms). Focus stays on the reason just
      // picked: jumping into the box would raise the keyboard over the sheet.
      if (isSelected && detailKey != null && controller != null) {
        final prompt = context.tr(detailKey);
        final multiline = reason.detailIsMultiline;
        rows.add(
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: _textStart,
              end: _inset,
              top: 2,
              bottom: _inset,
            ),
            child: LabeledField(
              label: prompt,
              child: TextField(
                key: ValueKey('cancellation_detail_${reason.slug}'),
                enabled: enabled,
                controller: controller,
                minLines: multiline ? 2 : 1,
                maxLines: multiline ? 4 : 1,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: prompt),
                // A multi-line box keeps Return for newlines (Flutter derives
                // `newline` from maxLines); a one-line one moves on, as the
                // type-to-confirm field does.
                textInputAction: multiline ? null : TextInputAction.next,
              ),
            ),
          ),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          headingLevel: 2,
          child: Text.rich(
            TextSpan(
              text: context.tr('why_are_you_leaving_label'),
              style: TextStyle(color: tokens.ink, fontWeight: FontWeight.w600),
              children: [
                // Its own key, parentheses included: full-width in Chinese
                // and Japanese, and Transifex's `optional` is blank or wrong
                // in many locales.
                TextSpan(
                  text: ' ${context.tr('cancellation_reasons_optional')}',
                  style: TextStyle(
                    color: tokens.ink3,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: InSpacing.sm),
        // Its own Material, so a row's hover and splash paint inside the
        // border.
        Material(
          type: MaterialType.transparency,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: tokens.border),
            borderRadius: BorderRadius.circular(InRadii.r2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        ),
        if (error != null)
          Padding(
            padding: EdgeInsets.only(top: InSpacing.xs),
            child: Text(
              error!,
              style: TextStyle(color: tokens.overdue, fontSize: 12),
            ),
          ),
      ],
    );
  }
}
