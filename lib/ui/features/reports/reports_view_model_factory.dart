import 'package:decimal/decimal.dart';

import 'package:admin/app/services.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/models/domain/company_custom_fields.dart';
import 'package:admin/data/models/value/payment_type.dart';
import 'package:admin/domain/payment_types.dart';
import 'package:admin/domain/reports/credit_items_source.dart';
import 'package:admin/domain/reports/expense_tax_source.dart';
import 'package:admin/domain/reports/local_report_source.dart';
import 'package:admin/domain/reports/recurring_expenses_source.dart';
import 'package:admin/domain/reports/task_items_source.dart';
import 'package:admin/domain/reports/transactions_source.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/reports/view_models/reports_view_model.dart';

/// Makes one company's [ReportsViewModel], wired to the app: the Reports
/// screens' own (`ReportsHost`), and the one the AI assistant runs a report in.
/// One factory per view model: it holds the sources of the reports built on
/// the device, which belong to that company.
class ReportsViewModelFactory {
  ReportsViewModelFactory({
    required this.services,
    required this.companyId,
    required this.l10n,
  });

  final Services services;
  final String companyId;

  /// The app's words, read when a report built on the device needs them.
  final Localization? Function() l10n;

  /// The Task Items report's source, made the first time it is asked for —
  /// a host that never shows the report reads none of the repositories it
  /// needs.
  TaskItemsReportSource? _taskItems;

  /// The other reports built on the device, by identifier — made the same
  /// way, the first time each is asked for.
  final Map<String, LocalReportSource> _recordSources = {};

  /// Reports are Pro on hosted; a trial counts. With no session there is
  /// nothing to gate.
  static bool hasAccess(Services services) =>
      services.auth.session.value?.hasProAccess ?? true;

  TaskItemsReportSource _taskItemsSource() =>
      _taskItems ??= TaskItemsReportSource.from(
        tasks: services.tasks,
        clients: services.clients,
        projects: services.projects,
        users: services.user,
        taskStatuses: services.taskStatuses,
        groups: services.groupSettings,
        company: services.company,
        currencies: () => services.statics.currencies,
        idRemap: services.db.idRemapDao,
        supportsActivityDates: () => ServerFeatures.supports(
          services.serverVersion.value,
          ServerFeatures.taskActivityDates,
          isHosted: services.auth.session.value?.isHosted ?? false,
        ),
      );

  LocalReportSource? _localSourceFor(String identifier) {
    if (identifier == 'task_item') return _taskItemsSource();
    final made = _recordSources[identifier];
    if (made != null) return made;
    final source = _recordSource(identifier);
    if (source != null) _recordSources[identifier] = source;
    return source;
  }

  LocalReportSource? _recordSource(String identifier) {
    final s = services;
    // A record with no currency of its own is in the company's.
    Future<String> companyCurrency() async =>
        (await s.formatterFor(companyId)).settings.currencyId;
    return switch (identifier) {
      'credit_item' => creditItemsReportSource(
        credits: s.credits,
        clients: s.clients,
        groups: s.groupSettings,
        idRemap: s.db.idRemapDao,
        currencies: () => s.statics.currencies,
        companyCurrencyId: companyCurrency,
      ),
      'expense_tax' => expenseTaxReportSource(
        expenses: s.expenses,
        clients: s.clients,
        vendors: s.vendors,
        categories: s.expenseCategories,
        idRemap: s.db.idRemapDao,
        currencies: () => s.statics.currencies,
        companyCurrencyId: companyCurrency,
        percent: () async {
          final f = await s.formatterFor(companyId);
          return (Decimal rate) => f.percent(rate.toDouble());
        },
      ),
      'recurring_expense' => recurringExpensesReportSource(
        recurringExpenses: s.recurringExpenses,
        clients: s.clients,
        vendors: s.vendors,
        categories: s.expenseCategories,
        users: s.user,
        idRemap: s.db.idRemapDao,
        currencies: () => s.statics.currencies,
        // Under the company's own names (docs/payment-types.md).
        paymentTypes: () {
          final words = l10n();
          return {
            for (final t in s.statics.paymentTypes.values)
              t.id: PaymentType(id: t.id, name: paymentTypeName(words, t)),
          };
        },
        companyCurrencyId: companyCurrency,
      ),
      'transaction' => transactionsReportSource(
        transactions: s.bankTransactions,
        bankAccounts: s.bankAccounts,
        vendors: s.vendors,
        categories: s.expenseCategories,
        invoices: s.invoices,
        expenses: s.expenses,
        payments: s.payments,
        idRemap: s.db.idRemapDao,
        currencies: () => s.statics.currencies,
        companyCurrencyId: companyCurrency,
      ),
      _ => null,
    };
  }

  /// The view model the Reports screens share: it remembers each report and
  /// runs it by itself.
  ReportsViewModel forScreens() => _make(
    onScreen: true,
    tasksCrossRange: (query) => _taskItemsSource().crossesRange(query),
  );

  /// One that nothing is drawn from: it runs [report] when it is told to, and
  /// neither reads nor writes what the screens remember.
  ReportsViewModel headless(String report) =>
      _make(onScreen: false, report: report);

  ReportsViewModel _make({
    required bool onScreen,
    String? report,
    Future<bool> Function(ReportQuery query)? tasksCrossRange,
  }) => ReportsViewModel(
    repo: services.reports,
    statics: services.statics,
    initialReport: report,
    navStateDao: onScreen ? services.db.navStateDao : null,
    companyId: companyId,
    fetchRowIds: onScreen,
    autoRun: onScreen,
    // Read when a run would start, so a plan that lapses or is upgraded
    // mid-session is honoured without rebuilding anything.
    canRun: () => hasAccess(services),
    online: onScreen ? services.connectivity.isOnlineStream : null,
    companyCurrencyId: companyId.isEmpty
        ? null
        : () async =>
              (await services.formatterFor(companyId)).settings.currencyId,
    companyFormat: companyId.isEmpty
        ? null
        : () async {
            final f = await services.formatterFor(companyId);
            return (
              datePattern: f.dateFormats[f.settings.dateFormatId]?.format,
              firstMonthOfYear: f.settings.firstMonthOfYear,
            );
          },
    customFieldLabels: companyId.isEmpty
        ? null
        : () async {
            final company = await services.company.get(companyId);
            if (company == null) return const {};
            return {
              for (final slot in company.customFields.keys)
                slot: company.customFieldLabel(slot),
            };
          },
    supportsRowSplit: (since) => ServerFeatures.supports(
      services.serverVersion.value,
      since,
      isHosted: services.auth.session.value?.isHosted ?? false,
    ),
    localSourceFor: _localSourceFor,
    tasksCrossRange: tasksCrossRange,
  );

  /// The localized headers [vm] can't resolve itself, having no
  /// `BuildContext`. Used only on the next run: the synthetic Product-report
  /// `stock_value` column, and the optional date column, whose header the
  /// server answers with an unresolved `"texts."`.
  static void localize(ReportsViewModel vm, Localization? l10n) {
    String tr(String key) => l10n?.lookup(key) ?? key;
    vm.stockValueLabel = tr('stock_value');
    vm.optionalDateColumnLabel = tr('created_at');
    vm.localLabel = tr;
  }
}
