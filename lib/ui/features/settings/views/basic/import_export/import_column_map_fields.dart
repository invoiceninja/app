import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';

/// A CSV import's column mapping: one full-width searchable field per CSV
/// column, the column name its label and its first sample value a caption
/// beneath it, choosing the server field (`client.name`, ...) the column
/// goes to, or Skip. Shared by Import | Export's CSV import and the "Switch
/// to Invoice Ninja" mapping review.
///
/// `''` is a sentinel "skip" entry so the picker still reads "Skip" for an
/// unmapped column while staying type-to-search (an entity's field list can
/// run 50+ deep). Full-width (not a 2-column row) so it stacks cleanly on
/// phones with no overflow.
class ImportColumnMapFields extends StatelessWidget {
  const ImportColumnMapFields({
    super.key,
    required this.columns,
    required this.sample,
    required this.available,
    required this.map,
    required this.onChanged,
    this.enabled = true,
    this.fieldLabel,
    this.hideFieldsMappedElsewhere = false,
  });

  /// The CSV's header names, in column order.
  final List<String> columns;

  /// Its first data row, parallel to [columns]; may be shorter.
  final List<String> sample;

  /// The server fields a column may go to.
  final List<String> available;

  /// Column index → field, `''` (or absent) for Skip.
  final Map<int, String> map;

  final void Function(int column, String field) onChanged;
  final bool enabled;

  /// How a field reads; the field path itself when null.
  final String Function(String field)? fieldLabel;

  /// Leave a field mapped to another column out of a column's choices, as
  /// React's mapping table does.
  final bool hideFieldsMappedElsewhere;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < columns.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: InSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The picker has no disabled state of its own: while the
                // import is busy it takes no input and reads as disabled.
                ExcludeFocus(
                  excluding: !enabled,
                  child: IgnorePointer(
                    ignoring: !enabled,
                    child: Opacity(
                      opacity: enabled ? 1 : 0.5,
                      child: SearchableDropdownField<String>(
                        key: ValueKey('import_column_$i'),
                        label: columns[i],
                        items: ['', ...?_choices(i)],
                        initialValue: map[i] ?? '',
                        displayString: (f) => f.isEmpty
                            ? context.tr('skip')
                            : (fieldLabel?.call(f) ?? f),
                        idOf: (f) => f,
                        onChanged: (f) {
                          if (!enabled) return;
                          onChanged(i, f ?? '');
                        },
                      ),
                    ),
                  ),
                ),
                if (i < sample.length && sample[i].isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 4, start: 4),
                    // A sample is data: an amount, a date, an email.
                    child: LtrText(
                      sample[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: tokens.ink3),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  List<String>? _choices(int column) {
    if (!hideFieldsMappedElsewhere) return available;
    final elsewhere = {
      for (final e in map.entries)
        if (e.key != column && e.value.isNotEmpty) e.value,
    };
    return [
      for (final f in available)
        if (!elsewhere.contains(f)) f,
    ];
  }
}
