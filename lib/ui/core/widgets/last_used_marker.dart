import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';

/// Under a field the form filled in from an earlier record ("Last used for
/// this client"), where the value would otherwise be a surprise. Styled like
/// the receipt-scan field marker.
class LastUsedMarker extends StatelessWidget {
  const LastUsedMarker(this.labelKey, {super.key});

  /// Localization key of the words.
  final String labelKey;

  @override
  Widget build(BuildContext context) {
    final color = context.inTheme.ink3;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.history, size: 13, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            context.tr(labelKey),
            style: TextStyle(color: color, fontSize: 12),
          ),
        ),
      ],
    );
  }
}
