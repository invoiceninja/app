import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/domain/assistant/assistant_account_facts.dart';
import 'package:admin/domain/assistant/assistant_account_review.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_findings_answer.dart';
import 'package:admin/domain/assistant/assistant_report_answer.dart';
import 'package:admin/domain/assistant/assistant_reports.dart';
import 'package:admin/domain/assistant/assistant_screens.dart';
import 'package:admin/domain/assistant/assistant_settings_topics.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/reports/report_registry.dart';
import 'package:admin/ui/features/assistant/tools/account_tools.dart';
import 'package:admin/ui/features/assistant/tools/company_settings_tool.dart';
import 'package:admin/ui/features/assistant/tools/settings_tools.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';

import '../../test/_localization_helper.dart';

/// The tools the app answers itself, as it would for an admin with every
/// module, in English.
class EvalDevice implements AssistantDevicePort {
  final _l10n = bundledLocalization();

  @override
  Future<AssistantDeviceOutcome> run(
    AssistantDeviceCall call, {
    required Future<void> stopped,
  }) async => switch (call.tool) {
    'find_setting' => AssistantDeviceAnswered(
      findSettingAnswer('${call.input['query']}', _l10n, scope: _admin),
    ),
    'open_screen' => AssistantDeviceAnswered(
      openScreenAnswer(AssistantScreen.byId(call.input['screen'])!, _l10n),
    ),
    'get_settings' => AssistantDeviceAnswered(
      companySettingsAnswer(
        [
          for (final id in call.input['topics']! as List)
            AssistantSettingsTopic.byId(id)!,
        ],
        _l10n,
        company: _company,
        scope: _admin,
      ),
    ),
    'build_report' => switch (assistantReportProblem(
      reportDefinitionFor('${call.input['report']}'),
      call.input,
    )) {
      final why? => AssistantDeviceRefused(why),
      null => AssistantDeviceAnswered(_report(call.input)),
    },
    'review_account' => AssistantDeviceAnswered(
      reviewAccountAnswer('eval', _account, _l10n),
    ),
    'feature_usage' => AssistantDeviceAnswered(
      AssistantFindingsAnswer(
        companyId: 'eval',
        findings: const [
          AssistantFinding(
            AssistantCheck.useRecurring,
            tally: AssistantTally(4),
            name: 'Acme',
          ),
        ],
        suggestions: true,
      ),
    ),
    _ => const AssistantDeviceRefused('This app version cannot run it.'),
  };

  /// A company set up in ways a question can be asked about.
  static const _company = Company(
    enabledTaxRates: 1,
    settings: CompanySettings(
      paymentTerms: '30',
      enableReminder1: true,
      numDaysReminder1: 7,
      scheduleReminder1: 'after_due_date',
      taxName1: 'VAT',
      taxRate1: 20,
    ),
  );

  /// An account with something to do in it, held only in part.
  static final _account = AssistantAccountFacts(
    sees: const {EntityType.invoice, EntityType.client, EntityType.quote},
    overdue: AssistantTally(3, amounts: {'1': Decimal.fromInt(9840)}),
    drafts: const AssistantTally(2),
    setup: const AssistantSetupFacts(remindersOn: false, hasLogo: false),
    invoices: 120,
  );

  /// What was asked for, over figures of its own: it is graded by how the
  /// model cut the report.
  static AssistantReportAnswer _report(Map<String, Object?> input) =>
      AssistantReportAnswer(
        companyId: 'eval',
        report: '${input['report']}',
        title: '${input['report']}',
        subtitle: '${input['group_by']}, ${input['range']}',
        measure: '${input['measure'] ?? 'amount'}',
        unit: AssistantReportUnit.money,
        currencyId: '1',
        lines: [
          AssistantReportLine('First', Decimal.fromInt(9840)),
          AssistantReportLine('Second', Decimal.fromInt(1520)),
        ],
        overTime: false,
        rowCount: 12,
        total: Decimal.fromInt(11360),
        text: (value, {currencyId}) => '$value',
        axisText: (value) => '$value',
        view: AssistantReportView('${input['report']}', input),
      );
}

const _admin = SettingsSearchScope(
  enabledModules: 0xFFFFFF,
  isAdminOrOwner: true,
  isCascade: false,
  isHosted: true,
);
