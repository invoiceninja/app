import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';

/// On Send Email, over a draft dated some days ago: what it is dated, and a
/// button that dates it today (invoiceninja/invoiceninja#11675). A note rather
/// than a question, since a draft is often backdated on purpose.
class DraftDateNote extends StatefulWidget {
  const DraftDateNote({
    super.key,
    required this.date,
    required this.onUseToday,
  });

  /// The draft's date, as the company writes dates.
  final String date;

  /// Dates the draft today. This note goes once the record says so.
  final Future<void> Function() onUseToday;

  @override
  State<DraftDateNote> createState() => _DraftDateNoteState();
}

class _DraftDateNoteState extends State<DraftDateNote> {
  bool _busy = false;

  Future<void> _useToday() async {
    setState(() => _busy = true);
    try {
      await widget.onUseToday();
    } on Object catch (e) {
      if (mounted) Notify.error(context, context.tr('error'), error: e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: InSpacing.sm,
      children: [
        Icon(Icons.event_outlined, size: 18, color: tokens.ink3),
        Text(
          context.tr('draft_dated', {'date': widget.date}),
          style: TextStyle(color: tokens.ink2),
        ),
        TextButton(
          onPressed: _busy ? null : _useToday,
          child: Text(context.tr('use_todays_date')),
        ),
      ],
    );
  }
}
