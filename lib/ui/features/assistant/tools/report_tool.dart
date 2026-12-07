import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_device_tools.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/enabled_modules.dart';
import 'package:admin/data/models/domain/report_definition.dart';
import 'package:admin/data/models/domain/report_payload.dart';
import 'package:admin/data/models/domain/report_preview.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/reports_repository.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_report_answer.dart';
import 'package:admin/domain/assistant/assistant_reports.dart';
import 'package:admin/domain/plan_gate.dart';
import 'package:admin/domain/reports/report_chart_model.dart';
import 'package:admin/domain/reports/report_column_types.dart';
import 'package:admin/domain/reports/report_engine.dart';
import 'package:admin/domain/reports/report_filter_options.dart';
import 'package:admin/domain/reports/report_group_label.dart';
import 'package:admin/domain/reports/report_measures.dart';
import 'package:admin/domain/reports/report_registry.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/dashboard/widgets/delta_chip.dart';
import 'package:admin/ui/features/reports/helpers/report_access.dart';
import 'package:admin/ui/features/reports/helpers/report_range.dart';
import 'package:admin/ui/features/reports/reports_view_model_factory.dart';
import 'package:admin/ui/features/reports/view_models/reports_view_model.dart';
import 'package:admin/ui/features/reports/views/reports_gallery_screen.dart';
import 'package:admin/ui/features/reports/widgets/report_cell_text.dart';
import 'package:admin/ui/features/reports/widgets/report_summary_card.dart';
import 'package:admin/utils/formatting.dart';

/// Longer than a report is polled for (60 s), and shorter than any tool may
/// take (75 s): this one still has a way on to offer.
const Duration kAssistantReportTimeout = Duration(seconds: 68);

const _notReady = AssistantDeviceRefused('The app is not ready yet.');

/// `build_report`: one of the app's reports, run as the user's own Reports
/// screen runs it and read by the same engine (docs/ai-assistant.md § Tools
/// run on the device). The model names the report and how to cut it; every
/// figure is the engine's.
Map<String, AssistantDeviceHandler> assistantReportTools(
  BuildContext? Function() contextOf, {
  Duration timeout = kAssistantReportTimeout,
}) => {
  'build_report': (companyId, call, {required stopped}) async {
    final services = contextOf()?.read<Services>();
    if (services == null) return _notReady;
    final run = _ReportRun(
      services: services,
      companyId: companyId,
      input: call.input,
      contextOf: contextOf,
    );
    if (run.blocked() case final why?) return AssistantDeviceAnswered(why);
    if (assistantReportProblem(run.definition, call.input) case final why?) {
      return AssistantDeviceRefused(why);
    }
    // From here on, the client looked up included, its time runs.
    final gaveUp = Completer<void>();
    final timer = Timer(timeout, gaveUp.complete);
    ReportsViewModel? vm;
    try {
      final found = run.findClient();
      final why = await Future.any<AssistantDeviceRefused?>([
        found,
        Future.any([
          stopped,
          gaveUp.future,
        ]).then((_) => const AssistantDeviceRefused('It took too long.')),
      ]);
      if (why != null) return why;
      await run.readFormats();
      vm = run.start();
      if (vm == null) return _notReady;
      if (!vm.definition.supportsPreview) {
        return AssistantDeviceAnswered(
          run.linkOnly(
            vm,
            'The app shows this report on its own page only, and the link '
            'opens it on that period. You have no figures from it.',
          ),
        );
      }
      // A report the user stopped, or that outlasts its time, is dropped: the
      // view model goes, and what it was waiting for with it.
      await Future.any([run.finish(vm), stopped, gaveUp.future]);
      return await run.answer(vm);
    } finally {
      timer.cancel();
      vm?.dispose();
    }
  },
};

/// One call of `build_report`.
class _ReportRun {
  _ReportRun({
    required this.services,
    required this.companyId,
    required this.input,
    required this.contextOf,
  }) : definition = reportDefinitionFor('${input['report']}');

