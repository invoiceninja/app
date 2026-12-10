import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/sync/require_synced.dart';

final _log = Logger('SyncFirstBanner');

/// Persistent strip shown on a detail/edit screen whose record is still an
/// offline-created `tmp_` placeholder, in place of a "sync first" toast for
/// every action. Renders nothing once the record has a real server id (or for
/// a brand-new unsaved entity, where [entityId] is null).
///
/// **Only when it is news.** Every new record starts as a `tmp_` placeholder,
/// and online the server answers in about a second, so the strip flashed over
/// every create and was gone before it could be read (Hillel, 2026-12-06). It
/// waits [appearAfter] before it shows.
///
/// **It says what is happening.** A save leaves the form before the server has
/// answered, so on a slow server the strip stood over a create that was on its
/// way, saying it would go "when you're online" over a Sync now with nothing
/// to do (a beta user, 2026-12-08). On its way, it now says so, with no
/// button; waiting to be sent again, it offers Sync now; failed, the Outbox.
///
/// **A create that has landed is synced.** An editor can stay on a new
/// record's `tmp_` id after its create landed (the user was still in the
/// form), and a strip that first looked after the landing found no create and
/// said "not synced yet" over a Sync now with nothing to send
/// (invoiceninja/app#246). A `tmp_` id with an `id_remap` row says nothing.
///
/// Mirrors [OfflineBanner]'s slim-strip shape.
class SyncFirstBanner extends StatefulWidget {
  const SyncFirstBanner({required this.entityId, super.key});

  /// The viewed/edited record's id. The banner renders only when this is a
  /// local `tmp_` placeholder.
  final String? entityId;

  /// How long an online record may stay unsynced before the strip says so —
  /// longer than an ordinary create takes to come back.
  static const Duration appearAfter = Duration(seconds: 3);

  @override
  State<SyncFirstBanner> createState() => _SyncFirstBannerState();
}

/// What the strip is about.
enum _Create { unknown, sending, waiting, failed }

class _SyncFirstBannerState extends State<SyncFirstBanner> {
  Timer? _timer;

  /// [SyncFirstBanner.appearAfter] has passed with the record still unsynced.
  bool _due = false;

  /// Sync now was pressed, and its pass has not ended.
  bool _asked = false;

  /// Where the record's create stands, and whether there has been one: none
  /// yet (or ever) reads as unknown, and one that has gone has landed.
  StreamSubscription<({String state, int nextAttemptAt})?>? _creates;
  ({String state, int nextAttemptAt})? _create;
  bool _hadCreate = false;

  /// The record's create has landed: its `tmp_` id maps to a real one.
  bool _landed = false;

  /// How long a create that could go out may sit before Sync now is offered:
  /// it may be behind a long upload, or nothing may be sending at all.
  static const Duration _stuckAfter = Duration(seconds: 15);

  bool get _unsynced {
    final id = widget.entityId;
    return id != null && isUnsynced(id);
  }

  void _arm() {
    _timer?.cancel();
    unawaited(_creates?.cancel());
    _due = false;
    _asked = false;
    _creates = null;
    _create = null;
    _hadCreate = false;
    _landed = false;
    final id = widget.entityId;
    if (id == null || !_unsynced) return;
    // Read while it waits, so it opens knowing what to say.
    final services = context.read<Services?>();
    _creates = services?.db.outboxDao.watchCreate(id).listen((create) {
      if (!mounted) return;
      _create = create;
      _hadCreate |= create != null;
      // No create, and none seen: one that landed before this looked.
      if (create == null && !_hadCreate) unawaited(_readLanded(services, id));
      if (_due) setState(() {});
    });
    _timer = Timer(SyncFirstBanner.appearAfter, () {
      if (!mounted) return;
      setState(() => _due = true);
      if (_creates == null) return;
      // "Stuck" comes of time passing, which no stream says.
      _timer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (mounted) setState(() {});
      });
    });
  }

  Future<void> _readLanded(Services services, String id) async {
    final String? realId;
    try {
      realId = await services.db.idRemapDao.resolveAnyType(id);
    } catch (_) {
      return;
    }
    if (!mounted || realId == null || widget.entityId != id) return;
    setState(() => _landed = true);
  }

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void didUpdateWidget(SyncFirstBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entityId != widget.entityId) _arm();
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_creates?.cancel());
    super.dispose();
  }

  _Create get _standing {
    final create = _create;
    if (create == null) return _Create.unknown;
    switch (create.state) {
      case 'in_flight':
        return _Create.sending;
      case 'pending':
        final waited =
            DateTime.now().millisecondsSinceEpoch - create.nextAttemptAt;
        return waited >= 0 && waited < _stuckAfter.inMilliseconds
            ? _Create.sending
            : _Create.waiting;
      default:
        return _Create.failed;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_unsynced || !_due || _landed) return const SizedBox.shrink();
    // Landed: its id is about to follow.
    if (_create == null && _hadCreate) return const SizedBox.shrink();
    final standing = _standing;
    return _strip(
      context,
      _asked && standing != _Create.failed ? _Create.sending : standing,
    );
  }

  Widget _strip(BuildContext context, _Create create) {
    final tokens = context.inTheme;
    final (IconData icon, String message) = switch (create) {
      _Create.unknown => (Icons.cloud_upload_outlined, 'not_synced_yet'),
      _Create.sending => (Icons.cloud_upload_outlined, 'saving_to_server'),
      _Create.waiting => (
        Icons.cloud_upload_outlined,
        'not_saved_yet_retrying',
      ),
      _Create.failed => (Icons.cloud_off_outlined, 'could_not_save'),
    };
    final (String, VoidCallback)? action = switch (create) {
      _Create.sending => null,
      _Create.unknown || _Create.waiting => ('sync_now', _syncNow),
      _Create.failed => ('outbox', () => context.go('/sync/outbox')),
    };
    return Material(
      color: tokens.sentSoft,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: InSpacing.lg(context),
            vertical: InSpacing.sm,
          ),
          // The button's height either way, so the page under the strip
          // stays put as it comes and goes.
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Row(
              children: [
                Icon(icon, size: 18, color: tokens.sent),
                const SizedBox(width: InSpacing.sm),
                Expanded(
                  child: Text(
                    context.tr(message),
                    style: TextStyle(color: tokens.ink2, fontSize: 13),
                    // Two lines, not one: on a phone the sentence is cut off
                    // before it says what has not happened yet.
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (action case (final label, final onPressed)) ...[
                  const SizedBox(width: InSpacing.sm),
                  TextButton(
                    onPressed: onPressed,
                    style: TextButton.styleFrom(
                      foregroundColor: tokens.sent,
                      minimumSize: const Size(64, 36),
                    ),
                    child: Text(context.tr(label)),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _syncNow() async {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId;
    if (companyId == null || companyId.isEmpty) return;
    setState(() => _asked = true);
    try {
      await services.sync.flushNow(companyId: companyId);
    } catch (e) {
      // The row says why, in the Outbox; the strip goes back to waiting.
      _log.fine('Sync now failed: $e');
    } finally {
      if (mounted) setState(() => _asked = false);
    }
  }
}
