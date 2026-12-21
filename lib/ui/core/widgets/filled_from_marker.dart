import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';

/// "From receipt", "From card": the line under a field a read filled, in
/// the helper slot (`EntityEditField.helper`), so receipt OCR and business
/// card OCR read the same (`docs/receipt-ocr.md`,
/// `docs/business-card-ocr.md`). [check] draws it in the warning colour, for
/// a guess; [note] is a second, muted line under it — the reason.
class FilledFromMarker extends StatelessWidget {
  const FilledFromMarker({
    super.key,
    required this.text,
    required this.icon,
    this.check = false,
    this.note,
  });

  final String text;
  final IconData icon;
  final bool check;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final color = check ? tokens.warning : tokens.ink3;
    final line = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(text, style: TextStyle(color: color, fontSize: 12)),
        ),
      ],
    );
    final why = note;
    if (why == null) return line;
    // One node: the screen reader hears where the value came from and why.
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          line,
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 17, top: 1),
            child: Text(
              why,
              style: TextStyle(color: tokens.ink3, fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
  }
}
