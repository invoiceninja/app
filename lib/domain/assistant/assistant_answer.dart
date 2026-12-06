import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/plan_gate.dart';

/// Something the app itself draws in a reply: links, findings, a report
/// (docs/ai-assistant.md § Answers).
///
/// One subclass per [kind], each in a file of its own, with a list of what the
/// model may read of it (`kAssistantAnswerFields`) and a view
/// (`kAssistantAnswerSpecs`). The app draws the answer from this object; the
/// model only ever reads [modelRows] and [modelMeta], through the projector's
/// gates.
abstract class AssistantAnswer {
  const AssistantAnswer();

  /// Which view draws it and which fields the model may read.
  String get kind;

  /// What the model is told, a row each. A field missing from the kind's
  /// allowlist is dropped.
  List<Map<String, Object?>> get modelRows;

  /// More for the model about the whole answer; its `note` joins the app's
  /// own.
  Map<String, Object?> get modelMeta => const {};

  /// What a check made on this device looked at; null for one that needs no
  /// records.
  AssistantCoverage? get coverage => null;

  /// Nothing to draw.
  bool get isEmpty;

  /// A way on rather than an answer ("no match: here is Settings"), drawn only
  /// where the reply has nothing better of its kind.
  bool get isFallback => false;
}

/// One place in the app a reply can open: a settings page (and the field to
/// flash on it), a list, a screen. Its route comes from the app's own
/// registries, never the model.
class AssistantLink {
  const AssistantLink({
    required this.title,
    required this.route,
    this.crumb = '',
    this.revealKey,
    this.plan,
  });

  /// What it opens, as the app names it ("Invoice Footer").
  final String title;

  /// Where that is ("Settings › Company Details › Defaults"); empty for a
  /// main screen.
  final String crumb;
  final String route;

  /// The label key of the field to scroll to and flash on arrival.
  final String? revealKey;

  /// The plan it needs and the user doesn't have.
  final PlanTier? plan;

  @override
  String toString() => 'AssistantLink($title, $route)';
}

/// The answers a finished reply draws under its words: those the model read
/// without placing them (`[[results:rN]]`), so an answer shows whether or not
/// the model cooperates.
///
/// Of each kind, what the last turn that found any came back with (a second
/// search replaces the first; two asked at once both show), less what is
/// already [placed]. A fallback shows only where its kind has nothing else.
List<AssistantProjection> assistantUnplacedAnswers(
  Iterable<AssistantProjection> results, {
  required int Function(String ref) turnOf,
  required Set<String> placed,
}) {
  final byKind = <String, List<AssistantProjection>>{};
  for (final p in results) {
    final answer = p.answer;
    if (answer == null || answer.isEmpty) continue;
    (byKind[answer.kind] ??= []).add(p);
  }
  return [for (final all in byKind.values) ..._latest(all, turnOf, placed)];
}

List<AssistantProjection> _latest(
  List<AssistantProjection> all,
  int Function(String ref) turnOf,
  Set<String> placed,
) {
  final found = [
    for (final p in all)
      if (!p.answer!.isFallback) p,
  ];
  // One of a kind's fallbacks says as much as two.
  final candidates = found.isEmpty ? [all.last] : found;
  final turn = turnOf(candidates.last.ref);
  return [
    for (final p in candidates)
      if (turnOf(p.ref) == turn && !placed.contains(p.ref)) p,
  ];
}
