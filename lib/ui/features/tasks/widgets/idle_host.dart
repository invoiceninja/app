import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/menu_bar/menu_bar_timer_host.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/services/activity_monitor.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/tasks/idle_time.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/entity_picker_field.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/settings/widgets/time_tracking_section.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel_controller.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/quick_log_time_sheet.dart';
import 'package:admin/ui/features/tasks/widgets/reminder_host.dart';
import 'package:admin/utils/formatting.dart';

/// Time away that hasn't been answered yet: shown as "Away 23 min ?" on the
/// floating timer, and asked again when the app comes back to the front.
/// Null when there is none.
final ValueNotifier<AwayPeriod?> pendingAway = ValueNotifier(null);

/// Opens the prompt for [pendingAway], when there is one: the floating
/// timer's chip calls it.
void Function()? askAboutAway;

/// What happens to a stretch away: asked about now, kept until a timer can
/// take the answer, or dropped once no timer that ran through it is left.
enum AwayStep { ask, wait, drop }

/// Whether [away] says anything about [t]: it ran through the stretch, and was
/// started on this computer. Time away from here is no time away from work
/// timed on a phone (invoiceninja/app#268).
bool _concerns(AwayPeriod away, PanelTimer t) =>
    t.startedHere && t.canStop && t.since.isBefore(away.from);

/// [running] as the panel lists it. A timer the user can stop that was started
/// here and ran through the stretch keeps it; one that is open in its edit form (whose
/// draft would undo the answer at Save) or in another company makes it wait.
@visibleForTesting
AwayStep awayStepFor(AwayPeriod away, List<PanelTimer> running) {
  final through = [
    for (final t in running)
      if (_concerns(away, t)) t,
  ];
  if (through.isEmpty) return AwayStep.drop;
  return through.any((t) => t.activeCompany && !t.inForm)
      ? AwayStep.ask
      : AwayStep.wait;
}

/// Notices time away while a timer started on this computer runs, on the
/// desktop, and asks what to do with it (docs/idle-detection.md). Mounted
/// once, around the shell.
class IdleHost extends StatefulWidget {
  const IdleHost({super.key, required this.child});

  final Widget child;

  @override
  State<IdleHost> createState() => _IdleHostState();
}

class _IdleHostState extends State<IdleHost> with WidgetsBindingObserver {
  late final Services _services;
  late final TimerPanelController _panel;
  final ActivityMonitor _monitor = ActivityMonitor.shared;
  final IdleTracker _tracker = IdleTracker(threshold: null);
  final AwayQueue _queue = AwayQueue();
  Timer? _ticker;
  bool _asking = false;
  bool _sampling = false;

  /// The timers an answer may change: started here, in the open company,
  /// stoppable here, and not open in their edit form (whose draft would undo
  /// the answer at Save) — the panel's own Stop rules.
  List<PanelTimer> _answerable(AwayPeriod away) => [
    for (final t in _panel.running)
      if (_concerns(away, t) && t.activeCompany && !t.inForm) t,
  ];

  void _publish() => pendingAway.value = _queue.current;

  /// A stretch waits for a timer to take its answer (its form closed, its
  /// company opened): asked about then.
  bool _waiting = false;

  bool get _enabled => Env.isDesktop;

  @override
  void initState() {
    super.initState();
    _services = context.read<Services>();
    _panel = _services.timerPanel;
    if (!_enabled) return;
    WidgetsBinding.instance.addObserver(this);
    _panel.addListener(_onTimers);
    askAboutAway = _ask;
    _onTimers();
  }

