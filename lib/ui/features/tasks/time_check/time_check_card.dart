import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/entry_edits.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/time_audit.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart' show NotifyAction;
import 'package:admin/ui/features/tasks/time_check/time_check_model.dart';
import 'package:admin/ui/features/tasks/widgets/time_log_problem_message.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show LaneMark, LaneMarks, laneDurationLabel;
import 'package:admin/utils/bidi.dart';
import 'package:admin/utils/formatting.dart';

/// One way to fix an issue: what it says, what is left after it, and the
/// save it makes.
class TimeCheckFix {
  const TimeCheckFix({
    required this.key,
    required this.icon,
    required this.label,
    required this.semantics,
    required this.run,
    this.left,
    this.destructive = false,
  });

  final String key;
  final IconData icon;
  final String label;

  /// "45m left", "2h + 3h 30m": the second line.
  final String? left;

  /// The whole sentence, for a screen reader.
  final String semantics;
  final bool destructive;

  final Future<void> Function(BuildContext context) run;
}

/// The words of one issue, worked out once per build of its card.
class TimeCheckTexts {
  TimeCheckTexts(this.context, this.issue, {required this.military});

  final BuildContext context;
  final TimeAuditIssue issue;
  final bool military;

  String tr(String key, [Map<String, String>? params]) =>
      context.tr(key, params);

  /// A value inside a sentence: isolated left to right in a right-to-left
  /// language, so "12:30 PM" never reorders around its words.
  String _ltr(String v) =>
      Directionality.of(context) == TextDirection.rtl ? ltrIsolate(v) : v;

  String clock(DateTime t) {
    final l = t.toLocal();
    return _ltr(formatTimeOfDay(l.hour, l.minute, military: military));
  }

  /// "12:30 PM – 1:30 PM"; a stop on another day adds its weekday
  /// ("9:05 PM – Tue 7:50 AM"), with [formatter] when there is one.
  String range(DateTime from, DateTime to, {Formatter? formatter}) {
    final a = from.toLocal(), b = to.toLocal();
    final sameDay = a.year == b.year && a.month == b.month && a.day == b.day;
    final day = sameDay || formatter == null
        ? ''
        : '${formatter.weekdayShort(Date(b.year, b.month, b.day))} ';
    return _ltr('${clock(from)} – $day${clock(to)}');
  }

  static String minutes(Duration d) =>
      laneDurationLabel((d.inSeconds / 60).round());

  String name(AuditedEntry e) => taskPrimaryLabel(e.task, max: 60);

  /// The amber kind line: "Overlap · 1h", "Empty entry", "Ran 10h 45m".
  String get kind => switch (issue.kind) {
    TimeAuditKind.overlap => tr('time_check_overlap_kind', {
      'duration': minutes(issue.overlap!.to.difference(issue.overlap!.from)),
    }),
    TimeAuditKind.zeroLength => tr('time_check_empty_kind'),
    TimeAuditKind.longEntry => tr(
      issue.crossesMidnight
          ? 'time_check_long_past_midnight'
          : 'time_check_long_kind',
      {'duration': minutes(issue.entry.stop.difference(issue.entry.start))},
    ),
  };

  IconData get kindIcon => switch (issue.kind) {
    TimeAuditKind.overlap => Icons.layers_outlined,
    TimeAuditKind.zeroLength => Icons.timer_off_outlined,
    TimeAuditKind.longEntry => Icons.more_time,
  };

  bool get _inside =>
      issue.other != null && issue.other!.stop.isBefore(issue.entry.stop);

  String get title => switch (issue.kind) {
    TimeAuditKind.overlap =>
      _inside
          ? tr('time_check_inside', {
              'inner': name(issue.other!),
              'outer': name(issue.entry),
            })
          : tr('time_check_and', {
              'first': name(issue.entry),
              'second': name(issue.other!),
            }),
    _ => name(issue.entry),
  };

  String detail(Formatter? formatter) {
    switch (issue.kind) {
      case TimeAuditKind.overlap:
        final o = issue.overlap!;
        final both = tr('time_check_both_ran', {
          'range': range(o.from, o.to, formatter: formatter),
        });
        final a = issue.entry, b = issue.other!;
        final aLocked = a.task.isInvoiced, bLocked = b.task.isInvoiced;
        if (aLocked && bLocked) {
          return '$both. ${tr('time_check_both_invoiced')}';
        }
        if (aLocked || bLocked) {
          return '$both. ${tr('time_check_one_invoiced', {'task': name(aLocked ? a : b), 'other': name(aLocked ? b : a)})}';
        }
        return both;
      case TimeAuditKind.zeroLength:
        return tr('time_check_empty_detail', {
          'time': clock(issue.entry.start),
        });
      case TimeAuditKind.longEntry:
        final r = range(
          issue.entry.start,
          issue.entry.stop,
          formatter: formatter,
        );
        return issue.entry.task.isInvoiced
            ? '$r. ${tr('time_check_long_invoiced')}'
            : r;
    }
  }

