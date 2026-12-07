import 'dart:convert';

import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/entity_state.dart';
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

  /// The places it links, so that a reply shows each once.
  List<AssistantLink> get links => const [];

  /// The records it opens, which no button under it need repeat.
  Set<AssistantRecordRef> get records => const {};

  /// This without the links to [places], which are shown already.
  AssistantAnswer without(Set<(String, String?)> places) => this;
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
    this.companyOnly = false,
    this.report,
    this.list,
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

  /// Only the whole company has it: opened while the user edits one client's
  /// or group's settings, it would change everybody's under that banner.
  final bool companyOnly;

  /// How its report opens, where it is one.
  final AssistantReportView? report;

  /// What its list shows, where it is one and not all of it.
  final AssistantListView? list;

  /// Where it leads: the page, and the field on it or, of a report or a list,
  /// how it opens (this year's and last year's are two places).
  (String, String?) get place => (
    route,
    switch ((report, list)) {
      (final view?, _) => jsonEncode(view.state),
      (_, final view?) => '$view',
      _ => revealKey,
    },
  );

  @override
  String toString() => 'AssistantLink($title, $route)';
}

/// What a list opens on: its own filters (`ListFilterIntent`), as the user
/// could set and can clear them.
class AssistantListView {
  const AssistantListView({
    this.filters = const {},
    this.states,
    this.sortField,
  });

  final Map<String, Set<String>> filters;

  /// Active, archived, deleted; null for the list's usual.
  final Set<EntityState>? states;
  final String? sortField;

  @override
  String toString() => '$filters $states';
}

/// How a report opens: its identifier, and its arrangement as a saved view
/// holds it (`ReportsViewModel.reportViewState`).
class AssistantReportView {
  const AssistantReportView(this.report, this.state);

  final String report;
  final Map<String, dynamic> state;
}

/// The answers a finished reply draws under its words: those the model read
/// without placing them (`[[results:rN]]`), so an answer shows whether or not
/// the model cooperates.
///
/// Of each tool's, by [toolOf], what its last turn that found any came back
/// with (a second search replaces the first, two asked at once both show, and
/// a screen never replaces a setting), less what is already [placed] and the
/// links already shown. A fallback shows only where its kind has nothing else.
List<AssistantProjection> assistantUnplacedAnswers(
  Iterable<AssistantProjection> results, {
  required int Function(String ref) turnOf,
  required String Function(String ref) toolOf,
  required Set<String> placed,
}) {
  final byTool = <(String, String), List<AssistantProjection>>{};
  final fallbacks = <String, AssistantProjection>{};
  final found = <String>{};
  final shown = <(String, String?)>{};
  for (final p in results) {
    final answer = p.answer;
    if (answer == null || answer.isEmpty) continue;
    if (answer.isFallback) {
      // One of a kind's fallbacks says as much as two.
      fallbacks[answer.kind] = p;
      continue;
    }
    found.add(answer.kind);
    if (placed.contains(p.ref)) {
      shown.addAll([for (final l in answer.links) l.place]);
    }
    (byTool[(toolOf(p.ref), answer.kind)] ??= []).add(p);
  }
  final drawn = <AssistantProjection>[];
  for (final all in byTool.values) {
    final turn = turnOf(all.last.ref);
    for (final p in all) {
      if (turnOf(p.ref) != turn || placed.contains(p.ref)) continue;
      final answer = p.answer!.without(shown);
      shown.addAll([for (final l in answer.links) l.place]);
      if (answer.isEmpty) continue;
      drawn.add(identical(answer, p.answer) ? p : p.showing(answer));
    }
  }
  return [
    ...drawn,
    for (final MapEntry(key: kind, value: p) in fallbacks.entries)
      if (!found.contains(kind) && !placed.contains(p.ref)) p,
  ];
}
