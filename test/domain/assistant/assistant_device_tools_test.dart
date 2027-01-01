import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_reports.dart';
import 'package:admin/domain/assistant/assistant_screens.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/reports/report_registry.dart';

AuthCompany _company({
  String permissions = '',
  bool admin = false,
  int modules = 0xFFFFFF,
}) => AuthCompany(
  id: 'co1',
  name: 'Co',
  displayName: 'Co',
  permissions: permissions,
  isAdmin: admin,
  isOwner: false,
  enabledModules: modules,
);

void main() {
  AssistantDeviceCall map(String tool, Object? input) =>
      mapAssistantDeviceCall(tool, input, phase: AssistantPhase.readOnly);

  Matcher refused(AssistantRefusalCode code) =>
      throwsA(isA<AssistantToolRefusal>().having((r) => r.code, 'code', code));

  test('a setting is found by words', () {
    expect(map('find_setting', {'query': ' invoice footer '}).input, {
      'query': 'invoice footer',
    });
    for (final bad in <Object?>[
      null,
      <String, Object?>{},
      {'query': ''},
      {'query': 7},
      {'query': 'a' * 101},
      {'query': 'two\nlines'},
      {'query': 'x', 'route': '/settings'},
    ]) {
      expect(
        () => map('find_setting', bad),
        refused(AssistantRefusalCode.invalidInput),
        reason: '$bad',
      );
    }
  });

  test('a screen is named, never addressed', () {
    expect(map('open_screen', {'screen': 'recurring_invoices'}).input, {
      'screen': 'recurring_invoices',
    });
    for (final bad in <Object?>[
      <String, Object?>{},
      {'screen': '/invoices'},
      {'screen': 'invoices/Wpmbk5ezJn'},
      {'screen': 'https://example.com'},
    ]) {
      expect(
        () => map('open_screen', bad),
        refused(AssistantRefusalCode.invalidInput),
        reason: '$bad',
      );
    }
  });

  test('settings are asked about by topic', () {
    expect(
      map('get_settings', {
        'topics': ['taxes', 'reminders', 'taxes'],
      }).input,
      {
        'topics': ['taxes', 'reminders'],
      },
    );
    for (final bad in <Object?>[
      <String, Object?>{},
      {'topics': <String>[]},
      {'topics': 'taxes'},
      {
        'topics': ['smtp_password'],
      },
      {
        'topics': ['taxes', 7],
      },
      {
        'topics': ['taxes'],
        'key': 'tax_rate1',
      },
    ]) {
      expect(
        () => map('get_settings', bad),
        refused(AssistantRefusalCode.invalidInput),
        reason: '$bad',
      );
    }
  });

  test('a report is named, and cut by the app\'s own words', () {
    expect(map('build_report', {'report': 'invoice'}).input, {
      'report': 'invoice',
      'compare': false,
    });
    expect(
      map('build_report', {
        'report': 'payment',
        'group_by': 'month',
        'measure': 'amount',
        'date_from': '2026-01-01',
        'date_to': '2026-03-31',
        'client_id': 'Wpmbk5ezJn',
        'status': ['completed', 'completed'],
        'compare': true,
      }).input,
      {
        'report': 'payment',
        'group_by': 'month',
        'measure': 'amount',
        'date_from': '2026-01-01',
        'date_to': '2026-03-31',
        'client_id': 'Wpmbk5ezJn',
        'status': ['completed'],
        'compare': true,
      },
    );
    for (final bad in <Map<String, Object?>>[
      {},
      {'report': 'contact'},
      {'report': 'invoice', 'group_by': 'client.name'},
      {'report': 'invoice', 'measure': 'invoice.amount'},
      {'report': 'invoice', 'range': '2026'},
      {'report': 'invoice', 'date_from': '2026-01-01'},
      {'report': 'invoice', 'date_from': '2026-02-01', 'date_to': '2026-01-01'},
      {'report': 'invoice', 'client_id': 'Acme, Inc.'},
      {'report': 'invoice', 'status': 'paid'},
      {'report': 'invoice', 'send_email': true},
    ]) {
      expect(
        () => map('build_report', bad),
        refused(AssistantRefusalCode.invalidInput),
        reason: '$bad',
      );
    }
  });

  test('the account is looked over, nothing to choose', () {
    for (final tool in ['review_account', 'feature_usage']) {
      expect(map(tool, const <String, Object?>{}).input, isEmpty);
      expect(
        () => map(tool, {'company_id': 'x'}),
        refused(AssistantRefusalCode.invalidInput),
      );
    }
  });

  group('a report is cut only as it can be', () {
    test('every way it can is one its own page offers', () {
      for (final id in kAssistantReports) {
        final report = reportDefinitionFor(id);
        for (final groupBy in kAssistantReportGroups.keys) {
          final view = assistantReportView(report, groupBy);
          if (!report.supportsPreview) continue;
          expect(
            assistantReportProblem(report, {'group_by': groupBy}),
            view == null ? isNotNull : isNull,
            reason: '$id by $groupBy',
          );
          if (view == null) continue;
          expect(
            report.starterViews.map((v) => v.group),
            contains(view.group),
            reason: '$id by $groupBy',
          );
        }
        for (final measure in kAssistantReportMeasures) {
          final column = assistantReportMeasure(report, measure);
          if (column == null || measure == 'count') continue;
          expect(report.headlineMeasureIds, contains(column));
        }
      }
    });

    test('everything the model can say works on some report, and everything '
        'a report can be cut by, it can say', () {
      final shown = [
        for (final id in kAssistantReports)
          if (reportDefinitionFor(id).supportsPreview) reportDefinitionFor(id),
      ];
      for (final group in kAssistantReportGroups.keys) {
        expect(
          shown.any((r) => assistantReportView(r, group) != null),
          isTrue,
          reason: group,
        );
      }
      for (final measure in kAssistantReportMeasures) {
        expect(
          shown.any((r) => assistantReportMeasure(r, measure) != null),
          isTrue,
          reason: measure,
        );
      }
      for (final status in kAssistantReportStatuses) {
        if (status == 'overdue') continue;
        expect(
          shown.any((r) => assistantReportStatuses(r).contains(status)),
          isTrue,
          reason: status,
        );
      }
      for (final report in shown) {
        for (final view in report.starterViews) {
          // One that also sets a status is that status, grouped the same way.
          final said = view.status == null
              ? kAssistantReportGroups.containsValue(view.labelKey)
              : assistantReportStatuses(report).contains(view.status) &&
                    report.starterViews.any(
                      (v) =>
                          v.group == view.group &&
                          kAssistantReportGroups.containsValue(v.labelKey),
                    );
          expect(
            view.subgroup != null || said,
            isTrue,
            reason: '${report.identifier} by ${view.labelKey}',
          );
        }
        for (final id in report.headlineMeasureIds) {
          expect(kAssistantReportMeasures, contains(id.split('.').last));
        }
      }
      for (final e in kAssistantReportDefaultStatus.entries) {
        expect(
          assistantReportStatuses(reportDefinitionFor(e.key)),
          containsAll(e.value),
        );
      }
    });

    test('what it can\'t, the model hears with what it can', () {
      String? problem(String report, Map<String, Object?> input) =>
          assistantReportProblem(reportDefinitionFor(report), input);
      expect(
        problem('invoice', {'group_by': 'product'}),
        'The invoice report can be grouped by: day, week, month, quarter, '
        'year, client, status.',
      );
      expect(
        problem('quote', {'measure': 'balance'}),
        'The measures of the quote report are: amount, count.',
      );
      expect(
        problem('invoice', {
          'status': ['approved'],
        }),
        contains('draft, sent, paid, unpaid, cancelled'),
      );
      // The server's filter for it takes in what isn't overdue.
      expect(
        problem('invoice', {
          'status': ['unpaid', 'overdue'],
        }),
        contains('find_invoices'),
      );
      expect(problem('transaction', {'client_id': 'x'}), contains('client'));
      expect(problem('invoice', {'client_id': 'x'}), isNull);
      // A file's page shows it as it is.
      expect(problem('profitloss', {'group_by': 'month'}), isNull);
    });
  });

  test('only a device tool is run on the device, and it is no MCP call', () {
    expect(
      () => map('find_invoices', <String, Object?>{}),
      refused(AssistantRefusalCode.unknownTool),
    );
    for (final tool in kAssistantTools.where((t) => t.isDevice)) {
      expect(tool.isWrite, isFalse, reason: tool.name);
      for (final call in [
        McpCall(tool: tool.name, operation: 'index'),
        McpCall(tool: 'settings', operation: tool.name),
      ]) {
        expect(checkMcpFloor(call), isNotNull, reason: '$call');
      }
    }
  });

  group('screens', () {
    test('each has a name of its own, and is found by it', () {
      final ids = [for (final s in AssistantScreen.values) s.id];
      expect(ids.toSet(), hasLength(ids.length));
      for (final s in AssistantScreen.values) {
        expect(AssistantScreen.byId(s.id), s);
      }
      expect(AssistantScreen.byId('nowhere'), isNull);
    });

    test('a module that is off says so, before any permission', () {
      final company = _company(modules: 0);
      expect(
        AssistantScreen.quotes.blockFor(company),
        AssistantScreenBlock.moduleOff,
      );
      // Always on.
      expect(AssistantScreen.clients.blockFor(_company(admin: true)), isNull);
      expect(AssistantScreen.quotes.blockFor(_company(admin: true)), isNull);
    });

    test('a user without permission has no way there, as in the sidebar', () {
      final none = _company();
      expect(
        AssistantScreen.invoices.blockFor(none),
        AssistantScreenBlock.noPermission,
      );
      expect(
        AssistantScreen.reports.blockFor(none),
        AssistantScreenBlock.noPermission,
      );
      expect(
        AssistantScreen.invoices.blockFor(_company(permissions: 'view_all')),
        isNull,
      );
      // A list they can only add to is still theirs to open.
      expect(
        AssistantScreen.invoices.blockFor(
          _company(permissions: 'create_invoice'),
        ),
        isNull,
      );
      for (final open in [
        AssistantScreen.dashboard,
        AssistantScreen.activity,
        AssistantScreen.outbox,
        AssistantScreen.settings,
      ]) {
        expect(open.blockFor(none), isNull, reason: open.id);
      }
    });
  });
}
