import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_recurring.dart';
import 'package:admin/domain/assistant/assistant_reports.dart';
import 'package:admin/domain/assistant/assistant_screens.dart';
import 'package:admin/domain/assistant/assistant_settings_topics.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';

/// The model fills tool calls from the server's schemas
/// (`App\Services\Assistant\AssistantTools::definitions()`, exported to
/// `fixtures/server_tools.json`), and this app's mapper decides what it
/// accepts. The two are written on two sides of the API, so this pins them
/// together: the same tool names, and every input the mapper's fixture
/// accepts is one the server's schema lets the model produce.
///
/// Re-export the fixture when the server's definitions change:
/// `php -r 'require "vendor/autoload.php"; $app = require
/// "bootstrap/app.php"; $app->make(Illuminate\Contracts\Console\Kernel::class)
/// ->bootstrap(); echo json_encode(
/// App\Services\Assistant\AssistantTools::definitions(true),
/// JSON_PRETTY_PRINT|JSON_UNESCAPED_SLASHES|JSON_UNESCAPED_UNICODE);'`
void main() {
  final server =
      (jsonDecode(
                File(
                  'test/domain/assistant/fixtures/server_tools.json',
                ).readAsStringSync(),
              )
              as List)
          .cast<Map<String, dynamic>>();
  final cases =
      (jsonDecode(
                File(
                  'test/domain/assistant/fixtures/tool_cases.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>)['cases']
          as List;
  final schemas = {
    for (final t in server)
      t['name'] as String: t['input_schema'] as Map<String, dynamic>,
  };

  test('the server offers exactly the tools this app maps', () {
    expect(schemas.keys.toSet(), kAssistantTools.map((t) => t.name).toSet());
  });

  test('the server marks exactly the write tools as writes', () {
    // A read-only tool set is the server's definitions without these.
    expect(kAssistantTools.where((t) => t.isWrite).map((t) => t.name).toSet(), {
      'create_invoice',
      'mark_invoices_paid',
      'email_invoices',
      'send_invoice_reminders',
      'mark_invoices_sent',
      'clone_invoice',
      'create_quote',
      'email_quotes',
      'mark_quotes_sent',
      'convert_quotes',
      'create_recurring_invoice',
      'make_invoice_recurring',
      'enter_payment',
      'email_payment_receipts',
      'create_client',
      'create_product',
      'create_vendor',
      'create_expense',
      'create_task',
      'start_tasks',
      'stop_tasks',
      'create_project',
      'invoice_project',
      'archive_records',
      'restore_records',
    });
  });

  test('no tool is strict, and every schema is closed', () {
    for (final t in server) {
      // Anthropic refuses a request past 20 strict tools, or 24 optional
      // parameters in them; the mapper checks every input instead.
      expect(t.containsKey('strict'), isFalse, reason: t['name'] as String);
      expect(
        _violations(
          t['input_schema'],
          const <String, Object?>{},
          '',
        ).where((v) => v.contains('additionalProperties')),
        isEmpty,
      );
    }
  });

  test('the model can archive exactly the types this app does', () {
    for (final tool in kAssistantArchiveTools.keys) {
      final type = (schemas[tool]!['properties'] as Map)['record_type'] as Map;
      expect((type['enum'] as List).toSet(), {
        for (final doc in AssistantDoc.values)
          if (doc.isArchivable) doc.type,
      });
    }
  });

  test('the model can name exactly the frequencies there are', () {
    for (final tool in [
      'find_recurring_invoices',
      'create_recurring_invoice',
      'make_invoice_recurring',
    ]) {
      final frequency = (schemas[tool]!['properties'] as Map)['frequency'];
      expect((frequency as Map)['enum'], kAssistantFrequencies.keys.toList());
    }
  });

  test('the model can name exactly the screens this app opens', () {
    final screen = (schemas['open_screen']!['properties'] as Map)['screen'];
    expect((screen as Map)['enum'], [
      for (final s in AssistantScreen.values) s.id,
    ]);
  });

  test('the model can name exactly the topics and reports this app has', () {
    List<Object?> values(String tool, String property) {
      final p = (schemas[tool]!['properties'] as Map)[property] as Map;
      return (p['enum'] ?? (p['items'] as Map)['enum']) as List;
    }

    expect(values('get_settings', 'topics'), [
      for (final t in AssistantSettingsTopic.values) t.id,
    ]);
    expect(values('build_report', 'report'), kAssistantReports);
    expect(
      values('build_report', 'group_by'),
      kAssistantReportGroups.keys.toList(),
    );
    expect(
      values('build_report', 'measure'),
      kAssistantReportMeasures.toList(),
    );
    expect(
      values('build_report', 'range'),
      kAssistantReportRanges.keys.toList(),
    );
    expect(values('build_report', 'status'), kAssistantReportStatuses.toList());
  });

  group('every value the server schema allows, the mapper accepts', () {
    // The other direction: a property or enum value the server adds that the
    // mapper refuses would have the model make calls this app turns down.
    for (final entry in schemas.entries) {
      test(entry.key, () {
        final schema = entry.value;
        final base = _sampleObject(schema);
        final props = (schema['properties'] as Map).cast<String, dynamic>();
        for (final p in props.entries) {
          for (final value in _samples(p.value as Map)) {
            final input = {...base, p.key: value, ..._partner(p.key)};
            expect(
              () => assistantTool(entry.key)!.isDevice
                  ? mapAssistantDeviceCall(
                      entry.key,
                      input,
                      phase: AssistantPhase.readOnly,
                    )
                  : mapAssistantToolCall(
                      entry.key,
                      input,
                      phase: AssistantPhase.pitchWrites,
                      paymentTypes: _types,
                      codes: _codes,
                    ),
              returnsNormally,
              reason: '${entry.key}.${p.key} = $value',
            );
          }
        }
        // And every property of a line item.
        final lines = props['line_items'] as Map?;
        if (lines != null) {
          final item = lines['items'] as Map;
          final baseLine = _sampleObject(item);
          for (final q in (item['properties'] as Map).entries) {
            for (final value in _samples(q.value as Map)) {
              final line = {
                ...baseLine,
                q.key as String: value,
                ..._partner(q.key as String),
              };
              expect(
                () => mapAssistantToolCall(entry.key, {
                  ...base,
                  'line_items': [line],
                }, phase: AssistantPhase.pitchWrites),
                returnsNormally,
                reason: '${entry.key}.line_items.${q.key} = $value',
              );
            }
          }
        }
      });
    }
  });

  group('every input the mapper accepts fits the server schema', () {
    for (final raw in cases) {
      final c = raw as Map<String, dynamic>;
      if (!c.containsKey('expect')) continue;
      test(c['name'] as String, () {
        final schema = schemas[c['tool']];
        expect(schema, isNotNull);
        expect(_violations(schema, c['input'], 'input'), isEmpty);
      });
    }
  });
}

/// The sample text is a payment type's name.
final _types = AssistantPaymentTypes(const {
  '1': ['A1'],
});

/// And a currency's and a country's code.
final _codes = AssistantCodes(
  currencies: const {'A1': '1'},
  countries: const {'A1': '1'},
);

final _date = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// A small JSON Schema check covering what the tool schemas use.
List<String> _violations(Object? schema, Object? value, String path) {
  if (schema is! Map) return ['$path: no schema'];
  final out = <String>[];
  switch (schema['type']) {
    case 'object':
      if (schema['additionalProperties'] != false) {
        out.add('$path: additionalProperties must be false');
      }
      if (value is! Map) return [...out, '$path: not an object'];
      final props = (schema['properties'] as Map?) ?? const {};
      for (final key in value.keys) {
        if (!props.containsKey(key)) out.add('$path.$key: not in the schema');
      }
      for (final key in (schema['required'] as List? ?? const [])) {
        if (!value.containsKey(key)) out.add('$path.$key: required');
      }
      for (final e in value.entries) {
        if (props.containsKey(e.key)) {
          out.addAll(_violations(props[e.key], e.value, '$path.${e.key}'));
        }
      }
    case 'array':
      if (value is! List) return ['$path: not an array'];
      for (final (i, item) in value.indexed) {
        out.addAll(_violations(schema['items'], item, '$path[$i]'));
      }
    case 'string':
      if (value is! String) return ['$path: not a string'];
      final allowed = schema['enum'] as List?;
      if (allowed != null && !allowed.contains(value)) {
        out.add('$path: $value not in ${allowed.join(', ')}');
      }
      if (schema['format'] == 'date' && !_date.hasMatch(value)) {
        out.add('$path: not a date');
      }
    case 'number':
      if (value is! num) out.add('$path: not a number');
    case 'integer':
      if (value is! int) out.add('$path: not an integer');
    case 'boolean':
      if (value is! bool) out.add('$path: not a boolean');
    default:
      out.add('$path: unknown type ${schema['type']}');
  }
  return out;
}

/// Values that must go together in a valid input.
Map<String, Object?> _partner(String key) {
  if (key == 'date_from') return {'date_to': '2026-12-31'};
  if (key == 'date_to') return {'date_from': '2026-12-01'};
  if (key == 'next_send_from') return {'next_send_to': '2026-12-31'};
  if (key == 'next_send_to') return {'next_send_from': '2026-12-01'};
  // Time worked.
  if (const {'time_date', 'start_time', 'end_time'}.contains(key)) {
    return {'minutes': 30};
  }
  final tax = RegExp(r'^tax_(name|rate)(\d)$').firstMatch(key);
  if (tax != null) {
    return tax.group(1) == 'name'
        ? {'tax_rate${tax.group(2)}': 10}
        : {'tax_name${tax.group(2)}': 'VAT'};
  }
  return const {};
}

/// The required properties of an object schema, each with a valid value.
Map<String, Object?> _sampleObject(Map<dynamic, dynamic> schema) {
  final props = (schema['properties'] as Map?) ?? const {};
  return {
    for (final key in (schema['required'] as List? ?? const []))
      key as String: _samples(props[key] as Map).first,
  };
}

/// Valid values for a property schema: every enum value, or one per type.
List<Object?> _samples(Map<dynamic, dynamic> schema) {
  final enumValues = schema['enum'] as List?;
  if (enumValues != null) return enumValues;
  return switch (schema['type']) {
    'string' when schema['format'] == 'date' => ['2026-12-01'],
    'string' when schema['format'] == 'email' => ['jane@acme.com'],
    'string' when schema['pattern'] != null => ['09:00'],
    'string' => ['A1'],
    'integer' => [1],
    'number' => [1],
    'boolean' => [true],
    'array' => [
      [_samples(schema['items'] as Map).first],
    ],
    'object' => [_sampleObject(schema)],
    _ => [null],
  };
}