  final Services services;
  final String companyId;
  final Map<String, Object?> input;
  final BuildContext? Function() contextOf;
  final ReportDefinition definition;

  Localization? get _l10n {
    final context = contextOf();
    return context == null || !context.mounted
        ? null
        : Localization.of(context);
  }

  String _tr(String key, [Map<String, String>? params]) =>
      _l10n?.lookup(key, params) ?? key;

  String get _route => reportRoutePath(definition.identifier);

  /// The client as the app names it, and by its own name alone, which is the
  /// one the model may hear: a client without one goes by its contact's.
  String _clientName = '';
  String _clientOwnName = '';

  /// Why this user has no such report, as the Reports screen decides; null
  /// when they do.
  AssistantLinksAnswer? blocked() {
    final session = services.auth.session.value;
    final me = session?.currentCompany;
    // The server emails a report to someone without `view_reports` instead of
    // answering them.
    if (me != null && !me.can('view_reports')) return _mayNotSee;
    if (!canOpenReport(definition, me)) {
      final off =
          me != null &&
          me.can(definition.requiredPermission) &&
          !isEntityModuleEnabledForCompany(definition.icon, me.enabledModules);
      return off
          ? const AssistantLinksAnswer.notFound(
              [],
              note: 'That part of the app is turned off for this company.',
            )
          : _mayNotSee;
    }
    if (!ReportsViewModelFactory.hasAccess(services)) {
      return AssistantLinksAnswer.notFound([
        AssistantLink(
          title: _tr('reports'),
          route: '/reports',
          plan: planGateFor(session, feature: GatedFeature.reports),
        ),
      ], note: 'Reports are part of a plan this account does not have.');
    }
    return null;
  }

  static const _mayNotSee = AssistantLinksAnswer.notFound(
    [],
    note: 'This user may not see that report; an admin can give them access.',
  );

  /// The client it is narrowed to, by name on screen: an id that is none
  /// would quietly be the report of everyone, or of someone else.
  Future<AssistantDeviceRefused?> findClient() async {
    final id = input['client_id'] as String?;
    if (id == null) return null;
    Future<bool> find() async {
      final found = (await services.clients.getByIds(
        companyId: companyId,
        ids: {id},
      )).firstOrNull;
      if (found == null) return false;
      _clientName = found.displayName;
      _clientOwnName = found.name;
      return true;
    }

    if (await find()) return null;
    try {
      await services.clients.refreshByIds(companyId: companyId, ids: {id});
    } catch (_) {
      // Looked for once more, and not found.
    }
    return await find()
        ? null
        : const AssistantDeviceRefused(
            'No client has that client_id: take it from find_clients.',
          );
  }

  /// A view model on the report asked for, not yet run; null before there is
  /// anything to draw it with.
  ReportsViewModel? start() {
    final l10n = _l10n;
    if (l10n == null) return null;
    final vm = ReportsViewModelFactory(
      services: services,
      companyId: companyId,
      l10n: () => _l10n,
    ).headless(definition.identifier);
    ReportsViewModelFactory.localize(vm, l10n);
    final groupBy = input['group_by'] as String?;
    vm.setPayload(_payload(vm.payload, groupBy));
    if (!definition.supportsPreview) return vm;
    if (groupBy != null) {
      vm.applyStarterView(assistantReportView(definition, groupBy)!);
    }
    if (input['measure'] case final String measure) {
      vm.setChartColumn(assistantReportMeasure(definition, measure));
    }
    if (input['compare'] == true) vm.setCompare(true);
    return vm;
  }