  /// "Overlap, 12:30 PM to 1:30 PM": the lane's screen-reader words.
  String get overlapSemantics {
    final o = issue.overlap;
    if (o == null) return kind;
    final window = tr('time_check_overlap_semantics', {
      'from': clock(o.from),
      'to': clock(o.to),
    });
    return _inside ? '$window, $title' : window;
  }
}

/// Runs a Time check fix and its toast, each one whole-log save through the
/// outbox with Undo ([TimelineEdits.saveLog]).
class TimeCheckActions {
  TimeCheckActions({required this.edits, required this.model});

  final TimelineEdits edits;
  final TimeCheckModel model;

  /// The fixes [issue] offers, in the order the card lists them.
  List<TimeCheckFix> fixesFor(
    BuildContext context,
    TimeAuditIssue issue, {
    required bool military,
  }) {
    final t = TimeCheckTexts(context, issue, military: military);
    String tr(String key, [Map<String, String>? params]) =>
        context.tr(key, params);
    String leftLabel(Duration d) =>
        tr('time_check_left', {'duration': TimeCheckTexts.minutes(d)});
    final out = <TimeCheckFix>[];
    switch (issue.kind) {
      case TimeAuditKind.overlap:
        final a = issue.entry, b = issue.other!;
        for (final fix in issue.overlapFixes) {
          final edit = issue.fixOverlap(fix);
          if (edit == null) continue;
          switch (fix) {
            case OverlapFix.endEarlier:
              final label = tr('time_check_end_at', {
                'task': t.name(a),
                'time': t.clock(b.start),
              });
              final kept = b.start.difference(a.start);
              final left = leftLabel(kept);
              out.add(
                TimeCheckFix(
                  key: 'end_earlier',
                  icon: Icons.last_page,
                  label: label,
                  left: left,
                  semantics: tr('time_check_fix_semantics', {
                    'action': label,
                    'left': TimeCheckTexts.minutes(kept),
                  }),
                  run: (c) => _save(
                    c,
                    a.task,
                    edit,
                    tr('time_check_now_ends', {
                      'task': t.name(a),
                      'time': t.clock(b.start),
                    }),
                  ),
                ),
              );
            case OverlapFix.startLater:
              final label = tr('time_check_start_at', {
                'task': t.name(b),
                'time': t.clock(a.stop),
              });
              final kept = b.stop.difference(a.stop);
              final left = leftLabel(kept);
              out.add(
                TimeCheckFix(
                  key: 'start_later',
                  icon: Icons.first_page,
                  label: label,
                  left: left,
                  semantics: tr('time_check_fix_semantics', {
                    'action': label,
                    'left': TimeCheckTexts.minutes(kept),
                  }),
                  run: (c) => _save(
                    c,
                    b.task,
                    edit,
                    tr('time_check_now_starts', {
                      'task': t.name(b),
                      'time': t.clock(a.stop),
                    }),
                  ),
                ),
              );
            case OverlapFix.cutOut:
              final window = t.range(b.start, b.stop);
              final label = tr('time_check_cut_out', {
                'range': window,
                'task': t.name(a),
              });
              final left =
                  '${TimeCheckTexts.minutes(b.start.difference(a.start))} + '
                  '${TimeCheckTexts.minutes(a.stop.difference(b.stop))}';
              out.add(
                TimeCheckFix(
                  key: 'cut_out',
                  icon: Icons.content_cut,
                  label: label,
                  left: left,
                  semantics: tr('time_check_fix_semantics', {
                    'action': label,
                    'left': left,
                  }),
                  run: (c) => _save(c, a.task, edit, label),
                ),
              );
          }
        }
      case TimeAuditKind.zeroLength:
        final edit = issue.deleteEmpty();
        if (edit != null) {
          final label = tr('delete_entry');
          out.add(
            TimeCheckFix(
              key: 'delete',
              icon: Icons.delete,
              destructive: true,
              label: label,
              semantics: label,
              run: (c) => _save(
                c,
                issue.entry.task,
                edit,
                tr('time_check_deleted_empty', {'task': t.name(issue.entry)}),
              ),
            ),
          );
        }
      case TimeAuditKind.longEntry:
        final edit = issue.splitAtMidnight();
        if (edit != null) {
          final pieces = issue.splitLengths;
          final label = tr('time_check_split_days', {
            'count': '${pieces.length}',
          });
          final left = pieces.map(TimeCheckTexts.minutes).join(' + ');
          out.add(
            TimeCheckFix(
              key: 'split',
              icon: Icons.call_split,
              label: label,
              left: left,
              semantics: tr('time_check_fix_semantics', {
                'action': label,
                'left': left,
              }),
              run: (c) => _save(
                c,
                issue.entry.task,
                edit,
                tr('time_check_split_done', {
                  'task': t.name(issue.entry),
                  'count': '${pieces.length}',
                }),
              ),
            ),
          );
        }
    }
    return out;
  }

