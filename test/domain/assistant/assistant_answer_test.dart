import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/plan_gate.dart';

/// An answer of a known kind that says whatever a test wants it to.
class _Hostile extends AssistantAnswer {
  const _Hostile({
    this.kind = AssistantLinksAnswer.kKind,
    this.modelRows = const [],
    this.modelMeta = const {},
    this.coverage,
  });

  @override
  final String kind;
  @override
  final List<Map<String, Object?>> modelRows;
  @override
  final Map<String, Object?> modelMeta;
  @override
  final AssistantCoverage? coverage;
  @override
  bool get isEmpty => false;
}

void main() {
  AssistantResultProjector projector() =>
      AssistantResultProjector(clientLookup: (_) => null);
  Map<String, dynamic> read(AssistantAnswer answer) =>
      jsonDecode(projector().projectAnswer(answer).modelJson)
          as Map<String, dynamic>;

  test('a report of two periods is two places, of one period one', () {
    AssistantLink report(String range) => AssistantLink(
      title: 'Profit and Loss',
      route: '/reports/profitloss',
      report: AssistantReportView('profitloss', {'range': range}),
    );
    expect(report('this_year').place, isNot(report('last_year').place));
    expect(report('this_year').place, report('this_year').place);
    final both = [
      for (final (i, range) in ['this_year', 'last_year'].indexed)
        AssistantResultProjector(
          clientLookup: (_) => null,
        ).projectAnswer(AssistantLinksAnswer([report(range)], note: '$i')),
    ];
    expect(
      assistantUnplacedAnswers(
        both,
        turnOf: (_) => 1,
        toolOf: (_) => 'build_report',
        placed: const {},
      ),
      hasLength(2),
    );
  });

  group('what the model reads of an answer', () {
    test('links: their names and where they are, never their routes', () {
      const answer = AssistantLinksAnswer([
        AssistantLink(
          title: 'Invoice Footer',
          crumb: 'Settings › Company Details › Defaults',
          route: '/settings/company_details/defaults',
          revealKey: 'invoice_footer',
        ),
        AssistantLink(
          title: 'Email Settings',
          crumb: 'Settings',
          route: '/settings/email_settings',
          plan: PlanTier.pro,
        ),
      ], note: 'Only an admin can change it.');
      final p = projector().projectAnswer(answer);
      expect(p.answer, same(answer));
      expect(p.entity, 'links');
      final json = jsonDecode(p.modelJson) as Map<String, dynamic>;
      expect(json['rows'], [
        {
          'title': 'Invoice Footer',
          'where': 'Settings › Company Details › Defaults',
        },
        {'title': 'Email Settings', 'where': 'Settings', 'needs_plan': 'pro'},
      ]);
      final meta = json['meta'] as Map;
      expect(meta['shown_by_app'], isTrue);
      expect(meta['note'], contains('links the user taps'));
      expect(meta['note'], endsWith('Only an admin can change it.'));
      expect(p.modelJson, isNot(contains('/settings/')));
    });

    test('a fallback has no rows, only why', () {
      final json = read(
        const AssistantLinksAnswer.notFound([
          AssistantLink(title: 'Settings', route: '/settings'),
        ], note: 'No setting matched.'),
      );
      expect(json['rows'], isEmpty);
      expect((json['meta'] as Map)['note'], contains('No setting matched.'));
    });

    test('a field nobody listed is dropped, and a kind nobody listed is '
        'refused', () {
      final json = read(
        const _Hostile(
          modelRows: [
            {'title': 'Logo', 'secret': 'sk_live_1', 'route': '/x'},
          ],
          modelMeta: {'token': 'abc'},
        ),
      );
      expect(json['rows'], [
        {'title': 'Logo'},
      ]);
      expect(jsonEncode(json), isNot(contains('abc')));
      expect(
        () => projector().projectAnswer(const _Hostile(kind: 'anything')),
        throwsFormatException,
      );
    });

    test('an email, a link or an IBAN never leaves the device, however it is '
        'written', () {
      for (final secret in [
        'Pay jane@acme.com today',
        'ja\u200Bne@ac\u202Eme.com',
        'jane&#64;acme.com',
        'https://evil.example/pay',
        'evil.com/pay',
        'DE89 3704 0044 0532 0130 00',
        '${'x' * 90} jane@acme.com',
      ]) {
        final answer = _Hostile(
          modelRows: [
            {'title': secret, 'where': 'Settings'},
          ],
          modelMeta: {'note': secret},
        );
        final json = projector().projectAnswer(answer).modelJson;
        expect(json, contains('(hidden)'), reason: secret);
        for (final leak in ['jane', 'acme', 'evil', '3704', 'xxxx']) {
          expect(json, isNot(contains(leak)), reason: secret);
        }
      }
    });

    test('a field is one value: what a map or a list in one holds, nobody '
        'listed', () {
      for (final nested in <Object>[
        {'email': 'x'},
        ['x'],
      ]) {
        expect(
          () => projector().projectAnswer(
            _Hostile(
              modelRows: [
                {'title': nested},
              ],
            ),
          ),
          throwsFormatException,
        );
        expect(
          () =>
              projector().projectAnswer(_Hostile(modelMeta: {'note': nested})),
          throwsFormatException,
        );
      }
    });

    test('of an empty answer nothing is drawn, and nothing says so', () {
      final meta =
          read(
                const AssistantLinksAnswer.notFound(
                  [],
                  note: 'May not see it.',
                ),
              )['meta']
              as Map;
      expect(meta['note'], 'May not see it.');
      expect(meta.containsKey('shown_by_app'), isFalse);
      final silent = read(const AssistantLinksAnswer([]))['meta'] as Map;
      expect(silent.containsKey('note'), isFalse);
    });

    test(
      'cut short for the model, it is still whole: the app draws it all',
      () {
        final p = projector().projectAnswer(
          _Hostile(
            modelRows: [
              for (var i = 0; i < 200; i++) {'title': '$i ${'word ' * 30}'},
            ],
          ),
        );
        expect(p.truncated, isTrue);
        expect(p.complete, isTrue);
        final meta = (jsonDecode(p.modelJson) as Map)['meta'] as Map;
        expect(meta['complete'], isTrue);
        expect(
          meta['note'],
          allOf(
            startsWith('You were given ${p.rows.length} of its 200 rows.'),
            contains('The app shows them all.'),
            contains('links the user taps'),
          ),
        );
      },
    );

    test('text is cleaned, capped and fits 8 KB', () {
      final huge = 'word ' * 10000;
      final p = projector().projectAnswer(
        _Hostile(
          modelRows: [
            for (var i = 0; i < 200; i++)
              {'title': 'a\u202Eb\x07 $huge', 'where': '$huge mail@acme.com'},
          ],
          modelMeta: {'note': huge},
        ),
      );
      expect(utf8.encode(p.modelJson).length, lessThanOrEqualTo(8 * 1024));
      expect(p.modelJson, isNot(contains('acme')));
      expect(p.modelJson, isNot(contains('\u202E')));
      expect(p.rows, isNotEmpty);
      expect('${p.rows.first['title']}'.length, lessThanOrEqualTo(101));
      final meta = (jsonDecode(p.modelJson) as Map)['meta'] as Map;
      expect(meta['shown_by_app'], isTrue);
    });

    test('a partial check says what it looked at', () {
      final whole = read(
        const _Hostile(
          coverage: AssistantCoverage(checked: 120, complete: true),
        ),
      );
      expect((whole['meta'] as Map)['complete'], isTrue);
      expect('${whole['meta']}', isNot(contains('120')));

      final some = read(
        const _Hostile(
          coverage: AssistantCoverage(checked: 120, complete: false),
        ),
      );
      expect((some['meta'] as Map)['complete'], isFalse);
      expect('${some['meta']}', contains('the 120 invoices on this device'));
    });
  });

  group('the answers a finished reply draws', () {
    final p = projector();
    AssistantProjection links(String title) => p.projectAnswer(
      AssistantLinksAnswer([
        for (final t in title.split(' ')) AssistantLink(title: t, route: '/$t'),
      ]),
    );
    final a = links('a');
    final b = links('b');
    final c = links('c');
    final none = p.projectAnswer(
      const AssistantLinksAnswer.notFound([
        AssistantLink(title: 'Settings', route: '/settings'),
      ], note: 'No.'),
    );
    final empty = p.projectAnswer(const AssistantLinksAnswer([]));

    List<AssistantProjection> drawn(
      Map<AssistantProjection, int> results, {
      Set<AssistantProjection> placed = const {},
      Map<AssistantProjection, String> tools = const {},
    }) => assistantUnplacedAnswers(
      results.keys,
      toolOf: (ref) =>
          tools.entries.where((e) => e.key.ref == ref).firstOrNull?.value ??
          'find_setting',
      turnOf: (ref) =>
          results.entries.firstWhere((e) => e.key.ref == ref).value,
      placed: {for (final p in placed) p.ref},
    );

    test('a second search replaces the first; two at once both show', () {
      expect(drawn({a: 1}), [a]);
      expect(drawn({a: 1, b: 2}), [b]);
      expect(drawn({a: 1, b: 2, c: 2}), [b, c]);
    });

    test('one tool\'s answer never replaces another\'s', () {
      final tools = {b: 'open_screen'};
      expect(drawn({a: 1, b: 2}, tools: tools), [a, b]);
      expect(drawn({a: 1, b: 2, c: 3}, tools: tools), [c, b]);
    });

    test('a place already shown is not shown again', () {
      final ab = links('a b');
      final shown = drawn({a: 1, ab: 2}, tools: {ab: 'open_screen'});
      expect(
        [
          for (final p in shown)
            [for (final l in p.answer!.links) l.title].join(','),
        ],
        ['a', 'b'],
      );
      expect(shown.last.ref, ab.ref);
      expect(drawn({a: 1, ab: 2}, tools: {ab: 'x'}, placed: {ab}), isEmpty);
      // Two fields of one page are two places.
      final fields = p.projectAnswer(
        const AssistantLinksAnswer([
          AssistantLink(title: 'x', route: '/a', revealKey: 'x'),
        ]),
      );
      expect(drawn({a: 1, fields: 2}, tools: {fields: 'x'}), [a, fields]);
    });

    test('never again what the model placed, nor what that replaced', () {
      expect(drawn({a: 1}, placed: {a}), isEmpty);
      expect(drawn({a: 1, b: 2}, placed: {b}), isEmpty);
      expect(drawn({a: 1, b: 1}, placed: {a}), [b]);
    });

    test('a fallback only where nothing better was found', () {
      expect(drawn({none: 1}), [none]);
      expect(drawn({none: 1, a: 2}), [a]);
      expect(drawn({a: 1, none: 2}), [a]);
      expect(drawn({empty: 1}), isEmpty);
      expect(drawn({a: 1, empty: 2}), [a]);
    });
  });
}