  ReportPayload _payload(ReportPayload opening, String? groupBy) {
    final from = input['date_from'] as String?;
    final to = input['date_to'] as String?;
    final range = input['range'];
    final status =
        input['status'] as List<String>? ??
        // Grouped by it, a status left out would be a group that is missing.
        (groupBy == 'status'
            ? null
            : kAssistantReportDefaultStatus[definition.identifier]);
    final client = input['client_id'] as String?;
    final asClients = definition.filterFields.contains(
      ReportFilterField.clientsMulti,
    );
    return opening.copyWith(
      datePreset: from != null
          ? ReportDatePreset.custom
          : kAssistantReportRanges[range],
      startDate: from == null ? null : () => Date.tryParse(from),
      endDate: to == null ? null : () => Date.tryParse(to),
      status: () => status?.join(','),
      clientId: () => asClients ? null : client,
      clients: () => asClients ? client : null,
      // Never an email: the server sends one for a request that doesn't say.
      sendEmail: false,
    );
  }

  /// Runs it, and the period before it where that is wanted.
  Future<void> finish(ReportsViewModel vm) async {
    await vm.runReport();
    await vm.comparison;
  }

  Future<AssistantDeviceOutcome> answer(ReportsViewModel vm) async {
    final run = vm.run;
    if (run.status != ReportRunStatus.ready) {
      return switch (run.error?.kind) {
        ReportErrorKind.rateLimited => const AssistantDeviceRefused(
          'Too many reports were run in the last minute. Ask again shortly.',
        ),
        ReportErrorKind.emailedInstead => const AssistantDeviceRefused(
          'The server emailed the report to the user instead of showing it.',
        ),
        // Still running, when its time was up.
        null || ReportErrorKind.timeout => AssistantDeviceAnswered(
          linkOnly(
            vm,
            'The report takes longer than usual to prepare. The link opens it '
            'and it finishes there. You have no figures from it.',
          ),
        ),
        _ => AssistantDeviceAnswered(
          linkOnly(
            vm,
            'The report could not be run just now. The link opens it to try '
            'again. You have no figures from it.',
          ),
        ),
      };
    }
    final formatter = _formatter!;
    final context = contextOf();
    if (context == null || !context.mounted) return _notReady;
    final answer = _read(context, vm, formatter);
    return AssistantDeviceAnswered(await _withKnownNames(vm, answer));
  }

  /// [answer], telling the model only the clients or vendors this device knows
  /// to be called that: the server names one that has no name of its own by
  /// its contact.
  Future<AssistantReportAnswer> _withKnownNames(
    ReportsViewModel vm,
    AssistantReportAnswer answer,
  ) async {
    final Future<Set<String>> Function(Set<String> names)? known =
        switch (vm.groupColumn?.identifier) {
          'client.name' => (names) => services.clients.namesAmong(
            companyId: companyId,
            names: names,
          ),
          'vendor.name' => (names) => services.vendors.namesAmong(
            companyId: companyId,
            names: names,
          ),
          _ => null,
        };
    if (known == null || answer.overTime) return answer;
    final names = await known({
      for (final l in answer.lines)
        if (!l.isOther) l.label,
    });
    return answer.withLines([
      for (final l in answer.lines)
        l.isOther || names.contains(l.label) ? l : l.onScreenOnly(),
    ]);
  }

  /// The report's page, opened as it was asked for, and [note] why it is all
  /// there is.
  AssistantLinksAnswer linkOnly(ReportsViewModel vm, String note) =>
      AssistantLinksAnswer([
        AssistantLink(
          title: _tr(definition.labelKey),
          crumb: [
            _tr('reports'),
            if (_period(vm) case final period when period.isNotEmpty) period,
          ].join(' › '),
          route: _route,
          report: AssistantReportView(definition.identifier, _viewState(vm)),
        ),
      ], note: note);

  /// The period it is of, in words; a file's two years are two links.
  String _period(ReportsViewModel vm) {
    final context = contextOf();
    final formatter = _formatter;
    return context == null ||
            !context.mounted ||
            formatter == null ||
            !definition.honoursDateRange
        ? ''
        : reportRangeLabel(context, vm.payload, formatter);
  }

  /// The company's formats, which the period is written in.
  Formatter? _formatter;
  Future<void> readFormats() async =>
      _formatter = await services.formatterFor(companyId);

