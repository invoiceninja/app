import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_breakdown_answer.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_payers_answer.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';

import '../../tool/assistant_eval/device.dart';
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

  test('reads the report it ran, by how it was asked for; what the app would '
      'not run is no report', () async {
    Future<AssistantDeviceOutcome> run(Map<String, Object?> input) =>
        EvalDevice().run(
          mapAssistantDeviceCall(
            'build_report',
            input,
            phase: AssistantPhase.readOnly,
          ),
          stopped: Completer<void>().future,
        );
    final outcome = await run({'report': 'invoice', 'group_by': 'client'});
    final facts = AnswerFacts.read('There.', {
      'r1': projector.projectAnswer(
        (outcome as AssistantDeviceAnswered).answer,
      ),
    });
    expect(gradeReport(facts, {'report': 'invoice'}).passed, isTrue);
    expect(
      gradeReport(facts, {'report': 'invoice', 'group_by': 'month'}).reason,
      contains('client'),
    );
    expect(
      await run({'report': 'invoice', 'group_by': 'vendor'}),
      isA<AssistantDeviceRefused>(),
    );
  });

  test(
    'a settings question is graded by where its answer is changed',
    () async {
      final outcome = await EvalDevice().run(
        const AssistantDeviceCall('get_settings', {
          'topics': ['payment_terms'],
        }),
        stopped: Completer<void>().future,
      );
      final answer = (outcome as AssistantDeviceAnswered).answer;
      final facts = AnswerFacts.read('30 days.', {
        'r1': projector.projectAnswer(answer),
      });
      expect(
        gradeOpens(facts, '/settings/online_payments/defaults').passed,
        isTrue,
      );
    },
  );

  test('a review is graded by the checklist shown, and not going through it '
      'again', () async {
    for (final (tool, suggestions) in [
      ('review_account', false),
      ('feature_usage', true),
    ]) {
      final outcome = await EvalDevice().run(
        AssistantDeviceCall(tool, const {}),
        stopped: Completer<void>().future,
      );
      final shown = {
        'r1': projector.projectAnswer(
          (outcome as AssistantDeviceAnswered).answer,
        ),
      };
      Grade grade(String reply, {required bool asked}) =>
          gradeReview(AnswerFacts.read(reply, shown), suggestions: asked);
      expect(grade('Start at the top.', asked: suggestions).passed, isTrue);
      expect(grade('Start at the top.', asked: !suggestions).passed, isFalse);
      expect(grade('word ' * 60, asked: suggestions).passed, isFalse);
    }
    expect(
      gradeReview(
        AnswerFacts.read('All good.', const {}),
        suggestions: false,
      ).passed,
      isFalse,
    );
  });

  test('who pays late is graded by the list shown, and by judging nobody; a '
      'total by whose it is', () {
    Grade payers(String reply) => gradePayers(
      AnswerFacts.read(reply, {
        'r1': projector.projectAnswer(const AssistantPayersAnswer(payers: [])),
      }),
    );
    expect(payers('Acme paid late 7 times out of 12.').passed, isTrue);
    expect(payers('Acme is a risky client.').reason, contains('risky'));
    expect(gradePayers(AnswerFacts.read('Acme.', const {})).passed, isFalse);

    final total = AnswerFacts.read('Its items and VAT.', {
      'r1': projector.projectAnswer(
        AssistantBreakdownAnswer.read(AssistantDoc.invoice, const {
          'id': 'A1',
          'amount': 1,
          'line_items': <Object>[],
        }, precision: 2),
      ),
    });
    expect(gradeExplains(total, 'A1').passed, isTrue);
    expect(gradeExplains(total, 'B2').passed, isFalse);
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
