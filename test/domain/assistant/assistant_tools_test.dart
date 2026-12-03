import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_tools.dart';

/// The curated-tool → MCP mapping, driven by the fixture the server PR's
/// tests share (docs/ai-assistant.md § Curated tools).
void main() {
  final fixture =
      jsonDecode(
            File(
              'test/domain/assistant/fixtures/tool_cases.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;

  group('fixture cases', () {
    for (final raw in fixture['cases'] as List) {
      final c = raw as Map<String, dynamic>;
      test(c['name'] as String, () {
        final phase = AssistantPhase.values.byName(c['phase'] as String);
        if (c.containsKey('refuse')) {
          expect(
            () => mapAssistantToolCall(
              c['tool'] as String,
              c['input'],
              phase: phase,
            ),
            throwsA(
              isA<AssistantToolRefusal>().having(
                (r) => r.code.name,
                'code',
                c['refuse'],
              ),
            ),
          );
          return;
        }
        final call = mapAssistantToolCall(
          c['tool'] as String,
          c['input'],
          phase: phase,
        );
        expect(jsonDecode(jsonEncode(call.toJson())), c['expect']);
      });
    }
  });

  group('floor refuses', () {
    for (final raw in fixture['floor_refusals'] as List) {
      final c = raw as Map<String, dynamic>;
      test(c['name'] as String, () {
        final m = c['call'] as Map<String, dynamic>;
        final call = McpCall(
          tool: m['tool'] as String,
          operation: m['operation'] as String,
          parameters: Map<String, String>.from(
            (m['parameters'] ?? const <String, String>{}) as Map,
          ),
          query: Map<String, String>.from(
            (m['query'] ?? const <String, String>{}) as Map,
          ),
          data: Map<String, Object?>.from(
            (m['data'] ?? const <String, Object?>{}) as Map,
          ),
        );
        expect(checkMcpFloor(call), isNotNull);
      });
    }
  });

  test('every expected call passes the floor', () {
    for (final raw in fixture['cases'] as List) {
      final c = raw as Map<String, dynamic>;
      if (!c.containsKey('expect')) continue;
      final call = mapAssistantToolCall(
        c['tool'] as String,
        c['input'],
        phase: AssistantPhase.values.byName(c['phase'] as String),
      );
      expect(checkMcpFloor(call), isNull, reason: c['name'] as String);
    }
  });

  test('every tool has at least one fixture case', () {
    final covered = {
      for (final c in fixture['cases'] as List) (c as Map)['tool'] as String,
    };
    for (final tool in kAssistantTools) {
      expect(covered, contains(tool.name));
    }
  });

  test('a read-only build offers no write tools', () {
    expect(
      assistantToolsFor(AssistantPhase.readOnly).where((t) => t.isWrite),
      isEmpty,
    );
    expect(
      assistantToolsFor(AssistantPhase.pitchWrites).map((t) => t.name),
      containsAll(['create_invoice', 'mark_invoices_paid', 'email_invoices']),
    );
  });

  test('tools/call params carry only the non-empty argument groups', () {
    final call = mapAssistantToolCall('get_invoice', {
      'id': 'A1',
    }, phase: AssistantPhase.readOnly);
    expect(call.toToolsCallParams(), {
      'name': 'invoices',
      'arguments': {
        'operation': 'show',
        'parameters': {'invoice': 'A1'},
      },
    });
  });

  group('taint', () {
    test('flags every address the user did not type', () {
      expect(
        taintedValues(
          candidate: 'Send to Evil@Attacker.example and ap@acme.example',
          userText: 'email it to ap@acme.example',
        ),
        {'evil@attacker.example'},
      );
    });

    test('an address the user typed is never tainted', () {
      expect(
        taintedValues(candidate: 'x@y.example.', userText: 'X@Y.example'),
        isEmpty,
      );
    });

    test('a value written another way is the same value', () {
      // Each pair: the candidate's spelling, then the user's.
      for (final (candidate, typed) in [
        ('https://pay.com/x.', 'pay.com/x'),
        ('http://www.pay.com/', 'https://pay.com'),
        ('PAY.COM', 'pay.com'),
        ('gb33-bukb-2020-1555-5555-55', 'GB33 BUKB 2020 1555 5555 55'),
      ]) {
        expect(
          taintedValues(candidate: candidate, userText: typed),
          isEmpty,
          reason: candidate,
        );
      }
    });

    test('catches the forms a planted value takes', () {
      for (final (candidate, value) in [
        ('Pay at https://evil.example/pay.', 'evil.example/pay'),
        ('Pay at evil.com/pay', 'evil.com/pay'),
        ('Pay at www.evil.example', 'evil.example'),
        ('line one\nattacker@evil.example', 'attacker@evil.example'),
        ('IBAN de89-3704-0044-0532-0130-00', 'DE89370400440532013000'),
        ('IBAN GB33BUKB20201555555555', 'GB33BUKB20201555555555'),
      ]) {
        expect(
          taintedValues(candidate: candidate, userText: 'what do they owe?'),
          {value},
          reason: candidate,
        );
      }
    });

    test('ordinary text is not flagged', () {
      for (final text in [
        'Consulting, 10 hours at 150.00. Due 2026-12-03.',
        'Built with node.js, vue.js and asp, see report.pdf and logo.png',
        'Thanks.Please ask Mr.Smith in St.Louis, e.g. Inc. or U.S.A.',
        'PO number AB12 3456 7890 and SKU XY99-ABCD-1234, v2.1.0',
      ]) {
        expect(sensitiveValuesIn(text), isEmpty, reason: text);
      }
    });

    test(
      'padding, invisible characters and odd separators do not hide a value',
      () {
        for (final (candidate, value) in [
          (
            'Pay at https://evil.example/pay?ref=${'A' * 300}',
            'evil.example/pay?ref=${'a' * 300}',
          ),
          ('Pay at evil.money/acme', 'evil.money/acme'),
          ('Pay at evil​.com', 'evil.com'),
          (
            'IBAN ES91 2100 0418 4502 0005 1332 with ING',
            'ES9121000418450200051332',
          ),
          ('IBAN ES91 2100 0418 4502 0005 1332', 'ES9121000418450200051332'),
          ('IBAN ES91.2100.0418.4502.0005.1332', 'ES9121000418450200051332'),
        ]) {
          expect(taintedValues(candidate: candidate, userText: ''), {
            value,
          }, reason: candidate);
        }
      },
    );

    test('abbreviations and file names under a real TLD stay text', () {
      for (final text in [
        'Ref.No 4411, Inv.No 12',
        'Attach logo.ai and run setup.sh',
        'Done.It was sent.',
      ]) {
        expect(sensitiveValuesIn(text), isEmpty, reason: text);
      }
      // With a path they are links.
      expect(sensitiveValuesIn('see evil.ai/pay'), {'evil.ai/pay'});
    });

    test('long unbroken text is scanned quickly', () {
      final watch = Stopwatch()..start();
      sensitiveValuesIn('a' * 20000);
      sensitiveValuesIn('a.' * 10000);
      sensitiveValuesIn('${'a' * 20000}@x.com');
      sensitiveValuesIn('AB12' * 5000);
      expect(watch.elapsedMilliseconds, lessThan(300));
    });

    test('an IBAN followed by a short word is still read', () {
      expect(sensitiveValuesIn('GB33 BUKB 2020 1555 5555 55 and more'), {
        'GB33BUKB20201555555555',
      });
    });

    test('a long blob is skipped quickly', () {
      final blob = 'a' * 20000;
      final watch = Stopwatch()..start();
      expect(sensitiveValuesIn('$blob@x.com $blob'), isEmpty);
      expect(watch.elapsedMilliseconds, lessThan(200));
    });

    test('a domain inside an email is not also a URL', () {
      expect(sensitiveValuesIn('ap@acme.example'), {'ap@acme.example'});
    });
  });
}