  /// How the report opens, as its page will itself have it once it has run
  /// there: a view saved from here is not one that has changed when opened.
  static Map<String, dynamic> _viewState(ReportsViewModel vm) {
    final state = vm.reportViewState();
    final order = state['columnOrder'] as List? ?? const [];
    return {
      ...state,
      if (order.isNotEmpty)
        'columnOrder': [
          ...order,
          for (final c in vm.run.preview?.columns ?? const <ReportColumn>[])
            if (!order.contains(c.identifier)) c.identifier,
        ],
    };
  }

  AssistantReportAnswer _read(
    BuildContext context,
    ReportsViewModel vm,
    Formatter formatter,
  ) {
    final settings = formatter.settings;
    final measureId = resolveReportMeasureId(vm);
    final column = reportMeasureColumns(
      vm.run.preview,
    ).where((c) => c.identifier == measureId).firstOrNull;
    final isMoney = column?.type == ReportColumnType.money;
    // The engine files every figure under its row's currency, and the Reports
    // screen reads one at a time. Here there is no way to the others.
    ReportView read(ReportView v) =>
        isMoney ? v : _acrossCurrencies(v, measureId);

    final built = vm.buildView(
      companyCurrencyId: settings.currencyId,
      firstMonthOfYear: settings.firstMonthOfYear,
      firstDayOfWeek: settings.firstDayOfWeek,
    );
    final builtPrevious = vm.buildCompareView(
      companyCurrencyId: settings.currencyId,
      firstMonthOfYear: settings.firstMonthOfYear,
      firstDayOfWeek: settings.firstDayOfWeek,
    );
    final view = read(built);
    final previous = builtPrevious == null ? null : read(builtPrevious);
    final groupColumn = view.groups.isEmpty ? null : vm.groupColumn;
    final chart = ReportChartModels.build(
      view: view,
      measureId: measureId,
      currencyId: view.currencyId,
      groupColumn: groupColumn,
      splitByPeriod: false,
      fillSpan: vm.periodSpan,
      previous: previous,
      previousPeriodOf: vm.previousPeriodOf,
    );

    Decimal? totalOf(ReportView? v) => v == null
        ? null
        : column == null
        ? Decimal.fromInt(v.totalRowCount)
        : reportTotal(v.grandTotalsByCurrency, measureId, view.currencyId);

    final measure = column?.displayLabel ?? _tr(definition.labelKey);
    final window = vm.compareWindow;
    final hoursMinutes = services.hoursFormat.showsHoursMinutes;
    return AssistantReportAnswer(
      companyId: companyId,
      report: definition.identifier,
      title: _tr(definition.labelKey),
      subtitle: [
        if (groupColumn == null)
          measure
        else
          _tr('report_group_by_label', {
            'measure': measure,
            'dimension': _dimension(vm, groupColumn),
          }),
        if (definition.honoursDateRange)
          reportRangeLabel(context, vm.payload, formatter),
        _statuses(vm.payload),
      ].where((s) => s.isNotEmpty).join(' · '),
      measure: measure,
      unit: switch (column?.type) {
        null => AssistantReportUnit.count,
        ReportColumnType.money => AssistantReportUnit.money,
        ReportColumnType.duration => AssistantReportUnit.hours,
        _ => AssistantReportUnit.number,
      },
      currencyId: isMoney ? view.currencyId : '',
      lines: _lines(context, vm, view, chart, groupColumn, formatter),
      overTime: chart is ReportTimeSeriesChart,
      rowCount: view.totalRowCount,
      total: totalOf(view),
      previousTotal: totalOf(previous),
      comparison: window == null
          ? ''
          : formatter.dateRange(
              window.previousStart.toIso(),
              window.previousEnd.toIso(),
            ),
      lowerIsBetter:
          reportGoodDirection(definition, measureId) == GoodDirection.down,
      otherTotals: !isMoney
          ? const {}
          : {
              for (final e
                  in (view.grandTotalsByCurrency[measureId] ?? const {})
                      .entries)
                if (e.key != view.currencyId && e.value != Decimal.zero)
                  e.key: e.value,
            },
      namesStayOnScreen: assistantReportNamesStayOnScreen(
        groupBy: input['group_by'] as String?,
        ofRows: chart is ReportRankedChart && chart.fromRows,
      ),
      clientName: _clientName,
      modelClientName: _clientOwnName,
      beforeRefunds:
          definition.identifier == 'payment' && measureId == 'payment.amount',
      comparisonMissing: input['compare'] == true && previous == null,
      text: (value, {currencyId}) => reportMeasureText(
        value,
        column: column,
        formatter: formatter,
        currencyId: currencyId ?? view.currencyId,
        hoursMinutes: hoursMinutes,
      ),
      axisText: (value) => reportAxisText(
        value,
        column: column,
        formatter: formatter,
        currencyId: view.currencyId,
      ),
      view: AssistantReportView(definition.identifier, _viewState(vm)),
    );
  }

