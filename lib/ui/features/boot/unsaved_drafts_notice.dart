import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/edit_draft_repository.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/edit/entity_edit_screen_scaffold.dart';
import 'package:admin/ui/core/sync/require_synced.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

final _log = Logger('UnsavedDraftsNotice');

/// The drafts the shell names: those of the session's company and user
/// that nobody closed, have an editor to go back to, and that no open editor
/// offers itself already — the one a restored route reopened shows its own
/// banner.
@visibleForTesting
List<EditDraftRow> draftsToAnnounce(
  List<EditDraftRow> orphans,
  EditDraftRepository repo,
) => [
  for (final row in orphans)
    if (row.route.isNotEmpty &&
        !repo.hasOpenEditor(
          companyId: row.companyId,
          entityType: row.entityType,
          recordId: row.recordId,
        ))
      row,
];

/// Tells the user, once per company per launch, that unsaved changes were
/// kept from an editor the app went without closing — a crash, a freeze
/// they force-quit, an OS kill (docs/unsaved-edit-drafts.md). A toast that
/// stays until dismissed or until the user moves to another screen, never a
/// dialog: nothing is lost by ignoring it, since each editor offers its own
/// draft again when it opens. **Restore** goes to the newest draft's editor,
/// which puts it in the form unsaved.
///
/// It belongs to the screen the app settled on. Left up, it rode over every
/// screen the user opened after (another client's editor, Email Settings),
/// naming a draft none of them holds — so the first move to another path
/// takes it down ([_withdrawOnLeave]).
///
/// Paints nothing. Mounted beside `LocalDataRecoveryNotice` and held like it
/// ([holdWhile]): never over the lock screen, never while no one is signed
/// in.
class UnsavedDraftsNotice extends StatefulWidget {
  const UnsavedDraftsNotice({
    required this.drafts,
    required this.session,
    required this.holdWhile,
    required this.toasts,
    required this.resolveTempId,
    this.contextOf,
    this.settle = const Duration(seconds: 2),
    super.key,
  });

  final EditDraftRepository drafts;
  final ValueListenable<AuthSession?> session;
  final ValueListenable<bool> holdWhile;
  final ToastController toasts;

  /// The real id a `tmp_` id became, or null — a draft filed under a new
  /// record's temp id goes to the record it became.
  final Future<String?> Function(String tempId) resolveTempId;

  /// A context inside the router's `Navigator`; null falls back to this
  /// widget's own.
  final BuildContext? Function()? contextOf;

  /// How long after the app settles to look: an editor the restored route
  /// reopens registers in that time, and offers its own draft.
  final Duration settle;

  @override
  State<UnsavedDraftsNotice> createState() => _UnsavedDraftsNoticeState();
}

class _UnsavedDraftsNoticeState extends State<UnsavedDraftsNotice> {
  Timer? _timer;

  /// The toast on screen, the router it watches and the path it was shown
  /// on ([_withdrawOnLeave]).
  int? _toastId;
  GoRouter? _router;
  String? _shownOn;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_schedule);
    widget.holdWhile.addListener(_schedule);
    _schedule();
  }

  @override
  void didUpdateWidget(UnsavedDraftsNotice old) {
    super.didUpdateWidget(old);
    if (old.session != widget.session) {
      old.session.removeListener(_schedule);
      widget.session.addListener(_schedule);
    }
    if (old.holdWhile != widget.holdWhile) {
      old.holdWhile.removeListener(_schedule);
      widget.holdWhile.addListener(_schedule);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _stopWatching();
    widget.session.removeListener(_schedule);
    widget.holdWhile.removeListener(_schedule);
    super.dispose();
  }

  /// Look once the app has settled on a company — again for each company the
  /// user switches to, each at most once per launch.
  void _schedule() {
    _timer?.cancel();
    if (widget.holdWhile.value) return;
    final session = widget.session.value;
    if (session == null || session.currentCompanyId.isEmpty) return;
    _timer = Timer(widget.settle, () => unawaited(_check(session)));
  }

  Future<void> _check(AuthSession session) async {
    if (!mounted || widget.holdWhile.value) return;
    final current = widget.session.value;
    if (current == null ||
        current.currentCompanyId != session.currentCompanyId ||
        current.userId != session.userId) {
      return;
    }
    final companyId = session.currentCompanyId;
    final userId = session.userId;
    final List<EditDraftRow> rows;
    try {
      rows = draftsToAnnounce(
        await widget.drafts.orphans(companyId: companyId, userId: userId),
        widget.drafts,
      );
    } catch (e, st) {
      _log.warning('Reading unsaved drafts failed', e, st);
      return;
    }
    if (!mounted || rows.isEmpty) return;
    if (!widget.drafts.announceOnce('$companyId|$userId')) return;
    final target = widget.contextOf?.call() ?? context;
    if (!target.mounted) return;
    final newest = rows.first;
    final label = newest.label.trim().isEmpty
        ? target.tr(newest.entityType)
        : newest.label.trim();
    final detail = rows.length == 1
        ? label
        : target.tr('unsaved_draft_toast_more', {
            'label': label,
            'count': '${rows.length - 1}',
          });
    final id = widget.toasts.show(
      variant: NotifyVariant.info,
      message: target.tr('unsaved_draft_toast'),
      detail: detail,
      untilDismissed: true,
      action: NotifyAction(
        target.tr('restore'),
        () => unawaited(_open(newest)),
      ),
    );
    if (id != null) _withdrawOnLeave(id, GoRouter.maybeOf(target));
  }

  /// Takes toast [id] down once the router leaves the path it was shown on:
  /// the toast names a draft of one editor, and the screens the user goes
  /// on to are not it. The editor still offers its own draft when opened.
  void _withdrawOnLeave(int id, GoRouter? router) {
    _stopWatching();
    if (router == null) return;
    _toastId = id;
    _router = router;
    _shownOn = router.routerDelegate.currentConfiguration.uri.path;
    router.routerDelegate.addListener(_onRouteChanged);
  }

  void _onRouteChanged() {
    final router = _router;
    final id = _toastId;
    if (router == null || id == null) return;
    if (router.routerDelegate.currentConfiguration.uri.path == _shownOn) {
      return;
    }
    _stopWatching();
    widget.toasts.dismiss(id);
  }

  void _stopWatching() {
    _router?.routerDelegate.removeListener(_onRouteChanged);
    _router = null;
    _toastId = null;
    _shownOn = null;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();

  /// Go to [row]'s editor, asking it to restore [row] as it opens.
  Future<void> _open(EditDraftRow row) async {
    var recordId = row.recordId;
    if (isUnsynced(recordId)) {
      recordId = await widget.resolveTempId(recordId) ?? recordId;
    }
    if (!mounted) return;
    final target = widget.contextOf?.call() ?? context;
    if (!target.mounted) return;
    EntityEditScreenScaffold.requestDraftRestore(
      companyId: row.companyId,
      route: row.route,
      recordId: recordId,
      draftId: row.id,
    );
    GoRouter.maybeOf(target)?.go(
      EntityEditScreenScaffold.draftEditorPath(
        route: row.route,
        recordId: recordId,
      ),
    );
  }
}
