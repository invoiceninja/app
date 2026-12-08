import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';

/// Asks what to call a task started from the Windows taskbar
/// (docs/menu-bar-timer.md). Resolves to its name, which may be blank, or to
/// null when cancelled. [note] says what else will happen.
Future<String?> showNameTaskDialog(
  BuildContext context, {
  required String question,
  String note = '',
}) => showDialog<String>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (_) => _NameTaskDialog(question: question, note: note),
);

class _NameTaskDialog extends StatefulWidget {
  const _NameTaskDialog({required this.question, required this.note});

  final String question;
  final String note;

  @override
  State<_NameTaskDialog> createState() => _NameTaskDialogState();
}

class _NameTaskDialogState extends State<_NameTaskDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return AlertDialog(
      title: Text(widget.question),
      content: FormSaveScope(
        onSubmit: _submit,
        child: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _controller,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
              ),
              if (widget.note.isNotEmpty) ...[
                const SizedBox(height: InSpacing.sm),
                Text(widget.note, style: TextStyle(color: tokens.ink3)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
        PrimaryDialogAction(
          label: context.tr('save'),
          autofocus: false,
          onPressed: _submit,
        ),
      ],
    );
  }
}