  /// [view] with its [measureId], a quantity or hours, added up whatever its
  /// rows' currency.
  static ReportView _acrossCurrencies(ReportView view, String measureId) {
    Map<String, Map<String, Decimal>> merged(
      Map<String, Map<String, Decimal>> totals,
    ) => {
      ...totals,
      if (totals[measureId] case final perCurrency?)
        measureId: {
          '': perCurrency.values.fold(Decimal.zero, (sum, v) => sum + v),
        },
    };
    return ReportView(
      visibleColumns: view.visibleColumns,
      rows: view.rows,
      groups: [
        for (final g in view.groups)
          GroupTotals(
            key: g.key,
            rows: g.rows,
            numericTotals: merged(g.numericTotals),
          ),
      ],
      grandTotalsByCurrency: merged(view.grandTotalsByCurrency),
      convertedGrandTotals: view.convertedGrandTotals,
      rowCountByCurrency: view.rowCountByCurrency,
      totalRowCount: view.totalRowCount,
      exchangeRatesAvailable: view.exchangeRatesAvailable,
      cellIndexByColumn: view.cellIndexByColumn,
    );
  }

  String _dimension(ReportsViewModel vm, ReportColumn column) =>
      isReportDateType(column.type) && vm.subgroup != null
      ? _tr(vm.subgroup!.labelKey)
      : column.displayLabel;

  /// The statuses it is narrowed to, as its filter names them.
  String _statuses(ReportPayload payload) {
    final chosen = {...?payload.status?.split(',')};
    return [
      for (final o
          in reportStatusOptions(definition.identifier) ??
              const <ReportFilterOption>[])
        if (chosen.contains(o.id)) _tr(o.labelKey),
    ].join(', ');
  }

  List<AssistantReportLine> _lines(
    BuildContext context,
    ReportsViewModel vm,
    ReportView view,
    ReportChartModel? chart,
    ReportColumn? groupColumn,
    Formatter formatter,
  ) {
    String label(String key) {
      final text = reportGroupDisplayLabel(
        key: key,
        columnType: groupColumn?.type,
        subgroup: vm.subgroup,
        formatter: formatter,
      );
      return text.isEmpty ? '—' : text;
    }

    switch (chart) {
      case ReportTimeSeriesChart(:final points, previous: final earlier):
        final axis = reportGroupAxisLabels(
          keys: [for (final p in points) p.key],
          subgroup: vm.subgroup,
          formatter: formatter,
        );
        return [
          for (final (i, p) in points.indexed)
            AssistantReportLine(
              label(p.key),
              p.value,
              axisLabel: axis[i],
              previous: i < earlier.length ? earlier[i] : null,
            ),
        ];
      case ReportRankedChart():
        return [
          for (final item in chart.items)
            AssistantReportLine(
              item.isOther
                  ? _tr('report_other_groups', {'count': '${item.count}'})
                  : chart.fromRows
                  ? reportRankedRowLabel(context, view, chart, item, formatter)
                  : label(item.key),
              item.value,
              previous: item.previous,
              isOther: item.isOther,
            ),
        ];
      case ReportPivotChart() || null:
        return const [];
    }
  }
}
