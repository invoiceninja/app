import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/after_emailing_runner.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';

/// Turns `AfterEmailingRunner`'s failures into toasts
/// (docs/after-emailing.md): one per failure, saying what happened and where
/// to fix it. The runner does the work without a screen; this is only its
/// voice, mounted with the shell's other hosts.
class AfterEmailingHost extends StatefulWidget {
  const AfterEmailingHost({super.key, required this.child});

  final Widget child;

  @override
  State<AfterEmailingHost> createState() => _AfterEmailingHostState();
}

class _AfterEmailingHostState extends State<AfterEmailingHost> {
  StreamSubscription<AfterEmailingNotice>? _sub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_sub != null) return;
    final runner = context.read<AfterEmailingRunner?>();
    if (runner == null || !runner.supported) return;
    _sub = runner.notices.listen(_show);
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  void _show(AfterEmailingNotice notice) {
    if (!mounted) return;
    final message = afterEmailingNoticeText(context, notice);
    // A missing printer still printed, through the dialog: a warning.
    if (notice.problem == AfterEmailingProblem.printerMissing) {
      Notify.warning(context, message);
    } else {
      Notify.error(context, message);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The toast for [notice], every placeholder filled.
String afterEmailingNoticeText(
  BuildContext context,
  AfterEmailingNotice notice,
) {
  final number = {'number': notice.number};
  return switch (notice.problem) {
    AfterEmailingProblem.pdfUnavailable =>
      notice.number.isEmpty
          ? context.tr('after_emailing_pdf_unavailable_unnamed')
          : context.tr('after_emailing_pdf_unavailable', number),
    AfterEmailingProblem.printerMissing => context.tr(
      'after_emailing_printer_missing',
      {...number, 'printer': notice.detail},
    ),
    AfterEmailingProblem.printFailed => context.tr(
      'after_emailing_print_failed',
      number,
    ),
    AfterEmailingProblem.noFolder => context.tr(
      'after_emailing_no_folder',
      number,
    ),
    AfterEmailingProblem.folderMissing => context.tr(
      'after_emailing_folder_missing',
      {...number, 'folder': notice.detail},
    ),
    AfterEmailingProblem.saveFailed => context.tr(
      'after_emailing_save_failed',
      {...number, 'folder': notice.detail},
    ),
  };
}
