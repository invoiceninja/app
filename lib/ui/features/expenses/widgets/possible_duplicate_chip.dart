import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';

/// "Possible duplicate" on an expense row: an icon and the words, in the
/// caution colour, on the newer of two expenses that look alike
/// (`docs/expense-duplicates.md`). Words, not an icon alone, because the row
/// gives no other hint of what the icon would mean.
class PossibleDuplicateChip extends StatelessWidget {
  const PossibleDuplicateChip({super.key, this.maxLines = 1});

  /// 2 in the wide table's fixed-width end slot, where the words wrap under
  /// each other rather than lose their second half.
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final tone = context.inTheme.warning;
    final label = context.tr('possible_duplicate');
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.file_copy_outlined, size: 13, color: tone),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: tone,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