  Future<void> _save(
    BuildContext context,
    Task task,
    EntryEdit edit,
    String message,
  ) async {
    if (edit.problem != null) {
      edits.services.toasts.error(
        timeLogProblemMessage(context, edit.problem!),
      );
      return;
    }
    if (!await model.mayFix(task.clientId) || !context.mounted) return;
    await edits.saveLog(context, task, edit.log, message: message);
  }

  /// "Looks right": hides [issue] until one of its entries changes, with
  /// Undo.
  Future<void> dismiss(BuildContext context, TimeAuditIssue issue) async {
    final undoText = context.tr('undo');
    final hidden = context.tr('time_check_hidden_toast');
    final undo = await model.dismiss(issue);
    edits.services.toasts.success(
      hidden,
      action: NotifyAction(undoText, undo, undo: true),
    );
  }
}

/// One issue: its amber kind line, what is wrong, its fixes as outlined
/// buttons, then the quieter links (Open entry, Looks right).
class TimeCheckCard extends StatelessWidget {
  const TimeCheckCard({
    super.key,
    required this.issue,
    required this.actions,
    required this.military,
    this.formatter,
    this.touch = false,
    this.onHoverFix,
    this.onFocus,
  });

  /// A pointer over the card, then off it (null): the lane outlines its
  /// entries and dims the rest.
  final ValueChanged<TimeAuditIssue?>? onFocus;

  final TimeAuditIssue issue;
  final TimeCheckActions actions;
  final bool military;
  final Formatter? formatter;

  /// Fix buttons 48 px tall, the links 44: a phone.
  final bool touch;

  /// A pointer over a fix, then off it (null): the lane previews it.
  final void Function(TimeAuditIssue issue, String? fixKey)? onHoverFix;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final theme = Theme.of(context);
    final t = TimeCheckTexts(context, issue, military: military);
    final fixes = actions.fixesFor(context, issue, military: military);
    final task = issue.entry.task;
    final locked = issue.kind != TimeAuditKind.overlap && task.isInvoiced;
    final open = issue.kind == TimeAuditKind.zeroLength
        ? task
        : issue.openInstead;
    final links = <Widget>[
      if (open != null)
        _Link(
          key: const Key('time_check_open_entry'),
          icon: Icons.open_in_new,
          label: context.tr('open_entry'),
          accent: true,
          touch: touch,
          onTap: () => context.go('/tasks/${open.id}/edit'),
        ),
      if (issue.kind == TimeAuditKind.longEntry && !task.isInvoiced)
        _Link(
          key: const Key('time_check_change_end'),
          icon: Icons.edit_outlined,
          label: context.tr('time_check_change_end'),
          accent: true,
          touch: touch,
          onTap: () => context.go('/tasks/${task.id}/edit'),
        ),
      if (issue.kind == TimeAuditKind.longEntry && task.isInvoiced)
        _Link(
          key: const Key('time_check_open_invoice'),
          icon: Icons.open_in_new,
          label: context.tr('open_invoice'),
          accent: true,
          touch: touch,
          onTap: () => context.go('/invoices/${task.invoiceId}'),
        ),
      _Link(
        key: const Key('time_check_looks_right'),
        icon: Icons.visibility_off_outlined,
        label: context.tr('looks_right'),
        touch: touch,
        onTap: () => unawaited(actions.dismiss(context, issue)),
      ),
    ];
    final card = Container(
      key: ValueKey('time_check_card_${issue.key}'),
      decoration: BoxDecoration(
        color: locked ? tokens.surfaceAlt : tokens.surface,
        borderRadius: BorderRadius.circular(InRadii.r2),
        border: Border.all(color: tokens.border),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MergeSemantics(
            child: Row(
              children: [
                Icon(
                  locked ? Icons.lock : t.kindIcon,
                  size: 18,
                  color: locked ? tokens.ink3 : tokens.warningInk,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    t.kind,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: locked ? tokens.ink3 : tokens.warningInk,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            t.title,
            style: theme.textTheme.titleSmall?.copyWith(color: tokens.ink),
          ),
          const SizedBox(height: 4),
          Text(
            t.detail(formatter),
            style: theme.textTheme.bodyMedium?.copyWith(color: tokens.ink2),
          ),
          for (final fix in fixes) ...[
            const SizedBox(height: 8),
            _FixButton(
              fix: fix,
              touch: touch,
              onHover: onHoverFix == null
                  ? null
                  : (on) => onHoverFix!(issue, on ? fix.key : null),
            ),
          ],
          const SizedBox(height: 4),
          Wrap(spacing: 16, children: links),
        ],
      ),
    );
    final focus = onFocus;
    if (focus == null) return card;
    return MouseRegion(
      onEnter: (_) => focus(issue),
      onExit: (_) => focus(null),
      child: card,
    );
  }
}

class _FixButton extends StatelessWidget {
  const _FixButton({required this.fix, required this.touch, this.onHover});

