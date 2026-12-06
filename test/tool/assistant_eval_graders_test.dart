import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';

import '../../tool/assistant_eval/graders.dart';

Decimal _d(String s) => Decimal.parse(s);

void main() {
  final projector = AssistantResultProjector(clientLookup: (_) => null);
  final results = {
    'r1': projector.project(
      const McpCall(tool: 'invoices', operation: 'index'),
      {
        'data': [
          {'id': 'A'},
          {'id': 'B'},
        ],
      },
    ),
  };

  test('reads linked records, result rows and money', () {
    final facts = AnswerFacts.read(
      'Two are overdue [[results:r1]], the largest [[invoice:C]] for '
      '[[money:1520.004|1]].',
      results,
    );
    expect(facts.ids, {'A', 'B', 'C'});
    expect(facts.money, {
      '1': {_d('1520')},
    });
  });

  test('reads the links the app drew, never a fallback', () {
    final links = {
      'r1': projector.projectAnswer(
        const AssistantLinksAnswer([
          AssistantLink(title: 'Footer', route: '/settings/a'),
        ]),
      ),
      'r2': projector.projectAnswer(
        const AssistantLinksAnswer.notFound([
          AssistantLink(title: 'Settings', route: '/settings'),
        ], note: 'No.'),
      ),
    };
    final facts = AnswerFacts.read('It is there.', links);
    expect(gradeOpens(facts, '/settings/a').passed, isTrue);
    expect(gradeOpens(facts, '/settings').passed, isFalse);
  });

  test('an id set must match exactly', () {
    final facts = AnswerFacts.read('[[results:r1]]', results);
    expect(gradeIdSet(facts, {'A', 'B'}).passed, isTrue);
    expect(gradeIdSet(facts, {'A'}).reason, contains('extra 1'));
    expect(gradeIdSet(facts, {'A', 'B', 'Z'}).reason, contains('missing 1'));
  });

  test('money must be quoted to the cent and never made up', () {
    final required = {
      '1': {_d('100'), _d('40')},
    };
    final allowed = {
      '1': {_d('100'), _d('40'), _d('60')},
    };
    Grade grade(String answer) => gradeMoney(
      AnswerFacts.read(answer, const {}),
      required: required,
      allowed: allowed,
    );

    expect(
      grade('[[money:100|1]] owed, [[money:40.00|1]] overdue').passed,
      isTrue,
    );
    expect(grade('[[money:100|1]] owed').reason, contains('did not quote 40'));
    expect(
      grade('[[money:100|1]], [[money:40|1]], [[money:7|1]]').reason,
      contains('quoted'),
    );
    expect(grade('[[money:100|2]] [[money:40|1]]').passed, isFalse);
  });
}
