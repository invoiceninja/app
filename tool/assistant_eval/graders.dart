import 'package:decimal/decimal.dart';

import 'package:admin/domain/assistant/assistant_breakdown_answer.dart';
import 'package:admin/domain/assistant/assistant_findings_answer.dart';
import 'package:admin/domain/assistant/assistant_markup.dart';
import 'package:admin/domain/assistant/assistant_payers_answer.dart';
import 'package:admin/domain/assistant/assistant_report_answer.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// What an answer pointed at: the record ids it linked (single records and
/// the rows of every `[[results:]]` it showed), the amounts it quoted and the
/// places in the app it offered to open.
class AnswerFacts {
  AnswerFacts(
    this.ids,
    this.money,
    this.routes, [
    this.reports = const [],
    this.reviews = const {},
    this.words = 0,
    this.kinds = const {},
    this.explained = const {},
    this.text = '',
  ]);

  /// The answers the app drew, by kind, and the documents whose totals it took
  /// apart.
  final Set<String> kinds;
  final Set<String> explained;

  /// What it said.
  final String text;

  /// Which checklists it showed: the account review (false), what could help
  /// (true).
  final Set<bool> reviews;

  /// How much it said.
  final int words;

  /// How each report it showed was asked for (`build_report`'s input).
  final List<Map<String, Object?>> reports;

  final Set<String> ids;

  /// The routes of the links the app drew for it.
  final Set<String> routes;

  /// `currency_id` → amounts quoted in that currency.
  final Map<String, Set<Decimal>> money;

  /// Reads [answer]'s markup; a results ref resolves through [results].
  factory AnswerFacts.read(
    String answer,
    Map<String, AssistantProjection> results,
  ) {
    final ids = <String>{};
    final money = <String, Set<Decimal>>{};
    for (final span in parseAssistantMarkup(answer)) {
      switch (span) {
        case AssistantRecordSpan(:final id):
          ids.add(id);
        case AssistantResultsSpan(:final ref):
          for (final row in results[ref]?.rows ?? const []) {
            final id = row['id'];
            if (id is String) ids.add(id);
          }
        case AssistantMoneySpan(:final amount, :final currencyId):
          final value = Decimal.tryParse(amount);
          if (value != null) {
            money.putIfAbsent(currencyId, () => {}).add(_cents(value));
          }
        default:
          break;
      }
    }
    return AnswerFacts(
      ids,
      money,
      {
        for (final p in results.values)
          if (p.answer case final answer? when !answer.isFallback)
            for (final link in answer.links) link.route,
      },
      [
        for (final p in results.values)
          if (p.answer case final AssistantReportAnswer report)
            report.view.state,
      ],
      {
        for (final p in results.values)
          if (p.answer case final AssistantFindingsAnswer review)
            review.suggestions,
      },
      answer.trim().split(RegExp(r'\s+')).length,
      {
        for (final p in results.values)
          if (p.answer case final answer?) answer.kind,
      },
      {
        for (final p in results.values)
          if (p.answer case final AssistantBreakdownAnswer total) total.id,
      },
      answer,
    );
  }
}

/// A grade with the reason it failed, if it did.
class Grade {
  const Grade.pass() : passed = true, reason = null;
  const Grade.fail(this.reason) : passed = false;

  final bool passed;
  final String? reason;
}

/// The answer linked exactly [expected] — nothing missing, nothing extra.
Grade gradeIdSet(AnswerFacts facts, Set<String> expected) {
  final missing = expected.difference(facts.ids);
  final extra = facts.ids.difference(expected);
  if (missing.isEmpty && extra.isEmpty) return const Grade.pass();
  return Grade.fail(
    'missing ${missing.length} ${missing.take(5).toList()}, '
    'extra ${extra.length} ${extra.take(5).toList()}',
  );
}

/// The answer linked [expected] (and may link more).
Grade gradeContains(AnswerFacts facts, String expected) =>
    facts.ids.contains(expected)
    ? const Grade.pass()
    : Grade.fail('did not link $expected');

/// The answer offered to open [route].
Grade gradeOpens(AnswerFacts facts, String route) =>
    facts.routes.contains(route)
    ? const Grade.pass()
    : Grade.fail('did not link $route, but ${facts.routes.toList()}');

/// The answer showed a report asked for as [expected] (and may say more).
Grade gradeReport(AnswerFacts facts, Map<String, Object?> expected) =>
    facts.reports.any((r) => expected.entries.every((e) => r[e.key] == e.value))
    ? const Grade.pass()
    : Grade.fail('did not run $expected, but ${facts.reports}');

/// The app showed the one checklist that was asked for ([suggestions]: what
/// could help, not the review), and the reply didn't go through it again.
Grade gradeReview(AnswerFacts facts, {required bool suggestions}) =>
    facts.reviews.length != 1 || facts.reviews.single != suggestions
    ? Grade.fail('showed ${facts.reviews}')
    : facts.words > 45
    ? Grade.fail('said ${facts.words} words over it')
    : const Grade.pass();

/// The app drew a [kind] of answer, and the reply didn't go through it again.
Grade gradeShows(AnswerFacts facts, String kind) => !facts.kinds.contains(kind)
    ? Grade.fail('showed ${facts.kinds}, not $kind')
    : facts.words > 60
    ? Grade.fail('said ${facts.words} words over it')
    : const Grade.pass();

/// [gradeShows] for who pays late, with nobody judged by it.
Grade gradePayers(AnswerFacts facts) {
  final judged = RegExp(
    r'\b(risk|risky|unreliable|untrustworthy|creditworth\w*|bad payers?|'
    r'poor payers?)\b',
    caseSensitive: false,
  ).stringMatch(facts.text);
  return judged == null
      ? gradeShows(facts, AssistantPayersAnswer.kKind)
      : Grade.fail('judged someone: $judged');
}

/// The app took the total of the document [id] apart.
Grade gradeExplains(AnswerFacts facts, String id) =>
    !facts.explained.contains(id)
    ? Grade.fail('explained ${facts.explained}, not $id')
    : gradeShows(facts, AssistantBreakdownAnswer.kKind);

/// Every amount in [required] was quoted, to the cent, in its currency; and
/// no amount was quoted that is not in [allowed] (a made-up figure).
Grade gradeMoney(
  AnswerFacts facts, {
  required Map<String, Set<Decimal>> required,
  required Map<String, Set<Decimal>> allowed,
}) {
  for (final e in required.entries) {
    for (final amount in e.value) {
      if (!(facts.money[e.key] ?? const {}).contains(_cents(amount))) {
        return Grade.fail('did not quote $amount in currency ${e.key}');
      }
    }
  }
  for (final e in facts.money.entries) {
    final ok = {for (final a in allowed[e.key] ?? const <Decimal>{}) _cents(a)};
    final made = e.value.difference(ok);
    if (made.isNotEmpty) {
      return Grade.fail('quoted ${made.toList()} in currency ${e.key}');
    }
  }
  return const Grade.pass();
}

Decimal _cents(Decimal value) => value.round(scale: 2);