  @override
  void dispose() {
    if (_enabled) {
      WidgetsBinding.instance.removeObserver(this);
      _panel.removeListener(_onTimers);
    }
    if (askAboutAway == _ask) askAboutAway = null;
    _ticker?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && pendingAway.value != null) {
      unawaited(_ask());
    }
  }

  void _onTimers() {
    final running = _panel.running.any((t) => t.startedHere);
    if (!running) {
      _tracker.stop();
      // Nothing left to apply it to.
      _queue.clear();
      _publish();
    }
    final waiting = _queue.current;
    if (_waiting && waiting != null) {
      switch (awayStepFor(waiting, _panel.running)) {
        case AwayStep.ask
            when WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed:
          _waiting = false;
          unawaited(_ask());
        case AwayStep.drop:
          _waiting = false;
          _queue.answered(waiting);
          _publish();
        case _:
      }
    }
    if (running == (_ticker != null)) return;
    _ticker?.cancel();
    _ticker = running
        ? Timer.periodic(_tracker.interval, (_) => _sample())
        : null;
    if (running) _sample();
  }

  Future<void> _sample() async {
    // One read at a time: a bus that is slow to answer must not pile them up.
    if (_sampling) return;
    _sampling = true;
    final Duration? idle;
    try {
      final minutes = idleMinutesOf(_services.idleMinutesPref.value);
      _tracker.threshold = minutes == 0 ? null : Duration(minutes: minutes);
      idle = await _monitor.idle();
    } finally {
      _sampling = false;
    }
    final away = _tracker.sample(DateTime.now(), idle);
    if (away == null || !mounted) return;
    // Kept even when no timer can take the answer yet (open in its form, in
    // another company): asked about once one can, never kept on its own.
    final step = awayStepFor(away, _panel.running);
    if (step == AwayStep.drop) return;
    _queue.add(away);
    _publish();
    final resumed =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (step == AwayStep.wait) {
      _waiting = true;
    } else if (resumed) {
      unawaited(_ask());
    } else {
      _notify(pendingAway.value!);
    }
  }

  /// The app is behind: a notification, whose tap brings it forward to ask.
  void _notify(AwayPeriod away) {
    // Held back with the reminders: the chip and the ask on return cover it.
    if (!kRemindersShipped) return;
    final notifications = _services.localNotifications;
    final title = _title(context, away);
    final body = context.tr('away_notification_body');
    unawaited(
      startTrackingNotifications(context, notifications).then(
        (_) => notifications.show(
          id: kAwayNotificationId,
          title: title,
          body: body,
          payload: 'away',
        ),
      ),
    );
  }

  Future<void> _ask() async {
    final away = _queue.current;
    if (away == null || _asking || !mounted) return;
    switch (awayStepFor(away, _panel.running)) {
      case AwayStep.drop:
        _queue.answered(away);
        _publish();
        if (_queue.current != null) unawaited(_ask());
        return;
      case AwayStep.wait:
        _waiting = true;
        return;
      case AwayStep.ask:
        break;
    }
    final timers = _answerable(away);
    _asking = true;
    try {
      final decision = await showDialog<IdleDecision>(
        context: context,
        anchorPoint: foldAnchorPoint(context),
        barrierDismissible: false,
        builder: (_) => IdlePromptDialog(away: away, timers: timers),
      );
      // Esc: decide later. The chip keeps the question.
      if (decision == null || !mounted) return;
      final error = context.tr('an_error_occurred');
      await _apply(away, timers, decision);
      _queue.answered(away);
      _publish();
      _tracker.reset();
      // One answer: the menu bar's own sleep offer goes too.
      if (away.slept) unawaited(clearMenuBarSleep?.call());
      unawaited(_services.localNotifications.cancel(kAwayNotificationId));
      if (!mounted) return;
      if (decision.failed) Notify.error(context, error);
    } finally {
      _asking = false;
    }
    // The next stretch, if one waited behind this one.
    if (mounted && _queue.current != null) unawaited(_ask());
  }

  Future<void> _apply(
    AwayPeriod away,
    List<PanelTimer> timers,
    IdleDecision decision,
  ) async {
    final tasks = _services.tasks;
    for (final t in timers) {
      try {
        final fresh = await tasks
            .watch(companyId: t.companyId, id: t.taskId)
            .first;
        if (fresh == null) continue;
        final log = applyAwayToLog(fresh.timeLog, away, decision.choice);
        if (log == null || identical(log, fresh.timeLog)) continue;
        await tasks.save(
          companyId: t.companyId,
          task: fresh.copyWith(timeLog: log),
        );
      } catch (_) {
        decision.failed = true;
      }
    }
    if (decision.choice != IdleChoice.newEntry) return;
    final companyId = _services.auth.session.value?.currentCompanyId;
    if (companyId == null) return;
    final target = decision.task;
    try {
      if (target == null) {
        final entry = TimeEntry(
          start: away.from,
          stop: away.to,
          description: decision.description,
          billable: decision.billable,
        );
        await tasks.create(
          companyId: companyId,
          draft: emptyTask().copyWith(
            description: decision.newTaskName.trim(),
            timeLog: [entry],
            updatedAt: DateTime.now().toUtc(),
          ),
        );
        return;
      }
      final fresh = await tasks
          .watch(companyId: companyId, id: target.id)
          .first;
      if (fresh == null) return;
      final log = addAwayEntry(
        fresh.timeLog,
        away,
        description: decision.description,
        billable: decision.billable,
      );
      if (log == null) {
        decision.failed = true;
        return;
      }
      await tasks.save(
        companyId: companyId,
        task: fresh.copyWith(timeLog: log),
      );
    } catch (_) {
      decision.failed = true;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The notification id of "You were away".
const kAwayNotificationId = 7104;

/// "23 min", "2 h 5 min", in the user's language.
String _minutesText(BuildContext context, Duration d) {
  final m = (d.inSeconds / 60).round();
  final h = m ~/ 60;
  final r = m % 60;
  final hours = context.tr('hours_short_count', {'count': '$h'});
  final minutes = context.tr('minutes_short_count', {'count': '$r'});
  if (h == 0) return minutes;
  return r == 0 ? hours : '$hours $minutes';
}

String _title(BuildContext context, AwayPeriod away) => context.tr(
  away.slept
      ? (defaultTargetPlatform == TargetPlatform.macOS
            ? 'away_mac_slept'
            : 'away_computer_slept')
      : 'away_for',
  {'duration': _minutesText(context, away.length)},
);

/// The prompt's answer.
class IdleDecision {
  IdleDecision(
    this.choice, {
    this.task,
    this.newTaskName = '',
    this.description = '',
    this.billable = true,
  });

  final IdleChoice choice;

  /// For [IdleChoice.newEntry]: the task the time goes on; null for a new
  /// one named [newTaskName].
  final Task? task;
  final String newTaskName;
  final String description;
  final bool billable;

  /// Set while applying: something could not be saved.
  bool failed = false;
}

/// "You were away for 23 minutes": the four answers in one fixed order, each
/// spelling out its result, keys 1 to 4 and Enter for the default; a second
/// step for logging the time on another task.
class IdlePromptDialog extends StatefulWidget {
  const IdlePromptDialog({super.key, required this.away, required this.timers});

  final AwayPeriod away;
  final List<PanelTimer> timers;

  @override
  State<IdlePromptDialog> createState() => _IdlePromptDialogState();
}

class _IdlePromptDialogState extends State<IdlePromptDialog> {
  /// Keys are ignored this long after the prompt opens: the keystroke that
  /// ended the time away must not answer it.
  static const _guard = Duration(seconds: 1);

  /// Set as the prompt is built, not at the first key (a `late` field would
  /// be): the guard runs from when the user could first see it.
  final DateTime _opened = DateTime.now();
  late final IdleChoice _default = defaultIdleChoice(widget.away);
  bool _secondStep = false;
  Task? _task;
  String _newName = '';
  final _description = TextEditingController();
  bool _billable = true;
  final _focus = FocusNode();

  @override
  void dispose() {
    _description.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _armed => DateTime.now().difference(_opened) >= _guard;

  void _choose(IdleChoice choice) {
    if (choice == IdleChoice.newEntry) {
      setState(() => _secondStep = true);
      return;
    }
    Navigator.of(context).pop(IdleDecision(choice));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_secondStep) {
      // Esc goes back a step; everything else is the fields'.
      if (event.logicalKey != LogicalKeyboardKey.escape) {
        return KeyEventResult.ignored;
      }
      setState(() => _secondStep = false);
      return KeyEventResult.handled;
    }
    if (!_armed) return KeyEventResult.handled;
    final key = event.logicalKey;
    final index = switch (key) {
      LogicalKeyboardKey.digit1 || LogicalKeyboardKey.numpad1 => 0,
      LogicalKeyboardKey.digit2 || LogicalKeyboardKey.numpad2 => 1,
      LogicalKeyboardKey.digit3 || LogicalKeyboardKey.numpad3 => 2,
      LogicalKeyboardKey.digit4 || LogicalKeyboardKey.numpad4 => 3,
      _ => null,
    };
    if (index != null) {
      _choose(IdleChoice.values[index]);
      return KeyEventResult.handled;
    }
    // Enter on the prompt itself picks the default; on a focused row or
    // button it is that control's (its own activate shortcut).
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        _focus.hasPrimaryFocus) {
      _choose(_default);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String _time(BuildContext context, DateTime t) {
    final services = context.read<Services>();
    final formatter = services.formatterIfReady(
      services.auth.session.value?.currentCompanyId ?? '',
    );
    final local = t.toLocal();
    return formatTimeOfDay(
      local.hour,
      local.minute,
      military: formatter?.settings.enableMilitaryTime ?? false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final away = widget.away;
    final from = _time(context, away.from);
    final to = _time(context, away.to);
    final length = _minutesText(context, away.length);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: AlertDialog(
        title: Text(
          _secondStep
              ? context.tr('away_log_range', {'from': from, 'to': to})
              : _title(context, away),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            child: _secondStep
                ? _newEntryStep(context, length)
                : _choices(context, from, to, length),
          ),
        ),
        actions: _secondStep
            ? [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  onPressed: () => setState(() => _secondStep = false),
                  child: Text(context.tr('back')),
                ),
                FilledButton(
                  key: const Key('away_log'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 44),
                  ),
                  onPressed: _task == null && _newName.trim().isEmpty
                      ? null
                      : () => Navigator.of(context).pop(
                          IdleDecision(
                            IdleChoice.newEntry,
                            task: _task,
                            newTaskName: _newName,
                            description: _description.text.trim(),
                            billable: _billable,
                          ),
                        ),
                  child: Text(
                    context.tr('away_log_length', {'duration': length}),
                  ),
                ),
              ]
            // The way to decide later without a keyboard.
            : [
                TextButton(
                  key: const Key('away_later'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(context.tr('later')),
                ),
              ],
      ),
    );
  }

  Widget _choices(BuildContext context, String from, String to, String length) {
    final tokens = context.inTheme;
    final first = widget.timers.first.title;
    final rows = <(IdleChoice, String, String)>[
      (
        IdleChoice.discardAndContinue,
        context.tr('away_discard_continue'),
        context.tr('away_discard_continue_help', {'duration': length}),
      ),
      (
        IdleChoice.stopAt,
        context.tr('away_stop_at', {'time': from}),
        context.tr('away_stop_at_help'),
      ),
      (
        IdleChoice.keep,
        context.tr('away_keep'),
        widget.timers.length == 1
            ? context.tr('away_keep_help', {'duration': length, 'name': first})
            : context.tr('away_keep_help_all', {'duration': length}),
      ),
      (
        IdleChoice.newEntry,
        context.tr('away_new_entry'),
        context.tr('away_new_entry_help', {'from': from, 'to': to}),
      ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.timers.length == 1
              ? context.tr('away_while_one', {'from': from, 'to': to})
              : context.tr('away_while_many', {
                  'from': from,
                  'to': to,
                  'count': '${widget.timers.length}',
                }),
          style: TextStyle(color: tokens.ink2, fontSize: 13),
        ),
        const SizedBox(height: 8),
        for (final t in widget.timers)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '${t.title}${t.client.isEmpty ? '' : ' · ${t.client}'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        const SizedBox(height: 8),
        for (var i = 0; i < rows.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _ChoiceRow(
              key: Key('away_choice_${rows[i].$1.name}'),
              title: rows[i].$2,
              help: rows[i].$3,
              keyLabel: '${i + 1}',
              isDefault: rows[i].$1 == _default,
              onTap: () => _choose(rows[i].$1),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (idleMinutesOf(
                        context.read<Services>().idleMinutesPref.value,
                      ) >
                      0)
                    Text(
                      context.tr('away_ask_after', {
                        'minutes':
                            '${idleMinutesOf(context.read<Services>().idleMinutesPref.value)}',
                      }),
                      style: TextStyle(color: tokens.ink3, fontSize: 12),
                    ),
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      GoRouter.of(
                        context,
                      ).go('/settings/device_settings/time_tracking');
                    },
                    child: Text(context.tr('change')),
                  ),
                ],
              ),
            ),
            Text(
              context.tr('away_esc_later'),
              style: TextStyle(color: tokens.ink3, fontSize: 12),
            ),
          ],
        ),
      ],
    );
  }

  Widget _newEntryStep(BuildContext context, String length) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('away_new_entry_continues', {
            'name': widget.timers.first.title,
          }),
          style: TextStyle(color: context.inTheme.ink2, fontSize: 13),
        ),
        const SizedBox(height: 12),
        EntityPickerField<Task>(
          key: const Key('away_task'),
          label: context.tr('task'),
          autofocus: true,
          cacheKey: (companyId, 'away'),
          selectedId: _task?.id ?? '',
          itemsStream: () => services.tasks
              .watchAllActive(companyId: companyId)
              .map(
                (tasks) => [
                  for (final t in tasks)
                    if (!t.isInvoiced &&
                        !t.isRunning &&
                        !widget.timers.any((p) => p.taskId == t.id))
                      t,
                ],
              ),
          watchById: (id) => services.tasks.watch(companyId: companyId, id: id),
          displayString: quickLogTaskLabel,
          idOf: (t) => t.id,
          emptyHintKey: 'no_records_found',
          onCreateRequested: (context, query) async {
            // Named, created on Log: nothing is saved until the answer.
            setState(() {
              _task = null;
              _newName = query.trim();
            });
            return null;
          },
          onChanged: (t) => setState(() {
            _task = t;
            if (t != null) _newName = '';
          }),
        ),
        if (_task == null && _newName.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              context.tr('away_new_task_named', {'name': _newName}),
              style: TextStyle(color: context.inTheme.ink3, fontSize: 12),
            ),
          ),
        const SizedBox(height: 12),
        LabeledField(
          label: context.tr('description'),
          child: TextField(
            controller: _description,
            textCapitalization: TextCapitalization.sentences,
            maxLines: 2,
            minLines: 1,
            decoration: InputDecoration(labelText: context.tr('description')),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.tr('billable')),
          value: _billable,
          onChanged: (v) => setState(() => _billable = v),
        ),
      ],
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    super.key,
    required this.title,
    required this.help,
    required this.keyLabel,
    required this.isDefault,
    required this.onTap,
  });

  final String title;
  final String help;
  final String keyLabel;
  final bool isDefault;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    Widget chip(String text) => Container(
      margin: const EdgeInsetsDirectional.only(start: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: tokens.border),
        borderRadius: BorderRadius.circular(InRadii.r1),
      ),
      child: Text(text, style: TextStyle(fontSize: 11, color: tokens.ink3)),
    );
    return Material(
      color: isDefault ? tokens.accentSoft : tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r2),
        side: BorderSide(color: isDefault ? tokens.accent : tokens.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(InRadii.r2),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: isDefault ? tokens.accentInk : tokens.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      help,
                      style: TextStyle(fontSize: 12, color: tokens.ink3),
                    ),
                  ],
                ),
              ),
              if (isDefault) chip(context.tr('enter_key')),
              chip(keyLabel),
            ],
          ),
        ),
      ),
    );
  }
}

/// The floating timer's "Away 23 min ?": the question Esc put off.
class AwayChip extends StatelessWidget {
  const AwayChip({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AwayPeriod?>(
      valueListenable: pendingAway,
      builder: (context, away, _) {
        if (away == null) return const SizedBox.shrink();
        return TextButton(
          key: const Key('away_chip'),
          style: TextButton.styleFrom(
            foregroundColor: color,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          onPressed: () => askAboutAway?.call(),
          child: Text(
            context.tr('away_chip', {
              'duration': timerHoursMinutes(away.length),
            }),
          ),
        );
      },
    );
  }
}
