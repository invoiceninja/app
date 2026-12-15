import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';

/// One chosen entry on the Day view: its task and the entry as it was.
typedef ChosenEntry = ({String taskId, TimeEntry entry});

/// One task's chosen entries, resolved against its log as it is now.
typedef ChosenGroup = ({Task task, List<TimeEntry> log, Set<int> chosen});

/// The Day view's chosen entries, across tasks (docs/entry-bulk-edit.md § The
/// Day view chooses across tasks). Held by value — entries have no ids — so
/// an entry changed or gone since it was chosen simply drops out
/// ([groups]).
class DayEntrySelection extends ChangeNotifier {
  final Set<ChosenEntry> _chosen = {};

  bool get isEmpty => _chosen.isEmpty;
  bool get isNotEmpty => _chosen.isNotEmpty;

  bool contains(String taskId, TimeEntry entry) =>
      _chosen.contains((taskId: taskId, entry: entry));

  void toggle(String taskId, TimeEntry entry) {
    final key = (taskId: taskId, entry: entry);
    if (!_chosen.remove(key)) _chosen.add(key);
    notifyListeners();
  }

  /// Drops what [tasks] no longer hold: an entry changed or gone since it was
  /// chosen (stopped, dragged, synced) must not keep an empty bar up.
  void retainOnly(Iterable<Task> tasks) {
    final live = <ChosenEntry>{
      for (final g in groups(tasks))
        for (final i in g.chosen) (taskId: g.task.id, entry: g.log[i]),
    };
    final before = _chosen.length;
    _chosen.retainAll(live);
    if (_chosen.length != before) notifyListeners();
  }

  void clear() {
    if (_chosen.isEmpty) return;
    _chosen.clear();
    notifyListeners();
  }

  /// The chosen entries still on [tasks], grouped by task, as indices into
  /// each task's sorted log (`laneLog`) — what every edit works on.
  List<ChosenGroup> groups(Iterable<Task> tasks) {
    final out = <ChosenGroup>[];
    for (final task in tasks) {
      final log = laneLog(task);
      final chosen = <int>{
        for (var i = 0; i < log.length; i++)
          if (_chosen.contains((taskId: task.id, entry: log[i]))) i,
      };
      if (chosen.isNotEmpty) out.add((task: task, log: log, chosen: chosen));
    }
    return out;
  }
}

/// Whether the user may choose [task]'s entries to change them: not
/// invoiced, not deleted, and theirs to edit.
bool canChooseEntry(BuildContext context, Task task) =>
    !task.isInvoiced &&
    !task.isDeleted &&
    TaskActions.canEditTask(context.read<Services>().auth.session.value, task);
