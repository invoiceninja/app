import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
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

const kAccountManagementDangerZoneSearchKeys = <String>[
  'purge_data',
  'delete_company',
  'cancel_account',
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
    final services = context.read<Services>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final fallback = context.tr('exported_data');
    setState(() => _busy = true);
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
      if (!mounted) return;
      Notify.success(context, successMsg, messenger: messenger);
    } on DemoModeException {
      if (!mounted) return;
      Notify.warning(
        context,
        context.tr('demo_mode_disabled'),
        messenger: messenger,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      Notify.error(
        context,
        context.tr('error_title'),
        error: e,
        messenger: messenger,
      );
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
            : context.tr('cancel_account');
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
                context.tr(switch (store) {
                  PurchaseStore.appStore => 'store_billed_delete_note_apple',
                  PurchaseStore.googlePlay => 'store_billed_delete_note_google',
                  null => 'store_billed_delete_note',
                }),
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

enum _DangerKind { purge, delete }

Future<void> _openDangerDialog(
  BuildContext context, {
  required _DangerKind kind,
}) async {
  final services = context.read<Services>();
  final narrow = MediaQuery.sizeOf(context).width < 600;
  if (narrow) {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      // viewInsets.bottom lifts the sheet content above the keyboard — the
      // sheet host doesn't do this automatically when isScrollControlled.
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: InSpacing.lg(ctx),
          right: InSpacing.lg(ctx),
          top: InSpacing.lg(ctx),
          bottom: InSpacing.lg(ctx) + MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: _DangerDialogBody(
          kind: kind,
          services: services,
          showTitle: true,
        ),
      ),
    );
  } else {
    await showDialog<void>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      barrierDismissible: false,
      builder: (ctx) => _DangerDialogShell(kind: kind, services: services),
    );
  }
}

class _DangerDialogShell extends StatelessWidget {
  const _DangerDialogShell({required this.kind, required this.services});

  final _DangerKind kind;
  final Services services;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_titleFor(context, kind, services)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: _DangerDialogBody(kind: kind, services: services),
      ),
      contentPadding: EdgeInsets.fromLTRB(
        InSpacing.lg(context),
        InSpacing.md(context),
        InSpacing.lg(context),
        0,
      ),
    );
  }
}

class _DangerDialogBody extends StatefulWidget {
  const _DangerDialogBody({
    required this.kind,
    required this.services,
    this.showTitle = false,
  });

  final _DangerKind kind;
  final Services services;

  /// Render the action title at the top of the scroll body. The bottom-sheet
  /// (narrow) path uses this since it has no `AlertDialog` title chrome of its
  /// own; the wide `_DangerDialogShell` supplies the title via
  /// `AlertDialog.title` and leaves this false.
  final bool showTitle;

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

  bool get _canSubmit {
    if (_busy || _submitting) return false;
    if (_confirmCtrl.text.trim().toLowerCase() != _expectedConfirm) {
      return false;
    }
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
        Navigator.of(context).pop();
        Notify.success(context, purgeSuccessMsg, messenger: messenger);
        context.go('/dashboard');
        return;
      }

