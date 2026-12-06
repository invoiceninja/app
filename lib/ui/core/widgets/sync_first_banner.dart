import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/sync/require_synced.dart';

/// Persistent strip shown on a detail/edit screen whose record is still an
/// offline-created `tmp_` placeholder. Replaces the repeated per-action "sync
/// first" toast wall with one always-visible explanation + a **Sync now**
/// action that kicks an outbox drain. Renders nothing once the record has a
/// real server id (or for a brand-new unsaved entity, where [entityId] is null).
///
/// **Only when it is news.** Every new record starts as a `tmp_` placeholder,
/// and online the server answers in about a second, so the strip flashed over
/// every create and was gone before it could be read (Hillel, 2026-12-06). It
/// now waits [appearAfter] before it shows — offline too, where the wait costs
/// nothing and asking the connectivity watcher would tie the strip to
/// `Services`.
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

class _SyncFirstBannerState extends State<SyncFirstBanner> {
  Timer? _timer;

  /// [SyncFirstBanner.appearAfter] has passed with the record still unsynced.
  bool _due = false;

  bool get _unsynced {
    final id = widget.entityId;
    return id != null && isUnsynced(id);
  }

  void _arm() {
    _timer?.cancel();
    _due = false;
    if (!_unsynced) return;
    _timer = Timer(SyncFirstBanner.appearAfter, () {
      if (mounted) setState(() => _due = true);
    });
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_unsynced || !_due) return const SizedBox.shrink();
    return _strip(context);
  }

  Widget _strip(BuildContext context) {
    final tokens = context.inTheme;
    return Material(
      color: tokens.sentSoft,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: InSpacing.lg(context),
            vertical: InSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(Icons.cloud_upload_outlined, size: 18, color: tokens.sent),
              const SizedBox(width: InSpacing.sm),
              Expanded(
                child: Text(
                  context.tr('not_synced_yet'),
                  style: TextStyle(color: tokens.ink2, fontSize: 13),
                  // Two lines, not one: on a phone the sentence is cut off
                  // before it says what has not happened yet.
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: InSpacing.sm),
              TextButton(
                onPressed: () => _syncNow(context),
                style: TextButton.styleFrom(
                  foregroundColor: tokens.sent,
                  minimumSize: const Size(64, 36),
                ),
                child: Text(context.tr('sync_now')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _syncNow(BuildContext context) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId;
    if (companyId == null || companyId.isEmpty) return;
    unawaited(services.sync.flushNow(companyId: companyId));
  }
}
