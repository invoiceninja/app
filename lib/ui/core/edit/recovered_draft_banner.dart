import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';

/// The strip above an editor that found unsaved changes nobody closed for
/// its record — the app went (a crash, a force-quit, an OS kill) with the
/// form holding them (docs/unsaved-edit-drafts.md). **Restore** puts them in
/// the form, unsaved; **Discard** deletes them. Never in the way: the form
/// below works as usual while it shows, and nothing is saved by either.
///
/// Shaped like `SyncFirstBanner`, in the warning tint `UnsavedLabel` uses,
/// with the text in [InTheme.ink] — the warning ink on its own soft tint is
/// short of AA at this size.
/// Below this width the buttons go under the text.
const double _kStackBelow = 560;

class RecoveredDraftBanner extends StatelessWidget {
  const RecoveredDraftBanner({
    required this.when,
    required this.recordChanged,
    required this.onRestore,
    required this.onDiscard,
    super.key,
  });

  /// When the draft was last written, in the company's format; null when the
  /// formatter is not ready yet.
  final String? when;

  /// The record as stored differs from the one the draft was made on — the
  /// server or another device changed it since.
  final bool recordChanged;

  final VoidCallback onRestore;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final at = when;
    final title = at == null || at.isEmpty
        ? context.tr('unsaved_draft_recovered_undated')
        : context.tr('unsaved_draft_recovered', {'date': at});
    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        key: const ValueKey('recovered-draft-banner'),
        color: tokens.warningSoft,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: InSpacing.lg(context),
              vertical: InSpacing.sm,
            ),
            // Beside the text where it fits; under it on a phone, where two
            // buttons beside it left the sentence three words a line.
            child: LayoutBuilder(
              builder: (context, constraints) {
                final text = Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(top: 1),
                      child: Icon(
                        Icons.restore_outlined,
                        size: 18,
                        color: tokens.warning,
                      ),
                    ),
                    const SizedBox(width: InSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              color: tokens.ink,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            context.tr(
                              recordChanged
                                  ? 'unsaved_draft_record_changed'
                                  : 'unsaved_draft_restore_hint',
                            ),
                            style: TextStyle(color: tokens.ink2, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
                final buttons = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      key: const ValueKey('recovered-draft-discard'),
                      onPressed: onDiscard,
                      style: TextButton.styleFrom(
                        foregroundColor: tokens.ink2,
                        minimumSize: const Size(64, 36),
                      ),
                      child: Text(context.tr('discard')),
                    ),
                    TextButton(
                      key: const ValueKey('recovered-draft-restore'),
                      onPressed: onRestore,
                      style: TextButton.styleFrom(
                        foregroundColor: tokens.accentInk,
                        minimumSize: const Size(64, 36),
                      ),
                      child: Text(
                        context.tr('restore'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                );
                if (constraints.maxWidth < _kStackBelow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      text,
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: buttons,
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: text),
                    const SizedBox(width: InSpacing.sm),
                    buttons,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
