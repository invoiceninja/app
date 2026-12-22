import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/tasks/entry_duration.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/utils/formatting.dart';

/// The ▾ inside a time entry's Duration field: [kEntryDurationChoices], the
/// first eight showing and the rest a scroll away, so a long duration needs no
/// keyboard on a phone (invoiceninja/app#257).
class DurationMenuButton extends StatelessWidget {
  const DurationMenuButton({
    super.key,
    required this.onSelected,
    this.iconSize = 24,
    this.padding = const EdgeInsets.all(8),
  });

  final ValueChanged<Duration> onSelected;
  final double iconSize;
  final EdgeInsetsGeometry padding;

  /// Eight rows and half of the ninth: the cut row says there is more.
  static const double _maxHeight = 8.5 * kMinInteractiveDimension + 8;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<Duration>(
      tooltip: context.tr('duration'),
      icon: Icon(Icons.arrow_drop_down, size: iconSize),
      padding: padding,
      iconSize: iconSize,
      constraints: const BoxConstraints(
        minWidth: 112,
        maxWidth: 280,
        maxHeight: _maxHeight,
      ),
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final d in kEntryDurationChoices)
          PopupMenuItem<Duration>(
            value: d,
            child: Text(
              formatDuration(d, showSeconds: false),
              // Tabular figures lock each digit to the same width so colons
              // line up across `0:15` / `1:00` / `2:00`.
              style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );
  }
}
