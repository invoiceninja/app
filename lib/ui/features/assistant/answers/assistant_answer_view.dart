import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_breakdown_answer.dart';
import 'package:admin/domain/assistant/assistant_cashflow_answer.dart';
import 'package:admin/domain/assistant/assistant_findings_answer.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_payers_answer.dart';
import 'package:admin/domain/assistant/assistant_report_answer.dart';
import 'package:admin/domain/assistant/assistant_settings_answer.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/assistant/answers/breakdown_answer.dart';
import 'package:admin/ui/features/assistant/answers/cashflow_answer.dart';
import 'package:admin/ui/features/assistant/answers/findings_answer.dart';
import 'package:admin/ui/features/assistant/answers/links_answer.dart';
import 'package:admin/ui/features/assistant/answers/payers_answer.dart';
import 'package:admin/ui/features/assistant/answers/report_answer.dart';
import 'package:admin/ui/features/assistant/answers/settings_answer.dart';
import 'package:admin/ui/features/assistant/assistant_coverage_note.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/utils/formatting.dart';

/// What an answer's view can do besides draw itself.
class AssistantAnswerScope {
  const AssistantAnswerScope({
    this.formatter,
    this.onOpenRecord,
    this.onOpenLink,
    this.onSay,
    this.busy = false,
    this.expanded = false,
    this.onExpand,
  });

  final Formatter? formatter;

  final AssistantOpenRecord? onOpenRecord;

  /// Goes to a place in the app; null where nothing can be opened.
  final void Function(AssistantLink link)? onOpenLink;

  /// Sends something as the user's own message; null where nothing can be
  /// sent.
  final void Function(String text)? onSay;

  /// Nothing can be sent just now: a reply is being written, or a change
  /// waits.
  final bool busy;

  /// Shown in full, as the reply remembers it, and how it is told.
  final bool expanded;
  final VoidCallback? onExpand;
}

/// How one kind of answer is drawn, copied and read aloud.
class AssistantAnswerSpec {
  const AssistantAnswerSpec({
    required this.build,
    required this.copyText,
    required this.announce,
  });

  final Widget Function(
    BuildContext context,
    AssistantAnswer answer,
    AssistantAnswerScope scope,
  )
  build;

  /// What Copy takes of it, a line per row.
  final String Function(
    Localization l10n,
    AssistantAnswer answer,
    Formatter? formatter,
  )
  copyText;

  /// What a screen reader hears once the reply is complete: one sentence.
  final String Function(
    Localization l10n,
    AssistantAnswer answer,
    Formatter? formatter,
  )
  announce;
}

/// One entry per [AssistantAnswer.kind].
final Map<String, AssistantAnswerSpec> kAssistantAnswerSpecs = {
  AssistantLinksAnswer.kKind: kAssistantLinksSpec,
  AssistantSettingsAnswer.kKind: kAssistantSettingsSpec,
  AssistantReportAnswer.kKind: kAssistantReportSpec,
  AssistantFindingsAnswer.kKind: kAssistantFindingsSpec,
  AssistantCashflowAnswer.kKind: kAssistantCashflowSpec,
  AssistantPayersAnswer.kKind: kAssistantPayersSpec,
  AssistantBreakdownAnswer.kKind: kAssistantBreakdownSpec,
};

/// Draws [answer] by its kind, and what it covers when that isn't everything.
class AssistantAnswerView extends StatelessWidget {
  const AssistantAnswerView({
    super.key,
    required this.answer,
    required this.scope,
  });

  final AssistantAnswer answer;
  final AssistantAnswerScope scope;

  @override
  Widget build(BuildContext context) {
    final spec = kAssistantAnswerSpecs[answer.kind];
    if (spec == null || answer.isEmpty) return const SizedBox.shrink();
    final view = spec.build(context, answer, scope);
    final coverage = answer.coverage;
    if (coverage == null || coverage.complete) return view;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        view,
        const SizedBox(height: InSpacing.xs),
        AssistantCoverageNote(coverage: coverage),
      ],
    );
  }
}

/// What a reply's answer says where it isn't drawn.
enum AssistantAnswerWords {
  /// Copied by the user.
  copied,

  /// Read aloud.
  heard,

  /// Sent to support with Report: nothing, since an answer holds the user's
  /// own settings and figures, which the reply was not asked about.
  reported,
}

/// [answer] in [words], empty where it says nothing.
String assistantAnswerText(
  BuildContext context,
  AssistantAnswer? answer,
  AssistantAnswerWords words, {
  Formatter? formatter,
}) {
  final l10n = Localization.of(context);
  final spec = kAssistantAnswerSpecs[answer?.kind];
  if (answer == null || answer.isEmpty || l10n == null || spec == null) {
    return '';
  }
  return switch (words) {
    AssistantAnswerWords.copied => spec.copyText(l10n, answer, formatter),
    AssistantAnswerWords.heard => spec.announce(l10n, answer, formatter),
    AssistantAnswerWords.reported => '',
  };
}