      // Delete via outbox.
      final rowId = await services.company.deleteCompany(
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
      await services.sync.drainOnce(companyId: companyId);
      final terminal = await services.db.outboxDao.byId(rowId);
      if (terminal != null) {
        services.passwordCache.clear();
        if (!mounted) return;
        _surfaceTerminal(
          terminal,
          pwIncorrectMsg: pwIncorrectMsg,
          alreadyDeletedMsg: alreadyDeletedMsg,
          serverDidntRespondMsg: serverDidntRespondMsg,
          fallbackErrMsg: fallbackErrMsg,
          messenger: messenger,
        );
        return;
      }

      // Row cleared → success. Re-read session AFTER the drain in case a
      // background `/refresh` updated `companies` mid-call.
      final postSession = services.auth.session.value;
      final remaining = (postSession?.companies ?? const [])
          .where((c) => c.id != companyId)
          .toList();
      try {
        await services.auth.localData.wipeCompany(
          companyId,
          DisposalReason.companyGoneOnServer,
        );
      } catch (_) {
        /* non-fatal */
      }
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
        Navigator.of(context).pop();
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
        if (!mounted) return;
        Navigator.of(context).pop();
        context.go('/login');
      }
    } on PasswordRequiredException {
      _surface412(pwIncorrectMsg);
    } on ServerException catch (e) {
      services.passwordCache.clear();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _topBannerError = fallbackErrMsg;
      });
      Notify.error(context, fallbackErrMsg, error: e, messenger: messenger);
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
    } on ApiException catch (e) {
      services.passwordCache.clear();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _topBannerError = fallbackErrMsg;
      });
      Notify.error(context, fallbackErrMsg, error: e, messenger: messenger);
    }
  }

  /// Map the terminal outbox row state into the right error slot.
  ///
  /// Password failures (403 / 412) → `_passwordError` + clear + refocus.
  /// Validation field errors (422 with recognised keys) → field `errorText`.
  /// Everything else (409 / 5xx / 429 / network / corrupt row / unknown) →
  /// `_topBannerError` so the password slot isn't misused.
  void _surfaceTerminal(
    OutboxRow terminal, {
    required String pwIncorrectMsg,
    required String alreadyDeletedMsg,
    required String serverDidntRespondMsg,
    required String fallbackErrMsg,
    required ScaffoldMessengerState? messenger,
  }) {
    final code = terminal.lastStatusCode;
    if (code == 403 || code == 412) {
      _surface412(pwIncorrectMsg);
      return;
    }
    // 422 — field errors. Only route to a specific field when the server
    // names one we render; otherwise treat as a top-of-dialog message so
    // the user isn't blamed for the wrong slot (e.g. "payload could not be
    // decoded" never belongs under the password field).
    if (terminal.fieldErrorsJson != null) {
      try {
        final errs =
            jsonDecode(terminal.fieldErrorsJson!) as Map<String, dynamic>;
        final pwErr = (errs['password'] as List?)?.cast<String>().firstOrNull;
        final fbErr = (errs['cancellation_message'] as List?)
            ?.cast<String>()
            .firstOrNull;
        if (pwErr != null || fbErr != null) {
          setState(() {
            _busy = false;
            _passwordError = pwErr;
            _feedbackError = fbErr;
          });
          return;
        }
        // Unknown field key — show the message at the top.
        final firstMsg = errs.values
            .whereType<List<dynamic>>()
            .map((v) => v.cast<String>())
            .where((v) => v.isNotEmpty)
            .map((v) => v.first)
            .firstOrNull;
        setState(() {
          _busy = false;
          _topBannerError = firstMsg ?? terminal.lastError ?? fallbackErrMsg;
        });
        return;
      } catch (_) {
        /* fall through to status-code branch */
      }
    }
    switch (code) {
      case 401:
        // Sync engine already routed this through onUnauthorized → /login.
        // Pop the dialog so the redirect lands on a clean route.
        Navigator.of(context).pop();
        Notify.warning(context, fallbackErrMsg, messenger: messenger);
        return;
      case 409:
        setState(() {
          _busy = false;
          _topBannerError = alreadyDeletedMsg;
        });
        return;
      case null:
        setState(() {
          _busy = false;
          _topBannerError = serverDidntRespondMsg;
        });
        return;
      default:
        if (code >= 500 || code == 429) {
          setState(() {
            _busy = false;
            _topBannerError = serverDidntRespondMsg;
          });
        } else {
          setState(() {
            _busy = false;
            _topBannerError = terminal.lastError?.isNotEmpty == true
                ? terminal.lastError
                : fallbackErrMsg;
          });
        }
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
    final tokens = context.inTheme;
    final services = widget.services;
    final session = services.auth.session.value;
    final companyName = session?.currentCompany?.displayName ?? '';
    final isHosted = session?.isHosted ?? false;
    final scope = _scopeText(
      context,
      kind: widget.kind,
      companyName: companyName,
    );
    // Purge keeps its free-text message. A delete asks why only when it takes
    // the whole account on a hosted server: the hosted server reads the
    // reason then, and throws it away for a company that leaves the account
    // standing.
    final showFeedback = widget.kind == _DangerKind.purge;
    final showReasons =
        widget.kind == _DangerKind.delete &&
        isHosted &&
        _deletesAccount(services.auth);
    final feedbackLabel = context.tr('cancellation_message');

    return PopScope(
      canPop: _canPop,
      child: FormSaveScope(
        onSubmit: _submit,
        enabled: _canSubmit,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.showTitle) ...[
                Text(
                  _titleFor(context, widget.kind, services),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                SizedBox(height: InSpacing.md(context)),
              ],
              if (_topBannerError != null) ...[
                _ErrorBanner(message: _topBannerError!),
                SizedBox(height: InSpacing.md(context)),
              ],
              if (widget.kind == _DangerKind.delete &&
                  companyName.isNotEmpty) ...[
                Text(
                  companyName,
                  style: TextStyle(
                    color: tokens.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: InSpacing.md(context)),
              ] else if (scope.isNotEmpty) ...[
                Text(scope, style: TextStyle(color: tokens.ink2)),
                SizedBox(height: InSpacing.md(context)),
              ],
              LabeledField(
                label: context
                    .tr('please_type_to_confirm')
                    .replaceFirst(':value', _expectedConfirm),
                child: TextField(
                  autofocus: true,
                  enabled: !_busy,
                  controller: _confirmCtrl,
                  decoration: InputDecoration(
                    labelText: context
                        .tr('please_type_to_confirm')
                        .replaceFirst(':value', _expectedConfirm),
                  ),
                  textInputAction: TextInputAction.next,
                ),
              ),
              if (showFeedback) ...[
                SizedBox(height: InSpacing.md(context)),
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
              if (showReasons) ...[
                SizedBox(height: InSpacing.md(context)),
                _CancellationReasons(
                  selected: _reason,
                  detailControllers: _detailCtrls,
                  enabled: !_busy,
                  error: _feedbackError,
                  onSelected: (reason) => setState(() {
                    _reason = reason;
                    _feedbackError = null;
                  }),
                ),
              ],
              SizedBox(height: InSpacing.md(context)),
              if (_credential == _DangerCredential.apple ||
                  _credential == _DangerCredential.microsoft)
                Row(
                  children: [
                    if (_credential == _DangerCredential.apple)
                      const Icon(Icons.apple)
                    else
                      const MicrosoftLogo(size: 24),
                    SizedBox(width: InSpacing.sm),
                    Expanded(
                      child: Text(
                        context.tr(
                          _credential == _DangerCredential.apple
                              ? 'confirm_with_apple'
                              : 'confirm_with_microsoft',
                        ),
                        style: TextStyle(color: tokens.ink2),
                      ),
                    ),
                  ],
                )
              else if (_credential == _DangerCredential.setPassword) ...[
                Text(
                  context.tr('please_set_a_password'),
                  style: TextStyle(color: tokens.ink2),
                ),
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
              ] else if (_credential == _DangerCredential.password)
                LabeledField(
                  label: context.tr('password'),
                  child: TextField(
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
              SizedBox(height: InSpacing.lg(context)),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: InSpacing.md(context),
                runSpacing: InSpacing.sm,
                children: [
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(64, 40),
                    ),
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: Text(context.tr('cancel')),
                  ),
                  PrimaryDialogAction(
                    variant: DialogActionVariant.destructive,
                    label: context.tr('continue'),
                    enabled: _canSubmit,
                    busy: _busy,
                    autofocus: false,
                    onPressed: _submit,
                  ),
                ],
              ),
              SizedBox(height: InSpacing.md(context)),
            ],
          ),
        ),
      ),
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
      ? context.tr('cancel_account')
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

String _scopeText(
  BuildContext context, {
  required _DangerKind kind,
  required String companyName,
}) {
  if (kind == _DangerKind.purge) {
    return context.tr('purge_data_scope');
  }
  return '';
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

  /// The leading radio icon's slot plus the gap after it: where each tile's
  /// title starts, so a detail box lines up under it.
  static const double _iconSlot = 24;
  static const double _titleGap = 12;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final rows = <Widget>[];
    for (final reason in kCancellationReasons) {
      final isSelected = identical(reason, selected);
      rows.add(
        Semantics(
          inMutuallyExclusiveGroup: true,
          checked: isSelected,
          child: ListTile(
            key: ValueKey('cancellation_reason_${reason.slug}'),
            contentPadding: EdgeInsets.zero,
            minLeadingWidth: _iconSlot,
            horizontalTitleGap: _titleGap,
            enabled: enabled,
            leading: ExcludeSemantics(
              child: Icon(
                isSelected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                // `accentInk`: the accent is user-chosen and may be white,
                // which a mark on the surface would vanish into
                // (docs/accent-colour.md).
                color: isSelected ? tokens.accentInk : tokens.ink2,
              ),
            ),
            title: Text(context.tr(reason.labelKey)),
            onTap: enabled ? () => onSelected(reason) : null,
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
            padding: EdgeInsetsDirectional.only(
              start: _iconSlot + _titleGap,
              bottom: InSpacing.sm,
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
                // type-to-confirm field above does.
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
        Text.rich(
          TextSpan(
            text: context.tr('reason_for_canceling'),
            // Its own key, parentheses included: full-width in Chinese and
            // Japanese, and Transifex's `optional` is blank or wrong in many
            // locales.
            children: [
              TextSpan(text: ' ${context.tr('cancellation_reasons_optional')}'),
            ],
          ),
          style: LabeledField.textStyle(context),
        ),
        SizedBox(height: InSpacing.xs),
        ...rows,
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
