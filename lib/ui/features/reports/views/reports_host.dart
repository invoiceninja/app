import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/hours_format_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/formatter_scope.dart';
import 'package:admin/ui/features/reports/reports_view_model_factory.dart';
import 'package:admin/ui/features/reports/view_models/reports_view_model.dart';
import 'package:admin/ui/features/reports/widgets/report_cell_text.dart';
import 'package:admin/utils/formatting.dart';

/// Owns what every Reports route shares: the [ReportsViewModel] and the
/// company's [Formatter].
///
/// **Above the routes, not in them.** The gallery and each report are
/// separate routes of one branch, and the view model has to outlive a move
/// between them — it is what remembers each report's state, holds the result
/// on screen, and writes the one blob all of that is persisted in. A view
/// model per route would be two writers flushing the same blob during every
/// switch, and a result thrown away every time the reader glanced at the
/// gallery.
///
/// Both are rebuilt when the session's company changes (from the session
/// listener, never from `build`, which would dispose a notifier mid-rebuild).
class ReportsHost extends StatefulWidget {
  const ReportsHost({super.key, required this.child});

  final Widget child;

  @override
  State<ReportsHost> createState() => _ReportsHostState();
}

class _ReportsHostState extends State<ReportsHost> {
  late Services _services;
  late ReportsViewModel _vm;
  late String _companyId;
  late bool _hadAccess;
  Formatter? _formatter;

  @override
  void initState() {
    super.initState();
    _services = context.read<Services>();
    _companyId = _services.auth.session.value?.currentCompanyId ?? '';
    _hadAccess = _hasAccess;
    _vm = _buildVm();
    _services.auth.session.addListener(_onSessionChanged);
    if (_companyId.isNotEmpty) _loadFormatter();
  }

  bool get _hasAccess => ReportsViewModelFactory.hasAccess(_services);

  ReportsViewModel _buildVm() => ReportsViewModelFactory(
    services: _services,
    companyId: _companyId,
    l10n: () => mounted ? Localization.of(context) : null,
  ).forScreens();

  void _loadFormatter() {
    final loadingFor = _companyId;
    _services.formatterFor(loadingFor).then((f) {
      if (!mounted || loadingFor != _companyId) return;
      setState(() => _formatter = f);
    });
  }

  void _onSessionChanged() {
    final nextId = _services.auth.session.value?.currentCompanyId ?? '';
    if (nextId == _companyId) {
      // Same company: the one thing that can have changed for this screen is
      // whether the plan lets a report run. Make the run it was owed.
      final access = _hasAccess;
      if (access != _hadAccess) {
        _hadAccess = access;
        if (access) _vm.retryOwed();
        if (mounted) setState(() {});
      }
      return;
    }
    final oldVm = _vm;
    setState(() {
      _companyId = nextId;
      _formatter = null;
      _hadAccess = _hasAccess;
      _vm = _buildVm();
    });
    oldVm.dispose();
    if (_companyId.isNotEmpty) _loadFormatter();
  }

  @override
  void dispose() {
    _services.auth.session.removeListener(_onSessionChanged);
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Not while the formatter loads: the view model resolved the year's
    // first month itself before its first run, and a placeholder January
    // here would move a report built on the device to the calendar year.
    final formatter = _formatter;
    if (formatter != null) {
      _vm.firstMonthOfYear = formatter.settings.firstMonthOfYear;
    }
    // Re-applied on a locale change, since build re-runs.
    ReportsViewModelFactory.localize(_vm, Localization.of(context));
    return ChangeNotifierProvider<ReportsViewModel>.value(
      value: _vm,
      // Always mounted, formatter or not: switching the scope in when the
      // formatter lands would change the tree's shape and remount everything
      // under it.
      child: ValueListenableBuilder<String>(
        valueListenable: _services.hoursFormat,
        builder: (context, format, child) => ReportHoursFormat(
          hoursMinutes: format == kHoursFormatHoursMinutes,
          child: child!,
        ),
        child: FormatterScope(formatter: _formatter, child: widget.child),
      ),
    );
  }
}