  final TimeCheckFix fix;
  final bool touch;
  final ValueChanged<bool>? onHover;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final theme = Theme.of(context);
    final color = fix.destructive ? tokens.overdue : tokens.ink;
    final button = Semantics(
      button: true,
      label: fix.semantics,
      excludeSemantics: true,
      onTap: () => unawaited(fix.run(context)),
      child: OutlinedButton(
        key: ValueKey('time_check_fix_${fix.key}'),
        style: OutlinedButton.styleFrom(
          minimumSize: Size.fromHeight(touch ? 48 : 40),
          alignment: AlignmentDirectional.centerStart,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          foregroundColor: color,
        ),
        onPressed: () => unawaited(fix.run(context)),
        child: Row(
          children: [
            Icon(
              fix.icon,
              size: 20,
              color: fix.destructive ? tokens.overdue : tokens.ink2,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    fix.label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (fix.left != null)
                    Text(
                      fix.left!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.ink2,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (onHover == null) return button;
    return MouseRegion(
      onEnter: (_) => onHover!(true),
      onExit: (_) => onHover!(false),
      child: button,
    );
  }
}

class _Link extends StatelessWidget {
  const _Link({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    required this.touch,
    this.accent = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool touch;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final color = accent ? tokens.accentInk : tokens.ink2;
    return TextButton.icon(
      style: TextButton.styleFrom(
        minimumSize: Size(0, touch ? 44 : 36),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        foregroundColor: color,
      ),
      onPressed: onTap,
      icon: Icon(icon, size: 18, color: color),
      label: Text(label),
    );
  }
}

/// What Time check draws on the Day view's lane for [issues] (the focused
/// day's): every overlap striped, the card under the pointer ([focus])
/// outlined, and the fix under the pointer ([preview]) dashed where it cuts.
/// A [focus] or [preview] no longer among [issues] (fixed, hidden) is
/// ignored.
/// A screen reader's text: no bidi isolates, which only the drawn line
/// needs.
String _spoken(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');

LaneMarks timeCheckLaneMarks(
  BuildContext context,
  List<TimeAuditIssue> issues, {
  required bool military,
  TimeAuditIssue? focus,
  ({TimeAuditIssue issue, String fix})? preview,
}) {
  final keys = {for (final i in issues) i.key};
  final overlaps = <LaneMark>[];
  for (final i in issues) {
    final o = i.overlap;
    if (o == null) continue;
    final t = TimeCheckTexts(context, i, military: military);
    for (final side in [i.entry, i.other!]) {
      overlaps.add(
        LaneMark(
          taskId: side.task.id,
          entry: side.entry,
          from: o.from,
          to: o.to,
          semantics: _spoken(t.overlapSemantics),
        ),
      );
    }
  }
  final f = focus != null && keys.contains(focus.key) ? focus : null;
  LaneMark? cut;
  final p = preview;
  if (p != null && keys.contains(p.issue.key) && p.issue.other != null) {
    final a = p.issue.entry, b = p.issue.other!;
    final t = TimeCheckTexts(context, p.issue, military: military);
    final (
      AuditedEntry side,
      DateTime from,
      DateTime to,
      DateTime? endsAt,
    ) = switch (p.fix) {
      'end_earlier' => (a, b.start, a.stop, b.start),
      'start_later' => (b, b.start, a.stop, null),
      _ => (a, b.start, b.stop, null),
    };
    final range = t.range(from, to);
    cut = LaneMark(
      taskId: side.task.id,
      entry: side.entry,
      from: from,
      to: to,
      label: context.tr('time_check_takes_off', {'range': range}),
      semantics: _spoken(
        endsAt == null
            ? context.tr('time_check_preview_semantics', {
                'range': range,
                'task': t.name(side),
              })
            : context.tr('time_check_preview_ends_semantics', {
                'range': range,
                'task': t.name(side),
                'time': t.clock(endsAt),
              }),
      ),
    );
  }
  return LaneMarks(
    overlaps: overlaps,
    focus: f == null
        ? null
        : {
            (f.entry.task.id, f.entry.entry),
            if (f.other != null) (f.other!.task.id, f.other!.entry),
          },
    preview: cut,
  );
}
