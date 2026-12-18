import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/calendar_week_start.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_card.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_model.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_views.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';
import 'package:admin/utils/formatting.dart';

/// `/tasks/time-check`: Time check as a page, where the Day view has no room
/// for its panel (docs/time-audit.md). Every issue of the range as a card,
/// grouped by day, then what was checked.
class TimeCheckScreen extends StatefulWidget {
  const TimeCheckScreen({super.key});

  @override
  State<TimeCheckScreen> createState() => _TimeCheckScreenState();
}

class _TimeCheckScreenState extends State<TimeCheckScreen> {
  late final Services _services;
  String? _companyId;
  TimeCheckModel? _model;
  TimeCheckActions? _actions;
  Formatter? _formatter;

  /// Time check's "This week" start: the Week view's.
  int _weekStart = 0;

  @override
  void initState() {
    super.initState();
    _services = context.read<Services>();
    _services.auth.session.addListener(_onSession);
    _onSession();
  }

  /// A company switch rebuilds the model for the new company.
  void _onSession() {
    final companyId = _services.auth.session.value?.currentCompanyId;
    if (companyId == null || companyId == _companyId) return;
    final old = _model;
    _companyId = companyId;
    _formatter = _services.formatterIfReady(companyId);
    _model = buildTimeCheckModel(
      _services,
      companyId,
      firstDayOfWeek: () => _weekStart,
    );
    final edits = TimelineEdits(
      services: _services,
      companyId: companyId,
      military: _formatter?.settings.enableMilitaryTime ?? false,
    );
    _actions = _model == null
        ? null
        : TimeCheckActions(edits: edits, model: _model!);
    old?.dispose();
    if (mounted) setState(() {});
    if (_formatter == null) {
      _services.formatterFor(companyId).then((f) {
        if (!mounted || _companyId != companyId) return;
        setState(() {
          _formatter = f;
          _weekStart = calendarFirstDayOfWeek(context, f);
        });
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _weekStart = calendarFirstDayOfWeek(context, _formatter);
  }

  @override
  void dispose() {
    _services.auth.session.removeListener(_onSession);
    _model?.dispose();
    super.dispose();
  }

  bool _leaving = false;

  /// Back to the Tasks list, once: Time check is off or not offered.
  void _leave() {
    if (_leaving) return;
    _leaving = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.go('/tasks');
    });
  }

  @override
  Widget build(BuildContext context) {
    final model = _model, actions = _actions;
    if (model == null) _leave();
    final touch = Env.isTouchPrimary;
    final military = _formatter?.settings.enableMilitaryTime ?? false;
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/tasks'),
        ),
        title: Text(context.tr('time_check')),
        actions: [
          if (model != null) ...[
            ListenableBuilder(
              listenable: model,
              builder: (context, _) =>
                  TimeCheckRangeMenu(model: model, touch: touch),
            ),
            ListenableBuilder(
              listenable: model,
              builder: (context, _) => TimeCheckMoreMenu(model: model),
            ),
          ],
        ],
      ),
      body: model == null || actions == null
          ? const SizedBox.shrink()
          : ListenableBuilder(
              listenable: model,
              builder: (context, _) {
                // Switched off meanwhile: nothing to show here.
                if (!model.enabled) {
                  _leave();
                  return const SizedBox.shrink();
                }
                if (!model.hasLoaded) {
                  return const Center(child: CircularProgressIndicator());
                }
                final issues = model.audit.issues;
                final days = <Date>[
                  for (final i in issues)
                    if (!issues
                        .takeWhile((x) => !identical(x, i))
                        .any((x) => x.day == i.day))
                      i.day,
                ].reversed.toList();
                final pad = EdgeInsets.symmetric(
                  horizontal: InSpacing.lg(context),
                );
                return ListView(
                  addAutomaticKeepAlives: false,
                  padding: pad.copyWith(
                    bottom: 24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    if (issues.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          context.tr('time_check_to_check', {
                            'count': '${issues.length}',
                          }),
                        ),
                      ),
                    if (issues.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: TimeCheckEmpty(model: model, touch: touch),
                      ),
                    // Newest day first: today's at the top.
                    for (final day in days) ...[
                      TimeCheckSectionLabel(
                        timeCheckDayLabel(context, day, _formatter),
                      ),
                      for (final i in issues.where((x) => x.day == day))
                        Padding(
                          key: ValueKey(i.key),
                          padding: const EdgeInsets.only(bottom: 12),
                          child: TimeCheckCard(
                            issue: i,
                            actions: actions,
                            military: military,
                            formatter: _formatter,
                            touch: touch,
                          ),
                        ),
                    ],
                    const SizedBox(height: 8),
                    TimeCheckFooter(
                      model: model,
                      formatter: _formatter,
                      touch: touch,
                    ),
                  ],
                );
              },
            ),
    );
  }
}
